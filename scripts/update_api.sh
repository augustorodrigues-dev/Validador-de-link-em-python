#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
cd "$(dirname "$0")/.."

# Publica a correção para os próximos boots, mantendo as instâncias em execução.
./scripts/deploy.sh --retomar
conectar_aws
INSTANCIAS=$(instancias_projeto)
mapfile -t IDS < <(jq -r '.[] | select(.State.Name == "running") | .InstanceId' <<< "$INSTANCIAS")
[[ ${#IDS[@]} == 2 ]] || falhar "A atualização precisa das duas EC2 em execução."

COMANDO=$(
    printf '#!/bin/bash\nset -euo pipefail\nBUCKET=%q\nREGIAO=%q\n' "$BUCKET" "$REGIAO"
    cat <<'GUEST'
TEMP=$(mktemp -d)
ARQUIVOS=(api/app.py shared/aws_config.py)
ALTERADO=0
limpar() {
    if ((ALTERADO)); then
        for arquivo in "${ARQUIVOS[@]}"; do
            docker cp "$TEMP/anterior/$arquivo" "linkcheck-api:/app/$arquivo" || true
        done
        docker kill --signal=HUP linkcheck-api >/dev/null || true
    fi
    rm -rf -- "$TEMP"
}
trap limpar EXIT
mkdir -p "$TEMP/novo" "$TEMP/anterior/api" "$TEMP/anterior/shared"
aws --region "$REGIAO" --cli-connect-timeout 3 --cli-read-timeout 10 \
    s3 cp "s3://$BUCKET/app.tar.gz" "$TEMP/app.tar.gz" --only-show-errors
tar -xzf "$TEMP/app.tar.gz" -C "$TEMP/novo" "${ARQUIVOS[@]}"
for arquivo in "${ARQUIVOS[@]}"; do
    docker cp "linkcheck-api:/app/$arquivo" "$TEMP/anterior/$arquivo"
done
ALTERADO=1
for arquivo in "${ARQUIVOS[@]}"; do
    docker cp "$TEMP/novo/$arquivo" "linkcheck-api:/app/$arquivo"
done
docker kill --signal=HUP linkcheck-api >/dev/null
curl -fsS --retry 12 --retry-all-errors --retry-delay 1 --retry-max-time 18 \
    --max-time 3 --output /dev/null http://127.0.0.1:8080/api/verificacoes
ALTERADO=0
echo "Histórico HTTP 200. Gunicorn recarregado."
GUEST
)
for ID in "${IDS[@]}"; do
    executar_ssm "$ID" "$COMANDO" "Atualizar API LinkCheck"
done
