#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
conectar_aws

echo "EC2 do projeto $PROJETO em $REGIAO"
instancias_projeto | jq '.[] | {id: .InstanceId, tipo: .InstanceType, estado: .State.Name, zona: .Placement.AvailabilityZone, lancamento: .LaunchTime}'
TG=$(tg_projeto)
if [[ -n $TG ]]; then
    aws_cli elbv2 describe-target-health --target-group-arn "$TG" \
        | jq '.TargetHealthDescriptions[] | {id: .Target.Id, health: .TargetHealth}'
fi
FILA=$(fila_projeto)
if [[ -n $FILA ]]; then
    aws_cli sqs get-queue-attributes --queue-url "$FILA" \
        --attribute-names VisibilityTimeout ReceiveMessageWaitTimeSeconds \
          ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible
fi
for TABELA in "$T_VERIFICACOES" "$T_RESULTADOS"; do
    if [[ -n $(tabela_projeto "$TABELA") ]]; then
        aws_cli dynamodb describe-table --table-name "$TABELA" \
            --query 'Table.{tabela:TableName,estado:TableStatus,modo:BillingModeSummary.BillingMode}'
    fi
done
ALB=$(alb_projeto)
if [[ -n $ALB ]]; then
    URL=http://$(jq -r '.DNSName' <<< "$ALB")
    printf 'Interface %s/\n' "$URL"
    curl --fail --silent --show-error --max-time 5 --retry 2 --retry-max-time 20 "$URL/health" | jq .
fi
