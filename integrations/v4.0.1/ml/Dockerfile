# Immich ML v4.0.1 with hf-xet 1.7.1 (v4.0.1 still ships hf-xet 1.6.0, which embeds a vulnerable Rustls)
# and pending Debian trixie security updates (2026-12-25).
FROM ghcr.io/immich-app/immich-machine-learning:v4.0.1@sha256:0d8d2f2fcb6da353f4b1ed033300f96748b4a22153bea0d7c47f95053637ccc5
RUN apt-get update \
 && pkgs=$(apt list --upgradable 2>/dev/null | awk -F'[/ ]' 'NR>1 && $2 ~ /^(stable|trixie)(-security|-updates)?(,|$)/ {print $1}') \
 && echo "upgrading: $pkgs" && apt-get install -y --no-install-recommends --only-upgrade $pkgs \
 && rm -rf /var/lib/apt/lists/*
COPY hf_xet-1.7.1-cp38-abi3-manylinux2014_x86_64.manylinux_2_17_x86_64.whl /tmp/
RUN /usr/local/bin/pip --python /opt/venv/bin/python install --no-cache-dir --no-deps --retries 0 /tmp/hf_xet-1.7.1-cp38-abi3-manylinux2014_x86_64.manylinux_2_17_x86_64.whl \
 && rm /tmp/hf_xet-1.7.1-cp38-abi3-manylinux2014_x86_64.manylinux_2_17_x86_64.whl \
 && /usr/local/bin/pip --python /opt/venv/bin/python check
LABEL org.opencontainers.image.description="Immich machine learning v4.0.1 with hf-xet 1.7.1 and Debian security updates"
