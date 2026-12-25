# Immich ML v3.4.3 with hf-xet 1.7.1 (v3.4.3 still ships hf-xet 1.6.0, which embeds a vulnerable Rustls)
# and pending Debian trixie security updates (zlib, zstd, shadow, apt; 2026-11-26).
FROM ghcr.io/immich-app/immich-machine-learning:v3.4.3@sha256:a8a8c972335745250e80b45d4bbaa5f011c3d66f17729f4ecb0ce9147d07525d
RUN apt-get update \
 && pkgs=$(apt list --upgradable 2>/dev/null | awk -F'[/ ]' 'NR>1 && $2 ~ /^(stable|trixie)(-security|-updates)?(,|$)/ {print $1}') \
 && echo "upgrading: $pkgs" && apt-get install -y --no-install-recommends --only-upgrade $pkgs \
 && rm -rf /var/lib/apt/lists/*
COPY hf_xet-1.7.1-cp38-abi3-manylinux2014_x86_64.manylinux_2_17_x86_64.whl /tmp/
RUN /usr/local/bin/pip --python /opt/venv/bin/python install --no-cache-dir --no-deps --retries 0 /tmp/hf_xet-1.7.1-cp38-abi3-manylinux2014_x86_64.manylinux_2_17_x86_64.whl \
 && rm /tmp/hf_xet-1.7.1-cp38-abi3-manylinux2014_x86_64.manylinux_2_17_x86_64.whl
LABEL org.opencontainers.image.description="Immich machine learning v3.4.3 with hf-xet 1.7.1 and Debian security updates"
