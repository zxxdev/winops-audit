# The test lab: a Samba domain controller for contoso.test, made new on every start (start.sh).
# Debian's official image, pinned by digest, because a tag can move and a digest cannot; and
# Debian's own Samba packages. No image from a third party. Dependabot proposes new digests,
# 7 days after they are published.
FROM debian:trixie-20261123-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
        samba-ad-dc samba-ad-provision ldb-tools openssl \
    && rm -rf /var/lib/apt/lists/* /etc/samba/smb.conf

COPY start.sh seed.py seed.json /lab/

# LDAP (only to show that it refuses a password without TLS) and LDAPS.
EXPOSE 389 636

CMD ["bash", "/lab/start.sh"]
