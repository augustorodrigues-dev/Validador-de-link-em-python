#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
[[ $# == 1 && $1 =~ ^i-[0-9a-f]+$ ]] || falhar "Uso: $0 i-IDENTIFICADOR"
ID=$1
conectar_aws

EC2=$(instancias_projeto | jq -c --arg id "$ID" '.[] | select(.InstanceId == $id and .State.Name == "running")')
[[ -n $EC2 ]] || falhar "$ID precisa ser uma EC2 em execução com as tags de $PROJETO."
ZONA=$(jq -r '.Placement.AvailabilityZone' <<< "$EC2")
COMANDO=$(
    printf '#!/bin/bash\nset -euo pipefail\nID=%q\nZONA=%q\n' "$ID" "$ZONA"
    cat <<'GUEST'
curl -fsS --max-time 5 http://127.0.0.1:8080/health
echo
if docker container inspect linkcheck-worker >/dev/null 2>&1; then
    if [[ $(docker inspect --format '{{.State.Running}}' linkcheck-worker) != true ]]; then
        docker start linkcheck-worker
    fi
else
    docker image inspect linkcheck-worker:app >/dev/null
    cd /opt/linkcheck
    read -r REVISAO _ < <(sha256sum app.tar.gz)
    cd "$REVISAO"
    docker run --detach --restart on-failure:5 --network linkcheck --env-file deploy.env \
        -e "WORKER_ID=$ID" -e "WORKER_AZ=$ZONA" \
        --log-opt max-size=5m --log-opt max-file=2 \
        --name linkcheck-worker linkcheck-worker:app
fi
sleep 3
docker logs --tail 15 linkcheck-worker
[[ $(docker inspect --format '{{.State.Running}}' linkcheck-worker) == true ]]
docker ps --filter name=linkcheck- --format '{{.Names}} {{.Status}}'
GUEST
)
executar_ssm "$ID" "$COMANDO" "Iniciar Worker LinkCheck"
