#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
cd "$(dirname "$0")/.."
[[ $# == 0 || ($# == 1 && ($1 == --preflight || $1 == --retomar)) ]] \
    || falhar "Uso: $0 [--preflight|--retomar]"
MODO=${1:-}
if [[ $MODO != --preflight ]]; then
    exec 9>"${TMPDIR:-/tmp}/linkcheck-$UID-$PROJETO.deploy.lock"
    flock -n 9 || falhar "Já existe um deploy do projeto neste terminal de trabalho."
fi

TIPOS=(t3.micro t3a.micro t2.micro t3a.small t3.small)
if [[ -n ${INSTANCE_TYPE:-} ]]; then
    [[ $INSTANCE_TYPE =~ ^t(2|3|3a)\.(micro|small)$ ]] \
        || falhar "Escolha um tipo x86 pequeno das famílias t2, t3 ou t3a."
    TIPOS=("$INSTANCE_TYPE")
fi
THREADS=${WORKER_THREADS:-10}
LATENCIA=${PORTAL_LATENCY_MS:-350}
[[ $THREADS =~ ^([1-9]|[1-4][0-9]|50)$ ]] || falhar "WORKER_THREADS deve estar entre 1 e 50."
[[ $LATENCIA =~ ^(0|[1-9][0-9]{0,3})$ && $LATENCIA -le 2500 ]] \
    || falhar "PORTAL_LATENCY_MS deve estar entre 0 e 2500."
CIDRS=
if [[ -n ${TEAM_CIDRS:-} ]]; then
    CIDRS=$(python3 - "$TEAM_CIDRS" <<'PY'
import ipaddress
import json
import sys

redes = set()
for bloco in sys.argv[1].split(","):
    try:
        rede = ipaddress.IPv4Network(bloco.strip(), strict=True)
    except ValueError as erro:
        sys.exit(f"CIDR inválido: {erro}")
    if rede.prefixlen == 0:
        sys.exit("Informe apenas redes da equipe, sem 0.0.0.0/0.")
    redes.add(str(rede))
print(json.dumps(sorted(redes)))
PY
    )
elif [[ $MODO != --retomar ]]; then
    falhar "Defina TEAM_CIDRS com os IPv4/CIDRs autorizados, separados por vírgula."
fi
conectar_aws
printf 'Implantação %s em %s às %s\n' "$PROJETO" "$REGIAO" "$(date -u +%FT%TZ)"

ALB=$(alb_projeto)
[[ -n $CIDRS || -n $ALB ]] || falhar "Defina TEAM_CIDRS para criar o primeiro ALB."
TG_ARN=$(tg_projeto)
FILA=$(fila_projeto)
EXISTENTES=$(instancias_projeto)
if [[ -n $ALB ]]; then
    VPC=$(jq -r '.VpcId' <<< "$ALB")
    [[ ${VPC_ID:-$VPC} == "$VPC" ]] || falhar "O ALB do projeto já está na VPC $VPC."
    SUBREDES=$(jq -c '[.AvailabilityZones[] | {SubnetId, AvailabilityZone: .ZoneName}]
        | sort_by(.AvailabilityZone)' <<< "$ALB")
else
    VPCS=$(aws_cli ec2 describe-vpcs --filters Name=state,Values=available \
        | jq -r --arg id "${VPC_ID:-}" '.Vpcs | sort_by(.IsDefault | not)[] | select($id == "" or .VpcId == $id) | .VpcId')
    SUBREDES='[]'
    for VPC in $VPCS; do
        ROTAS=$(aws_cli ec2 describe-route-tables --filters "Name=vpc-id,Values=$VPC")
        SUBREDES=$(aws_cli ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" Name=state,Values=available \
            | jq -c --argjson rotas "$ROTAS" '
                [.Subnets[] | select(.AvailableIpAddressCount >= 9 and (.CidrBlock | split("/")[1] | tonumber) <= 27)
                 | . as $sub | select(.AvailabilityZone | test("^us-east-1[a-z]$"))
                 | ($rotas.RouteTables | map(select(any(.Associations[]?; .SubnetId == $sub.SubnetId))) | first)
                    // ($rotas.RouteTables | map(select(any(.Associations[]?; .Main == true))) | first)
                 | select(any(.Routes[]?;
                       .DestinationCidrBlock == "0.0.0.0/0" and .State == "active"
                       and ((.GatewayId // "") | startswith("igw-"))))
                 | $sub | {SubnetId, AvailabilityZone}]
                | sort_by(.AvailabilityZone, .SubnetId) | unique_by(.AvailabilityZone) | .[:2]')
        [[ $(jq length <<< "$SUBREDES") == 2 ]] && break
    done
fi
if ! jq -e 'length == 2 and (map(.AvailabilityZone // empty) | unique | length == 2)' <<< "$SUBREDES" >/dev/null; then
    falhar "Não há duas sub-redes públicas adequadas em zonas distintas."
fi
mapfile -t SUBNET_IDS < <(jq -r '.[].SubnetId' <<< "$SUBREDES")
jq -e --argjson redes "$SUBREDES" \
    'all(.[]; .SubnetId as $s | any($redes[]; .SubnetId == $s))
     and (group_by(.SubnetId) | all(.[]; length == 1))' <<< "$EXISTENTES" >/dev/null \
    || falhar "As EC2 marcadas não correspondem à topologia de duas sub-redes."
if [[ $(jq length <<< "$EXISTENTES") -lt 2 ]]; then
    AMI=${AMI_ID:-}
    if [[ -z $AMI ]] && ! AMI=$(aws_cli ssm get-parameter \
        --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
        --query Parameter.Value --output text 2>/dev/null); then
        AMI=$(aws_cli ec2 describe-images --owners amazon --filters \
            'Name=name,Values=al2023-ami-2023.*-kernel-*-x86_64' \
            Name=state,Values=available Name=architecture,Values=x86_64 \
            --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)
    fi
    [[ $AMI =~ ^ami-[0-9a-f]+$ ]] || falhar "AMI Amazon Linux 2023 x86_64 não encontrada."
    DISCO=$(aws_cli ec2 describe-images --image-ids "$AMI" \
        --query 'Images[0].RootDeviceName' --output text)
    [[ $DISCO == /dev/* ]] || falhar "Dispositivo raiz da AMI não encontrado."
fi
printf 'VPC %s\n' "$VPC"

PEDIDOS_ATUAL=$(tabela_projeto "$T_VERIFICACOES")
RESULTADOS_ATUAL=$(tabela_projeto "$T_RESULTADOS")
BUCKET_ATUAL=$(bucket_projeto)
GRUPOS_ATUAIS=$(aws_cli ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC" \
    | jq '.SecurityGroups')

SG_ALB_PRESERVADO=
if [[ -z $CIDRS ]]; then
    SG_ALB_PRESERVADO=$(jq -r --arg nome "$ALB_NOME" '.[] | select(.GroupName == $nome) | .GroupId' <<< "$GRUPOS_ATUAIS")
    [[ -n $SG_ALB_PRESERVADO ]] && jq -e --arg id "$SG_ALB_PRESERVADO" \
        '.SecurityGroups | index($id) != null' <<< "$ALB" >/dev/null \
        || falhar "Defina TEAM_CIDRS para configurar o grupo de segurança do ALB."
fi

permissao_ec2() {
    local resposta
    if resposta=$(aws_cli ec2 "$@" --dry-run 2>&1); then
        echo "A checagem EC2 não retornou DryRunOperation." >&2
        return 1
    fi
    if [[ $resposta != *DryRunOperation* ]]; then
        printf '%s\n' "$resposta" >&2
        return 1
    fi
}

for NOME in "$PROJETO-alb" "$PROJETO-ec2"; do
    GRUPO_ATUAL=$(jq -c --arg nome "$NOME" '.[] | select(.GroupName == $nome)' <<< "$GRUPOS_ATUAIS")
    if [[ -n $GRUPO_ATUAL ]]; then
        jq '.Tags // []' <<< "$GRUPO_ATUAL" | requer_tags "$NOME"
    else
        permissao_ec2 create-security-group --vpc-id "$VPC" --group-name "$NOME" \
            --description "LinkCheck $NOME" || falhar "O Learner Lab recusou a criação de $NOME."
    fi
done

declare -A TIPOS_SUBREDE=()
FILTRO_TIPOS=$(IFS=,; printf '%s' "${TIPOS[*]}")
for SUBNET in "${SUBNET_IDS[@]}"; do
    ZONA=$(jq -r --arg s "$SUBNET" '.[] | select(.SubnetId == $s) | .AvailabilityZone' <<< "$SUBREDES")
    TIPO_EXISTENTE=$(jq -r --arg s "$SUBNET" '.[] | select(.SubnetId == $s) | .InstanceType' <<< "$EXISTENTES")
    if [[ -n $TIPO_EXISTENTE ]]; then
        printf '%s · %s · EC2 existente %s\n' "$ZONA" "$SUBNET" "$TIPO_EXISTENTE"
        continue
    fi
    OFERTAS=$(aws_cli ec2 describe-instance-type-offerings --location-type availability-zone \
        --filters "Name=instance-type,Values=$FILTRO_TIPOS" "Name=location,Values=$ZONA" \
        --query 'InstanceTypeOfferings[].InstanceType')
    printf '%s · %s · tipos oferecidos: %s\n' "$ZONA" "$SUBNET" "$(jq -r 'unique | join(", ")' <<< "$OFERTAS")"
    for TIPO in "${TIPOS[@]}"; do
        if ! jq -e --arg tipo "$TIPO" 'index($tipo) != null' <<< "$OFERTAS" >/dev/null; then
            continue
        fi
        if permissao_ec2 run-instances --image-id "$AMI" --instance-type "$TIPO" --count 1 \
            --subnet-id "$SUBNET" --associate-public-ip-address \
            --iam-instance-profile Name=LabInstanceProfile \
            --metadata-options HttpTokens=required,HttpPutResponseHopLimit=2,HttpEndpoint=enabled; then
            TIPOS_SUBREDE[$SUBNET]=$TIPO
            printf '%s · nova EC2 %s · permissão confirmada\n' "$ZONA" "$TIPO"
            break
        fi
    done
    [[ -n ${TIPOS_SUBREDE[$SUBNET]:-} ]] \
        || falhar "Nenhum tipo pequeno consultado foi oferecido e autorizado em $ZONA. Confira INSTANCE_TYPE e os erros do Learner Lab acima."
done
echo "Pré-checagem concluída. As APIs de criação dos serviços gerenciados validam as permissões de escrita durante o deploy."
[[ $MODO != --preflight ]] || exit 0

if [[ -z $FILA ]]; then
    FILA=$(aws_cli sqs create-queue --queue-name "$FILA_NOME" \
        --tags "Project=$PROJETO,ManagedBy=$GESTOR" --query QueueUrl --output text)
fi
aws_cli sqs set-queue-attributes --queue-url "$FILA" \
    --attributes VisibilityTimeout=90,ReceiveMessageWaitTimeSeconds=10,MessageRetentionPeriod=345600,SqsManagedSseEnabled=true

criar_tabela() {
    local nome=$1 arn=$2
    shift 2
    local -a atributos=(AttributeName=verificacao_id,AttributeType=S)
    local -a chaves=(AttributeName=verificacao_id,KeyType=HASH)
    if [[ $# == 1 ]]; then
        atributos+=("AttributeName=$1,AttributeType=S")
        chaves+=("AttributeName=$1,KeyType=RANGE")
    fi
    if [[ -z $arn ]]; then
        aws_cli dynamodb create-table --table-name "$nome" --billing-mode PAY_PER_REQUEST \
            --attribute-definitions "${atributos[@]}" --key-schema "${chaves[@]}" \
            --tags "${TAGS[@]}" >/dev/null
    fi
    aws_cli dynamodb wait table-exists --table-name "$nome"
}
criar_tabela "$T_VERIFICACOES" "$PEDIDOS_ATUAL"
criar_tabela "$T_RESULTADOS" "$RESULTADOS_ATUAL" pagina_id

if [[ -z $BUCKET_ATUAL ]]; then
    aws_cli s3api create-bucket --bucket "$BUCKET" >/dev/null
    aws_cli s3api put-bucket-tagging --bucket "$BUCKET" --tagging "{\"TagSet\":$TAG_JSON}"
fi
aws_cli s3api put-public-access-block --bucket "$BUCKET" \
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

grupo() {
    local nome=$1 atual
    atual=$(aws_cli ec2 describe-security-groups --filters \
        "Name=vpc-id,Values=$VPC" "Name=group-name,Values=$nome" | jq -c '.SecurityGroups[]')
    if [[ -z $atual ]]; then
        aws_cli ec2 create-security-group --vpc-id "$VPC" --group-name "$nome" \
            --description "LinkCheck $nome" \
            --tag-specifications "ResourceType=security-group,Tags=[{Key=Project,Value=$PROJETO},{Key=ManagedBy,Value=$GESTOR}]" \
            --query GroupId --output text
    else
        jq '.Tags // []' <<< "$atual" | requer_tags "$nome"
        jq -r '.GroupId' <<< "$atual"
    fi
}
SG_ALB=$SG_ALB_PRESERVADO
if [[ -z $SG_ALB ]]; then
    SG_ALB=$(grupo "$PROJETO-alb")
fi
SG_EC2=$(grupo "$PROJETO-ec2")

regras_entrada() {
    local grupo_id=$1 desejadas=$2 atuais diffs
    atuais=$(aws_cli ec2 describe-security-group-rules --filters "Name=group-id,Values=$grupo_id" \
        | jq '[.SecurityGroupRules[] | select(.IsEgress == false) |
            {id: .SecurityGroupRuleId, protocolo: .IpProtocol, porta: .FromPort, fim: .ToPort,
             cidr: .CidrIpv4, origem: .ReferencedGroupInfo.GroupId}]')
    diffs=$(jq -n --argjson atuais "$atuais" --argjson desejadas "$desejadas" '
        {remover: [$atuais[] | . as $a | select(all($desejadas[]; . != ($a | del(.id)))) | .id],
         criar: [$desejadas[] | . as $d | select(all($atuais[]; del(.id) != $d))]}')
    local -a apagar
    mapfile -t apagar < <(jq -r '.remover[]' <<< "$diffs")
    if (("${#apagar[@]}" > 0)); then
        aws_cli ec2 revoke-security-group-ingress --group-id "$grupo_id" \
            --security-group-rule-ids "${apagar[@]}" >/dev/null
    fi
    local adicionar
    adicionar=$(jq -c '[.criar[] | {IpProtocol: .protocolo, FromPort: .porta, ToPort: .fim}
        + (if .cidr == null then {UserIdGroupPairs: [{GroupId: .origem}]} else {IpRanges: [{CidrIp: .cidr}]} end)]' <<< "$diffs")
    if [[ $adicionar != '[]' ]]; then
        aws_cli ec2 authorize-security-group-ingress --group-id "$grupo_id" --ip-permissions "$adicionar" >/dev/null
    fi
}
if [[ -n $CIDRS ]]; then
    regras_entrada "$SG_ALB" "$(jq '[.[] | {protocolo: "tcp", porta: 80, fim: 80, cidr: ., origem: null}]' <<< "$CIDRS")"
else
    echo "Mantendo os acessos já autorizados no grupo de segurança do ALB."
fi
regras_entrada "$SG_EC2" "$(jq -n --arg sg "$SG_ALB" '[{protocolo: "tcp", porta: 8080, fim: 8080, cidr: null, origem: $sg}]')"

if [[ -z $ALB ]]; then
    ALB=$(aws_cli elbv2 create-load-balancer --name "$ALB_NOME" --type application \
        --scheme internet-facing --ip-address-type ipv4 --subnets "${SUBNET_IDS[@]}" \
        --security-groups "$SG_ALB" --tags "${TAGS[@]}" | jq -c '.LoadBalancers[0]')
fi
ALB_ARN=$(jq -r '.LoadBalancerArn' <<< "$ALB")
DNS=$(jq -r '.DNSName' <<< "$ALB")
if [[ -n $CIDRS ]]; then
    aws_cli elbv2 set-security-groups --load-balancer-arn "$ALB_ARN" --security-groups "$SG_ALB" >/dev/null
fi
if [[ -z $TG_ARN ]]; then
    TG_ARN=$(aws_cli elbv2 create-target-group --name "$TG_NOME" --protocol HTTP --port 8080 \
        --target-type instance --vpc-id "$VPC" --tags "${TAGS[@]}" \
        --query 'TargetGroups[0].TargetGroupArn' --output text)
fi
aws_cli elbv2 modify-target-group --target-group-arn "$TG_ARN" --health-check-path /health \
    --health-check-interval-seconds 10 --health-check-timeout-seconds 4 \
    --healthy-threshold-count 2 --unhealthy-threshold-count 2 --matcher HttpCode=200 >/dev/null
aws_cli elbv2 modify-target-group-attributes --target-group-arn "$TG_ARN" \
    --attributes Key=deregistration_delay.timeout_seconds,Value=10 >/dev/null
LISTENER=$(aws_cli elbv2 describe-listeners --load-balancer-arn "$ALB_ARN" \
    | jq -r '.Listeners[] | select(.Port == 80) | .ListenerArn')
if [[ -z $LISTENER ]]; then
    aws_cli elbv2 create-listener --load-balancer-arn "$ALB_ARN" --protocol HTTP --port 80 \
        --default-actions "Type=forward,TargetGroupArn=$TG_ARN" --tags "${TAGS[@]}" >/dev/null
else
    aws_cli elbv2 describe-tags --resource-arns "$LISTENER" \
        | jq '.TagDescriptions[0].Tags' | requer_tags "$LISTENER"
    aws_cli elbv2 modify-listener --listener-arn "$LISTENER" \
        --default-actions "Type=forward,TargetGroupArn=$TG_ARN" >/dev/null
fi

TEMP=$(mktemp -d)
trap 'rm -rf -- "$TEMP"' EXIT
cat > "$TEMP/deploy.env" <<ENV
AWS_DEFAULT_REGION=$REGIAO
AWS_METADATA_SERVICE_TIMEOUT=2
AWS_METADATA_SERVICE_NUM_ATTEMPTS=3
SQS_QUEUE_URL=$FILA
DDB_VERIFICACOES=$T_VERIFICACOES
DDB_RESULTADOS=$T_RESULTADOS
SQS_VISIBILITY_SECONDS=90
SQS_WAIT_SECONDS=10
PORTAL_PUBLIC_ORIGIN=http://$DNS
PORTAL_INTERNAL_ORIGIN=http://api:8080
PORTAL_LATENCY_MS=$LATENCIA
WORKER_THREADS=$THREADS
ENV
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner --exclude=__pycache__ \
    -czf "$TEMP/app.tar.gz" api worker shared requirements.txt .dockerignore scripts/aws_runtime.sh \
    -C "$TEMP" deploy.env
REVISAO=$(sha256sum "$TEMP/app.tar.gz" | cut -d ' ' -f 1)
aws_cli s3 cp "$TEMP/app.tar.gz" "s3://$BUCKET/app.tar.gz" --only-show-errors
{
    printf '#!/bin/bash\nBUCKET=%q\nREGIAO=%q\n' "$BUCKET" "$REGIAO"
    cat scripts/aws_bootstrap.sh
} > "$TEMP/user-data.sh"

declare -A ALVOS_REDE=()
for SUBNET in "${SUBNET_IDS[@]}"; do
    ATUAL=$(jq -c --arg s "$SUBNET" '.[] | select(.SubnetId == $s)' <<< "$EXISTENTES")
    if [[ -z $ATUAL ]]; then
        ID=$(aws_cli ec2 run-instances --image-id "$AMI" --instance-type "${TIPOS_SUBREDE[$SUBNET]}" --count 1 \
            --iam-instance-profile Name=LabInstanceProfile \
            --metadata-options HttpTokens=required,HttpPutResponseHopLimit=2,HttpEndpoint=enabled \
            --network-interfaces "DeviceIndex=0,SubnetId=$SUBNET,Groups=$SG_EC2,AssociatePublicIpAddress=true,DeleteOnTermination=true" \
            --block-device-mappings "DeviceName=$DISCO,Ebs={VolumeType=gp3,VolumeSize=8,Encrypted=true,DeleteOnTermination=true}" \
            --credit-specification CpuCredits=standard \
            --user-data "file://$TEMP/user-data.sh" \
            --tag-specifications \
              "ResourceType=instance,Tags=[{Key=Name,Value=$PROJETO},{Key=Project,Value=$PROJETO},{Key=ManagedBy,Value=$GESTOR}]" \
              "ResourceType=volume,Tags=[{Key=Project,Value=$PROJETO},{Key=ManagedBy,Value=$GESTOR}]" \
              "ResourceType=network-interface,Tags=[{Key=Project,Value=$PROJETO},{Key=ManagedBy,Value=$GESTOR}]" \
            --query 'Instances[0].InstanceId' --output text)
    else
        ID=$(jq -r '.InstanceId' <<< "$ATUAL")
    fi
    ALVOS_REDE[$SUBNET]=$ID
    printf 'EC2 %s na sub-rede %s\n' "$ID" "$SUBNET"
done

esperar_aws() {
    local prazo=$1
    shift
    timeout "$prazo" aws --region "$REGIAO" --output json --no-cli-pager \
        --cli-connect-timeout 3 --cli-read-timeout 20 "$@"
}

aguardar_alvo() {
    local id=$1 limite=$2 agora anterior=""
    while :; do
        agora=$(esperar_aws 12s elbv2 describe-target-health \
            --target-group-arn "$TG_ARN" --targets "Id=$id" \
            --query 'TargetHealthDescriptions[0].TargetHealth' --output json) || return 1
        if [[ $agora != "$anterior" ]]; then
            jq -r --arg id "$id" '"ALB \($id) \(.State) \(.Reason // "") \(.Description // "")"' <<< "$agora"
            anterior=$agora
        fi
        if [[ $(jq -r '.State' <<< "$agora") == healthy ]]; then
            return 0
        fi
        ((SECONDS < limite)) || break
        sleep 10
    done
    printf 'O alvo %s não ficou saudável em 420 s. Diagnóstico: ./scripts/diagnose.sh %s\n' "$id" "$id" >&2
    esperar_aws 15s ec2 get-console-output --latest --instance-id "$id" --query Output --output text \
        | tail -n 45 >&2 || true
    return 1
}

printf 'ALB aguardando alvos saudáveis: http://%s/\n' "$DNS"
AGUARDANDO=()
ATUALIZAR=()
declare -A PRESERVADOS=()
for SUBNET in "${SUBNET_IDS[@]}"; do
    ID=${ALVOS_REDE[$SUBNET]}
    ATUAL=$(jq -c --arg s "$SUBNET" '.[] | select(.SubnetId == $s)' <<< "$EXISTENTES")
    if [[ -n $ATUAL ]]; then
        ESTADO=$(jq -r '.State.Name' <<< "$ATUAL")
        ANTERIOR=$(jq -r '.Tags[]? | select(.Key == "Revision") | .Value' <<< "$ATUAL")
        # Sem revisão registrada, preserve a instância em seu primeiro bootstrap.
        if [[ $ESTADO == running && $MODO == --retomar ]]; then
            PRESERVADOS[$ID]=1
            printf 'Mantendo a EC2 %s em execução\n' "$ID"
        elif [[ $ESTADO == running && -n $ANTERIOR && $ANTERIOR != "$REVISAO" ]]; then
            ATUALIZAR+=("$ID")
            continue
        fi
        if [[ $ESTADO == stopping ]]; then
            esperar_aws 180s ec2 wait instance-stopped --instance-ids "$ID"
            ESTADO=stopped
        fi
        if [[ $ESTADO == stopped ]]; then
            aws_cli ec2 start-instances --instance-ids "$ID" >/dev/null
        fi
    fi
    esperar_aws 120s ec2 wait instance-running --instance-ids "$ID"
    aws_cli elbv2 register-targets --target-group-arn "$TG_ARN" --targets "Id=$ID"
    AGUARDANDO+=("$ID")
done
LIMITE=$((SECONDS + 420))
FALHAS=0
for ID in "${AGUARDANDO[@]}"; do
    if aguardar_alvo "$ID" "$LIMITE"; then
        if [[ -z ${PRESERVADOS[$ID]:-} ]]; then
            aws_cli ec2 create-tags --resources "$ID" --tags "Key=Revision,Value=$REVISAO"
        fi
    else
        FALHAS=1
    fi
done
((FALHAS == 0)) || falhar "Implantação incompleta. As instâncias e o ALB foram preservados."

for ID in "${ATUALIZAR[@]}"; do
    aws_cli elbv2 deregister-targets --target-group-arn "$TG_ARN" --targets "Id=$ID"
    esperar_aws 90s elbv2 wait target-deregistered --target-group-arn "$TG_ARN" --targets "Id=$ID"
    aws_cli ec2 stop-instances --instance-ids "$ID" >/dev/null
    esperar_aws 180s ec2 wait instance-stopped --instance-ids "$ID"
    aws_cli ec2 start-instances --instance-ids "$ID" >/dev/null
    esperar_aws 120s ec2 wait instance-running --instance-ids "$ID"
    aws_cli elbv2 register-targets --target-group-arn "$TG_ARN" --targets "Id=$ID"
    aguardar_alvo "$ID" "$((SECONDS + 420))"
    aws_cli ec2 create-tags --resources "$ID" --tags "Key=Revision,Value=$REVISAO"
done

printf 'LinkCheck: http://%s/\nPortal: http://%s/portal\n' "$DNS" "$DNS"
