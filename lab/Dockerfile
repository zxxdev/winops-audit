# The test lab: a Samba domain controller for contoso.test, made new on every start (start.sh).
# Debian's official image, pinned by digest, because a tag can move and a digest cannot; and
# Debian's own Samba packages. No image from a third party. Dependabot proposes new digests,
# 7 days after they are published.
FROM debian:trixie-20261104-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
        samba-ad-dc samba-ad-provision ldb-tools openssl \
    && rm -rf /var/lib/apt/lists/* /etc/samba/smb.conf

COPY start.sh seed.py seed.json /lab/

# LDAP (only to show that it refuses a password without TLS) and LDAPS.
EXPOSE 389 636

CMD ["bash", "/lab/start.sh"]
