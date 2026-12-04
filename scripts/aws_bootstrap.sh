#!/usr/bin/env bash
# BUCKET e REGIAO são definidos no início do user data pelo deploy.sh.
set -euo pipefail
trap 'echo "LinkCheck: bootstrap falhou na linha $LINENO" >&2' ERR

instalar() {
    echo "LinkCheck: instalando $1 em $(date -u +%FT%TZ)"
    timeout --kill-after=10s "$2" \
        dnf -y --setopt=timeout=12 --setopt=retries=2 install "$1"
}

command -v docker >/dev/null || instalar docker 240s
command -v aws >/dev/null || instalar awscli-2 90s
echo "LinkCheck: iniciando Docker"
timeout 50s systemctl enable --now docker.service

printf 'BUCKET=%s\nREGIAO=%s\n' "$BUCKET" "$REGIAO" > /etc/linkcheck-aws.env
cat > /usr/local/sbin/linkcheck-start <<'START'
#!/bin/bash
set -euo pipefail
export AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=3
install -d /opt/linkcheck
cd /opt/linkcheck
aws --region "$REGIAO" --cli-connect-timeout 3 --cli-read-timeout 30 \
    s3 cp "s3://$BUCKET/app.tar.gz" app.tar.gz --only-show-errors
revisao=$(sha256sum app.tar.gz | cut -d ' ' -f 1)
install -d "/opt/linkcheck/$revisao"
tar --no-same-owner -xzf app.tar.gz -C "/opt/linkcheck/$revisao"
cd "/opt/linkcheck/$revisao"
bash scripts/aws_runtime.sh
START
chmod 0755 /usr/local/sbin/linkcheck-start

cat > /etc/systemd/system/linkcheck.service <<'UNIT'
[Unit]
Description=LinkCheck API e Worker
Wants=network-online.target
After=network-online.target docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
EnvironmentFile=/etc/linkcheck-aws.env
ExecStart=/usr/local/sbin/linkcheck-start
TimeoutStartSec=420
StandardOutput=journal+console
StandardError=inherit

[Install]
WantedBy=multi-user.target
UNIT

cat > /etc/systemd/system/linkcheck-logs.service <<'UNIT'
[Unit]
Description=Logs do Worker no console EC2
After=linkcheck.service
Requires=linkcheck.service

[Service]
ExecStart=/usr/bin/docker logs --follow --tail 10 linkcheck-worker
StandardOutput=append:/dev/console
StandardError=inherit
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable linkcheck.service linkcheck-logs.service
echo "LinkCheck: baixando o pacote e iniciando os contêineres"
systemctl start linkcheck.service linkcheck-logs.service
echo "LinkCheck: bootstrap concluído"
