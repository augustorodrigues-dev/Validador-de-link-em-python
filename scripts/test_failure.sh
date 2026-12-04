#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
cd "$(dirname "$0")/.."
conectar_aws

INSTANCIAS=$(instancias_projeto)
jq -e 'length == 2 and all(.[]; .State.Name == "running")
    and ([.[].Placement.AvailabilityZone] | unique | length == 2)' <<< "$INSTANCIAS" >/dev/null \
    || falhar "A demonstração requer duas EC2 do projeto em execução, uma por zona."
jq '.[] | {id: .InstanceId, zona: .Placement.AvailabilityZone}' <<< "$INSTANCIAS"
TG=$(tg_projeto)
[[ -n $TG ]] || falhar "Grupo de destino não encontrado."
DESTINOS=$(aws_cli elbv2 describe-target-health --target-group-arn "$TG")
jq -e --argjson instancias "$INSTANCIAS" '
    [.TargetHealthDescriptions[] | select(.TargetHealth.State == "healthy") | .Target.Id] | sort
    | . == ($instancias | map(.InstanceId) | sort)' <<< "$DESTINOS" >/dev/null \
    || falhar "Aguarde as duas APIs ficarem saudáveis."

ALB=$(alb_projeto)
[[ -n $ALB ]] || falhar "ALB não encontrado."
BASE=http://$(jq -r .DNSName <<< "$ALB")
http() {
    curl --fail-with-body --silent --show-error --max-time 8 --retry 2 --retry-max-time 25 "$@"
}
SAUDE=$(http "$BASE/health")
PORTAL=$(jq -r .portal <<< "$SAUDE")
LATENCIA=$(jq -r .portal_latencia_ms <<< "$SAUDE")
((LATENCIA >= 350)) || falhar "Implante com PORTAL_LATENCY_MS=350 ou mais para garantir tempo de observação."
aws_cli ec2 stop-instances --generate-cli-skeleton input \
    | jq -e 'has("SkipOsShutdown")' >/dev/null || falhar "Atualize a AWS CLI v2."
confirmar "O teste enviará um pedido e interromperá a EC2 que aparecer processando uma página." "PARAR DURANTE TESTE"

CHAVE=$(python3 -c 'from uuid import uuid4; print(uuid4())')
PEDIDO=$(http -H 'Content-Type: application/json' -H "Idempotency-Key: $CHAVE" \
    --data "$(jq -n --arg url "$PORTAL" '{url: $url}')" "$BASE/api/verificacoes")
ID=$(jq -er .id <<< "$PEDIDO")
ROTA="$BASE/api/verificacoes/$ID"
printf 'Pedido %s às %s\n' "$ID" "$(date -u +%FT%TZ)"

PAGINA=""
for ((t=0; t<25; t++)); do
    ESTADO=$(http "$ROTA")
    [[ $(jq -r .estado <<< "$ESTADO") != CONCLUIDO ]] || falhar "O pedido já terminou."
    PAGINA=$(jq -c --argjson instancias "$INSTANCIAS" '
        [.paginas_em_processamento[] | .worker_id as $w
            | select(.recebimentos == 1 and any($instancias[]; .InstanceId == $w))]
        | max_by(.recebido_em) // empty' <<< "$ESTADO")
    [[ -z $PAGINA ]] || break
    sleep 1
done
[[ -n $PAGINA ]] || falhar "Nenhuma página em andamento foi observada."
INTERROMPIDA=$(jq -r .worker_id <<< "$PAGINA")
RESTANTE=$(jq -r --arg id "$INTERROMPIDA" '.[] | select(.InstanceId != $id) | .InstanceId' <<< "$INSTANCIAS")
printf 'Página em processamento no instante da escolha\n'
jq . <<< "$PAGINA"
SOLICITADA=$(date -u +%FT%T.%3NZ)
ACAO=$(aws_cli ec2 stop-instances --skip-os-shutdown --instance-ids "$INTERROMPIDA")
FALHA=$(date -u +%FT%T.%3NZ)
jq -e --arg id "$INTERROMPIDA" '.StoppingInstances[] | .InstanceId == $id
    and .PreviousState.Name == "running" and .CurrentState.Name == "stopping"' <<< "$ACAO" >/dev/null \
    || falhar "A AWS não retornou a transição esperada para stopping."
printf 'AWS aceitou a parada de %s às %s\n' "$INTERROMPIDA" "$FALHA"

SAUDE_RESTANTE=""
LIMITE=$((SECONDS + 900))
while ((SECONDS < LIMITE)); do
    if [[ -z $SAUDE_RESTANTE ]] && SAUDE=$(http "$BASE/health") \
        && jq -e --arg id "$RESTANTE" '.instancia == $id' <<< "$SAUDE" >/dev/null; then
        SAUDE_RESTANTE=$(date -u +%FT%T.%3NZ)
        printf 'API disponível na instância restante %s às %s\n' "$RESTANTE" "$SAUDE_RESTANTE"
    fi
    if ESTADO=$(http "$ROTA"); then
        jq -r --arg hora "$(date -u +%FT%TZ)" \
            '"\($hora) \(.estado) · \(.paginas_concluidas)/\(.paginas_esperadas) páginas · \(.analisados) links"' <<< "$ESTADO"
        SITUACAO=$(jq -r .estado <<< "$ESTADO")
        [[ $SITUACAO != ERRO ]] || falhar "A verificação concluiu com erro de página."
        [[ $SITUACAO != CONCLUIDO ]] || break
    fi
    sleep 3
done
[[ ${SITUACAO:-} == CONCLUIDO && -n $SAUDE_RESTANTE ]] || falhar "Conclusão ou API restante não confirmada."

TEMP=$(mktemp)
trap 'rm -f -- "$TEMP"' EXIT
http "$ROTA/resultado" > "$TEMP"
python3 - "$TEMP" "$PAGINA" "$INTERROMPIDA" "$RESTANTE" "$SOLICITADA" "$FALHA" "$SAUDE_RESTANTE" <<'PY'
import json
import sys
from datetime import datetime
from pathlib import Path
from scripts.benchmark import validar_resultado

arquivo, inicio, interrompida, restante, solicitada, falha, saude = sys.argv[1:]
resultado = json.loads(Path(arquivo).read_text())
pagina_inicial = json.loads(inicio)
validar_resultado(resultado)
pagina = next(p for p in resultado["paginas"] if p["pagina_id"] == pagina_inicial["pagina_id"])
if pagina["worker_id"] != restante or pagina["recebimentos"] < 2:
    sys.exit("A página selecionada não comprova reentrega ao Worker restante.")
fim = resultado["concluiu_em"]
recuperacao = (datetime.fromisoformat(fim) - datetime.fromisoformat(falha)).total_seconds()
if resultado["tempo_total_s"] < 30 or recuperacao <= 0:
    sys.exit("A duração do pedido ou a ordem das marcas de tempo não confirma o teste.")
evidencia = {
    "ambiente": "aws", "id": resultado["id"], "tempo_total_s": resultado["tempo_total_s"],
    "instancia_interrompida": interrompida, "instancia_restante": restante,
    "pagina_antes_da_falha": pagina_inicial, "pagina_recuperada": pagina["pagina_id"],
    "recebimentos": pagina["recebimentos"], "parada_solicitada_em": solicitada,
    "parada_aceita_em": falha, "api_restante_observada_em": saude,
    "concluiu_em": fim, "tempo_recuperacao_s": round(recuperacao, 3),
    "paginas_distintas": 20, "validos": resultado["validos"],
    "quebrados": resultado["quebrados"], "indisponiveis": resultado["indisponiveis"],
    "links_distintos": resultado["analisados"],
}
destino = Path("resultados") / f"falha-aws-{resultado['id']}.json"
destino.parent.mkdir(exist_ok=True)
destino.write_text(json.dumps(evidencia, ensure_ascii=False, indent=2) + "\n")
print(destino.read_text())
print(f"Evidência gravada em {destino}")
PY
