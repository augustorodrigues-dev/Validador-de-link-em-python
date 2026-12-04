#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
cd "$(dirname "$0")/.."
[[ $# == 1 && $1 =~ ^i-[0-9a-f]+$ ]] || falhar "Uso: $0 i-IDENTIFICADOR"
ID=$1
conectar_aws

EC2=$(instancias_projeto | jq -c --arg id "$ID" '.[] | select(.InstanceId == $id)')
[[ -n $EC2 ]] || falhar "$ID não pertence ao projeto $PROJETO."
[[ $(jq -r .RootDeviceType <<< "$EC2") == ebs ]] || falhar "A recuperação requer volume raiz EBS."
ESTADO=$(jq -r .State.Name <<< "$EC2")
[[ $ESTADO == running || $ESTADO == stopped ]] || falhar "Instância em transição: $ESTADO."

TG=$(tg_projeto)
if [[ -n $TG ]]; then
    HEALTH=$(aws_cli elbv2 describe-target-health --target-group-arn "$TG" \
        --targets "Id=$ID" --query 'TargetHealthDescriptions[0].TargetHealth.State' --output text)
    [[ $HEALTH != healthy ]] || falhar "$ID está saudável no ALB. Use o diagnóstico antes de alterar o boot."
fi
[[ -n $(bucket_projeto) ]] || falhar "Bucket do pacote de implantação não encontrado."
aws_cli s3api head-object --bucket "$BUCKET" --key app.tar.gz >/dev/null

TEMP=$(mktemp)
trap 'rm -f -- "$TEMP"' EXIT
{
    cat <<'MIME'
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="LINKCHECK_BOOT"

--LINKCHECK_BOOT
Content-Type: text/cloud-config; charset="us-ascii"

#cloud-config
cloud_final_modules:
  - [scripts-user, always]
--LINKCHECK_BOOT
Content-Type: text/x-shellscript; charset="utf-8"
Content-Disposition: attachment; filename="part-001"

MIME
    printf '#!/bin/bash\nBUCKET=%q\nREGIAO=%q\n' "$BUCKET" "$REGIAO"
    cat scripts/aws_bootstrap.sh
    printf '\n--LINKCHECK_BOOT--\n'
} | base64 > "$TEMP"

confirmar "Reaplicar o bootstrap de $ID. A EC2 será parada se estiver ligada, e o IP público pode mudar." \
    "REAPLICAR $ID"
if [[ $ESTADO == running ]]; then
    aws_cli ec2 stop-instances --instance-ids "$ID" >/dev/null
    timeout 180s aws --region "$REGIAO" --no-cli-pager --cli-connect-timeout 3 --cli-read-timeout 15 \
        ec2 wait instance-stopped --instance-ids "$ID" \
        || falhar "Parada sem confirmação. Confira o estado da EC2 antes de repetir."
fi
if ! aws_cli ec2 modify-instance-attribute --instance-id "$ID" \
    --attribute userData --value "file://$TEMP"; then
    if [[ $ESTADO == running ]]; then
        aws_cli ec2 start-instances --instance-ids "$ID" >/dev/null || true
    fi
    falhar "A AWS recusou a alteração do user data. Confira as permissões do Learner Lab e o estado da EC2."
fi
aws_cli ec2 start-instances --instance-ids "$ID" >/dev/null
printf 'Boot solicitado para %s. Consulte o alvo com ./scripts/diagnose.sh %s\n' "$ID" "$ID"
