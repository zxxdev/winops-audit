#!/bin/bash
# Starts the test lab: a new domain every time, made in the container's own files, then Samba in
# the foreground. Nothing is kept between runs: the container has no volume, so every start is
# clean. What the tests need (the lab CA and the reader account) is left in /export, where
# ./build.ps1 -Task LabUp copies it from.
set -euo pipefail

export_dir=/export
tls=/var/lib/samba/private/tls

setting() {
    python3 -c "import json, sys; print(json.load(open('/lab/seed.json'))['domain'][sys.argv[1]])" "$1"
}
realm=$(setting realm)
domain=$(setting netbiosName)
host=$(setting hostName)

# Passwords made here, new on every start, and never written to the repository. Random letters
# and digits, plus a tail that meets the domain's complexity rule. The administrator's password
# never leaves the container.
password() {
    printf '%s-Aa1' "$(head -c 24 /dev/urandom | base64 | tr -d '/+=')"
}
admin_password=$(password)
reader_password=$(password)
run_id=$(cat /proc/sys/kernel/random/uuid)

# The container cannot write the extended attributes Samba keeps file permissions in
# (security.NTACL needs privileges a container does not have): xattr_tdb keeps them in a
# database file instead. The DNS records of the domain are written by the provision already;
# the service that would register them again at every start (dnsupdate) is left out.
rm -f /etc/samba/smb.conf
samba-tool domain provision \
    --realm="$realm" --domain="$domain" --host-name="$host" \
    --server-role=dc --dns-backend=SAMBA_INTERNAL \
    --adminpass="$admin_password" \
    --option="vfs objects = dfs_samba4 acl_xattr xattr_tdb" \
    --option="server services = -dnsupdate" \
    --option="tls enabled = yes" \
    --option="tls keyfile = $tls/key.pem" \
    --option="tls certfile = $tls/cert.pem" \
    --option="tls cafile = $tls/ca.pem" \
    > /var/log/lab-provision.log 2>&1 || {
    cat /var/log/lab-provision.log
    exit 1
}

# TLS: a CA for this run only signs the server certificate, and its key is deleted right after,
# so nothing else can ever be signed with it. The tests trust this CA; they never turn the
# certificate check off. The names are the ones a client connects with.
mkdir -p "$tls"
chmod 0700 "$tls"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout "$tls/ca.key" -out "$tls/ca.pem" \
    -subj "/O=WinOpsAudit test lab/CN=WinOpsAudit Lab CA $run_id" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout "$tls/key.pem" -out "$tls/server.csr" \
    -subj "/CN=$host.${realm,,}" 2>/dev/null
openssl x509 -req -in "$tls/server.csr" -CA "$tls/ca.pem" -CAkey "$tls/ca.key" -CAcreateserial \
    -days 30 -out "$tls/cert.pem" -extfile <(printf '%s\n' \
        "basicConstraints=critical,CA:FALSE" \
        "keyUsage=critical,digitalSignature,keyEncipherment" \
        "extendedKeyUsage=serverAuth" \
        "subjectAltName=DNS:$host.${realm,,},DNS:localhost,IP:127.0.0.1") 2>/dev/null
rm -f "$tls/ca.key" "$tls/server.csr" "$tls/ca.srl"
chmod 0600 "$tls/key.pem"

LAB_READER_PASSWORD="$reader_password" LAB_RUN_ID="$run_id" python3 /lab/seed.py

# The CA twice: as ca.pem, to read, and named by its subject hash (<hash>.0), which is the only
# name under which OpenSSL finds a CA in a folder (the folder -TrustedCertificateDirectory
# points to).
mkdir -p "$export_dir/ca"
cp "$tls/ca.pem" "$export_dir/ca/ca.pem"
cp "$tls/ca.pem" "$export_dir/ca/$(openssl x509 -hash -noout -in "$tls/ca.pem").0"
LAB_READER_PASSWORD="$reader_password" LAB_RUN_ID="$run_id" python3 - > "$export_dir/lab.json" <<'EOF'
import json, os
manifest = json.load(open("/lab/seed.json"))
domain = manifest["domain"]
reader = next(user["name"] for user in manifest["users"] if user.get("reader"))
print(json.dumps({
    "runId": os.environ["LAB_RUN_ID"],
    "realm": domain["realm"],
    "baseDn": domain["baseDn"],
    "readerUser": f"{reader}@{domain['realm'].lower()}",
    "readerPassword": os.environ["LAB_READER_PASSWORD"],
    "certificateAuthorityDirectory": "ca",
}, indent=2))
EOF

# Ready when LDAPS answers: a full TLS handshake, with the certificate checked against the lab
# CA, not just an open port. The check runs beside Samba, which takes the place of this script
# so that it receives the stop signal of the container itself.
(
    for _ in $(seq 1 120); do
        if openssl s_client -connect 127.0.0.1:636 -CAfile "$tls/ca.pem" -verify_return_error \
            -verify_hostname "$host.${realm,,}" </dev/null >/dev/null 2>&1; then
            touch "$export_dir/ready"
            echo "lab: ready, run $run_id"
            exit 0
        fi
        sleep 1
    done
    echo "lab: LDAPS did not answer within 120 seconds" >&2
) &

exec samba --foreground --no-process-group --debug-stdout
