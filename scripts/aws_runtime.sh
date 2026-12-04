#!/usr/bin/env bash
set -euo pipefail

TOKEN=$(curl -fsS --max-time 2 --retry 2 -X PUT \
    -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' \
    http://169.254.169.254/latest/api/token)
metadata() {
    curl -fsS --max-time 2 --retry 2 -H "X-aws-ec2-metadata-token: $TOKEN" \
        "http://169.254.169.254/latest/meta-data/$1"
}
ID=$(metadata instance-id)
ZONA=$(metadata placement/availability-zone)
unset TOKEN
echo "LinkCheck: build da API em $ID"
docker build -t linkcheck-api:app -f api/Dockerfile .
echo "LinkCheck: build do Worker em $ID"
docker build -t linkcheck-worker:app -f worker/Dockerfile .
docker network inspect linkcheck >/dev/null 2>&1 || docker network create linkcheck

for NOME in linkcheck-api linkcheck-worker; do
    if docker container inspect "$NOME" >/dev/null 2>&1; then
        docker rm -f "$NOME" >/dev/null
    fi
done
COMUM=(--detach --restart on-failure:5 --network linkcheck --env-file deploy.env
    -e "WORKER_ID=$ID" -e "WORKER_AZ=$ZONA" --log-opt max-size=5m --log-opt max-file=2)
docker run "${COMUM[@]}" --name linkcheck-api --network-alias api -p 8080:8080 linkcheck-api:app
echo "LinkCheck: aguardando HTTP 200 da API local"
if ! curl -fsS --retry 25 --retry-all-errors --retry-delay 2 --retry-max-time 60 \
    --connect-timeout 2 --max-time 3 --output /dev/null http://127.0.0.1:8080/health; then
    docker logs --tail 30 linkcheck-api >&2
    exit 1
fi
docker run "${COMUM[@]}" --name linkcheck-worker linkcheck-worker:app
