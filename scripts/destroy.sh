#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
conectar_aws

ALB=$(alb_projeto)
TG=$(tg_projeto)
FILA=$(fila_projeto)
ARQ=$(bucket_projeto)
INSTANCIAS=$(instancias_projeto)
GRUPOS=$(aws_cli ec2 describe-security-groups --filters \
    "Name=tag:Project,Values=$PROJETO" "Name=tag:ManagedBy,Values=$GESTOR" \
    "Name=group-name,Values=$PROJETO-alb,$PROJETO-ec2" \
    | jq -r '.SecurityGroups | sort_by(.GroupName) | reverse | .[].GroupId')
TABELAS=()
for NOME in "$T_VERIFICACOES" "$T_RESULTADOS"; do
    if [[ -n $(tabela_projeto "$NOME") ]]; then
        TABELAS+=("$NOME")
    fi
done
confirmar "Remover os recursos com as duas tags de $PROJETO da conta $CONTA ($REGIAO), incluindo os dados?" \
    "REMOVER $PROJETO"

if [[ -n $ALB ]]; then
    ARN=$(jq -r '.LoadBalancerArn' <<< "$ALB")
    aws_cli elbv2 delete-load-balancer --load-balancer-arn "$ARN"
    aws_cli elbv2 wait load-balancers-deleted --load-balancer-arns "$ARN"
fi
if [[ -n $TG ]]; then
    aws_cli elbv2 delete-target-group --target-group-arn "$TG"
fi
mapfile -t IDS < <(jq -r '.[].InstanceId' <<< "$INSTANCIAS")
if (("${#IDS[@]}" > 0)); then
    aws_cli ec2 terminate-instances --instance-ids "${IDS[@]}" >/dev/null
    aws_cli ec2 wait instance-terminated --instance-ids "${IDS[@]}"
fi
for GRUPO in $GRUPOS; do
    # Interfaces do ALB/EC2 podem levar alguns segundos para serem liberadas.
    for ESPERA in 2 4 8 16; do
        if aws_cli ec2 delete-security-group --group-id "$GRUPO"; then
            GRUPO=
            break
        fi
        sleep "$ESPERA"
    done
    [[ -z $GRUPO ]] || falhar "Ainda há dependências para o grupo $GRUPO. Revise e execute novamente."
done
if [[ -n $FILA ]]; then
    aws_cli sqs delete-queue --queue-url "$FILA"
fi
for NOME in "${TABELAS[@]}"; do
    aws_cli dynamodb delete-table --table-name "$NOME" >/dev/null
    aws_cli dynamodb wait table-not-exists --table-name "$NOME"
done
if [[ -n $ARQ ]]; then
    aws_cli s3api delete-object --bucket "$ARQ" --key app.tar.gz
    aws_cli s3api delete-bucket --bucket "$ARQ"
fi
echo "Remoção concluída."
