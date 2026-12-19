# Build from the repository root: docker build -f scripts/backup-cloud/Dockerfile .
FROM node:22-bookworm-slim AS firebase
RUN npm install --prefix /opt/firebase-tools --no-audit --no-fund firebase-tools@14

FROM gcr.io/google.com/cloudsdktool/google-cloud-cli:stable
RUN apt-get update && apt-get install -y --no-install-recommends age rclone python3-venv ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=firebase /usr/local/bin/node /usr/local/bin/node
COPY --from=firebase /opt/firebase-tools /opt/firebase-tools
RUN ln -s /opt/firebase-tools/node_modules/.bin/firebase /usr/local/bin/firebase \
    && python3 -m venv /opt/backup-venv \
    && /opt/backup-venv/bin/pip install --no-cache-dir 'google-cloud-firestore>=2.20,<3' 'cryptography>=44,<48' \
    && gcloud --version >/dev/null && firebase --version >/dev/null && age --version >/dev/null && rclone version >/dev/null
WORKDIR /opt/suffah
COPY scripts/production_backup.py scripts/backup_recovery_checks.py scripts/scheduled_production_backup.py scripts/cloud_drive_backup.py ./
ENV PYTHONUNBUFFERED=1 HOME=/tmp CLOUDSDK_CONFIG=/tmp/gcloud
ENTRYPOINT ["/opt/backup-venv/bin/python","/opt/suffah/cloud_drive_backup.py"]
