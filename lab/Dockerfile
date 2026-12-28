# The test lab: a Samba domain controller for contoso.test, made new on every start (start.sh).
# Debian's official image, pinned by digest, because a tag can move and a digest cannot; and
# Debian's own Samba packages. No image from a third party. Dependabot proposes new digests,
# 7 days after they are published.
FROM debian:trixie-20261218-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
        samba-ad-dc samba-ad-provision ldb-tools openssl \
    && rm -rf /var/lib/apt/lists/* /etc/samba/smb.conf

COPY start.sh seed.py seed.json /lab/

# LDAP (only to show that it refuses a password without TLS) and LDAPS.
EXPOSE 389 636

CMD ["bash", "/lab/start.sh"]
