#!/usr/bin/env bash
# Funções usadas pelos comandos da equipe. Toda remoção consulta as tags.
set -euo pipefail
shopt -s inherit_errexit

REGIAO=us-east-1
PROJETO=${LINKCHECK_PROJECT:-linkcheck-fabio}
GESTOR=LinkCheckDeploy
[[ $PROJETO =~ ^[a-z][a-z0-9-]{2,20}[a-z0-9]$ ]] || {
    echo "LINKCHECK_PROJECT deve ter 4 a 22 caracteres minúsculos, números ou hífens." >&2
    exit 1
}
FILA_NOME=$PROJETO-paginas
T_VERIFICACOES=$PROJETO-verificacoes
T_RESULTADOS=$PROJETO-resultados
ALB_NOME=$PROJETO-alb
TG_NOME=$PROJETO-api
TAGS=("Key=Project,Value=$PROJETO" "Key=ManagedBy,Value=$GESTOR")
TAG_JSON=$(printf '[{"Key":"Project","Value":"%s"},{"Key":"ManagedBy","Value":"%s"}]' "$PROJETO" "$GESTOR")
export AWS_PAGER="" AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=3

falhar() {
    printf '%s\n' "$*" >&2
    exit 1
}

aws_cli() {
    aws --region "$REGIAO" --output json --no-cli-pager \
        --cli-connect-timeout 3 --cli-read-timeout 20 "$@"
}

executar_ssm() {
    local id=$1 comando=$2 comentario=$3 parametros ordem resposta
    parametros=$(jq -n --arg script "$comando" '{commands:[$script],executionTimeout:["60"]}')
    ordem=$(aws_cli ssm send-command --instance-ids "$id" --document-name AWS-RunShellScript \
        --parameters "$parametros" --timeout-seconds 45 --comment "$comentario" \
        --query Command.CommandId --output text)
    printf 'Comando SSM %s enviado a %s\n' "$ordem" "$id"
    timeout 70s aws --region "$REGIAO" --no-cli-pager --cli-connect-timeout 3 --cli-read-timeout 8 \
        ssm wait command-executed --command-id "$ordem" --instance-id "$id" || true
    resposta=$(aws_cli ssm get-command-invocation --command-id "$ordem" --instance-id "$id")
    jq -r '.Status, .StandardOutputContent, .StandardErrorContent' <<< "$resposta"
    [[ $(jq -r .Status <<< "$resposta") == Success ]] || falhar "O SSM não confirmou a execução em $id."
}

conectar_aws() {
    command -v aws >/dev/null || falhar "Instale a AWS CLI v2."
    command -v jq >/dev/null || falhar "Instale o jq."
    CONTA=$(aws_cli sts get-caller-identity --query Account --output text)
    [[ $CONTA =~ ^[0-9]{12}$ ]] || falhar "Conta AWS inválida."
    BUCKET=$PROJETO-$CONTA-$REGIAO
}

confirmar() {
    local resposta
    printf '%s\n' "$1"
    read -r -p "Digite '$2' para confirmar: " resposta
    [[ $resposta == "$2" ]] || falhar "Operação cancelada."
}

requer_tags() {
    local recurso=$1
    jq -e --arg projeto "$PROJETO" --arg gestor "$GESTOR" \
        'any(.[]; .Key == "Project" and .Value == $projeto)
         and any(.[]; .Key == "ManagedBy" and .Value == $gestor)' >/dev/null \
        || falhar "O recurso $recurso não tem as duas tags do projeto."
}

instancias_projeto() {
    aws_cli ec2 describe-instances --filters \
        "Name=tag:Project,Values=$PROJETO" "Name=tag:ManagedBy,Values=$GESTOR" \
        "Name=instance-state-name,Values=pending,running,stopping,stopped" \
        | jq '[.Reservations[].Instances[]]'
}

alb_projeto() {
    local alb arn
    alb=$(aws_cli elbv2 describe-load-balancers \
        | jq -c --arg nome "$ALB_NOME" '.LoadBalancers[] | select(.LoadBalancerName == $nome)')
    if [[ -n $alb ]]; then
        arn=$(jq -r .LoadBalancerArn <<< "$alb")
        aws_cli elbv2 describe-tags --resource-arns "$arn" \
            | jq '.TagDescriptions[0].Tags' | requer_tags "$ALB_NOME"
    fi
    printf '%s' "$alb"
}

tg_projeto() {
    local arn
    arn=$(aws_cli elbv2 describe-target-groups \
        | jq -r --arg nome "$TG_NOME" '.TargetGroups[] | select(.TargetGroupName == $nome) | .TargetGroupArn')
    if [[ -n $arn ]]; then
        aws_cli elbv2 describe-tags --resource-arns "$arn" \
            | jq '.TagDescriptions[0].Tags' | requer_tags "$TG_NOME"
    fi
    printf '%s' "$arn"
}

fila_projeto() {
    local url
    url=$(aws_cli sqs list-queues --queue-name-prefix "$FILA_NOME" \
        | jq -r --arg nome "$FILA_NOME" '.QueueUrls[]? | select(endswith("/" + $nome))')
    if [[ -n $url ]]; then
        aws_cli sqs list-queue-tags --queue-url "$url" \
            | jq '(.Tags // {}) | to_entries | map({Key: .key, Value: .value})' \
            | requer_tags "$FILA_NOME"
    fi
    printf '%s' "$url"
}

tabela_projeto() {
    local nome=$1 arn tabelas
    tabelas=$(aws_cli dynamodb list-tables)
    if jq -e --arg nome "$nome" '.TableNames | index($nome)' <<< "$tabelas" >/dev/null; then
        arn=$(aws_cli dynamodb describe-table --table-name "$nome" --query 'Table.TableArn' --output text)
        aws_cli dynamodb list-tags-of-resource --resource-arn "$arn" \
            | jq '.Tags' | requer_tags "$nome"
        printf '%s' "$arn"
    fi
}

bucket_projeto() {
    local buckets
    buckets=$(aws_cli s3api list-buckets)
    if jq -e --arg nome "$BUCKET" 'any(.Buckets[]; .Name == $nome)' <<< "$buckets" >/dev/null; then
        aws_cli s3api get-bucket-tagging --bucket "$BUCKET" \
            | jq '.TagSet' | requer_tags "$BUCKET"
        printf '%s' "$BUCKET"
    fi
}
