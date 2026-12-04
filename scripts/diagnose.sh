#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
[[ $# == 1 && $1 =~ ^i-[0-9a-f]+$ ]] || falhar "Uso: $0 i-IDENTIFICADOR"
ID=$1
export AWS_MAX_ATTEMPTS=1
conectar_aws

EC2=$(instancias_projeto | jq -c --arg id "$ID" '.[] | select(.InstanceId == $id)')
[[ -n $EC2 ]] || falhar "$ID não pertence ao projeto $PROJETO."
printf '\nEstado e rede da EC2\n'
jq '{id:.InstanceId, estado:.State.Name, zona:.Placement.AvailabilityZone,
     tipo:.InstanceType, subnet:.SubnetId, ipv4:.PublicIpAddress, perfil:.IamInstanceProfile.Arn,
     security_groups:.SecurityGroups}' <<< "$EC2"
aws_cli ec2 describe-instance-status --instance-ids "$ID" --include-all-instances \
    --query 'InstanceStatuses[0].{System:SystemStatus.Status,Instance:InstanceStatus.Status}'

ALB=$(alb_projeto)
TG=$(tg_projeto)
if [[ -n $ALB && -n $TG ]]; then
    printf '\nALB e health check\n'
    jq '{dns:.DNSName, estado:.State.Code, security_groups:.SecurityGroups, zonas:.AvailabilityZones}' <<< "$ALB"
    aws_cli elbv2 describe-target-groups --target-group-arns "$TG" \
        --query 'TargetGroups[0].{port:Port,check_port:HealthCheckPort,path:HealthCheckPath,protocol:HealthCheckProtocol,matcher:Matcher.HttpCode}'
    aws_cli elbv2 describe-target-health --target-group-arn "$TG" --targets "Id=$ID"
    BASE=http://$(jq -r '.DNSName' <<< "$ALB")
    curl --silent --show-error --max-time 6 -w '\nHTTP %{http_code}\n' "$BASE/health" || true
fi

printf '\nRegras dos Security Groups e rota de saída\n'
mapfile -t GRUPOS < <(jq -rn --argjson ec2 "$EC2" --argjson alb "${ALB:-null}" \
    '($ec2.SecurityGroups | map(.GroupId)) + ($alb.SecurityGroups // []) | unique[]')
aws_cli ec2 describe-security-groups --group-ids "${GRUPOS[@]}" \
    --query 'SecurityGroups[].{id:GroupId,nome:GroupName,entrada:IpPermissions,saida:IpPermissionsEgress}'
SUBNET=$(jq -r .SubnetId <<< "$EC2")
VPC=$(jq -r .VpcId <<< "$EC2")
aws_cli ec2 describe-route-tables --filters "Name=vpc-id,Values=$VPC" \
    | jq --arg subnet "$SUBNET" '
        .RouteTables | (map(select(any(.Associations[]?; .SubnetId == $subnet))) | first)
        // (map(select(any(.Associations[]?; .Main))) | first)
        | {id:.RouteTableId, rota_default:[.Routes[]? | select(.DestinationCidrBlock == "0.0.0.0/0")]}'

printf '\nConsole da EC2\n'
if CONSOLE=$(aws_cli ec2 get-console-output --latest --instance-id "$ID" 2>/dev/null) ||
    CONSOLE=$(aws_cli ec2 get-console-output --instance-id "$ID"); then
    jq -r '.Timestamp // "Carimbo de tempo indisponível"' <<< "$CONSOLE"
    jq -r '.Output // ""' <<< "$CONSOLE" | tail -n 65
fi

printf '\nAcesso ao sistema operacional via SSM\n'
if ! SSM=$(aws_cli ssm describe-instance-information --filters "Key=InstanceIds,Values=$ID" \
    --query 'InstanceInformationList[0].PingStatus' --output text); then
    echo "O perfil atual não conseguiu consultar o Systems Manager."
    exit 0
fi
printf 'SSM: %s\n' "$SSM"
[[ $SSM == Online ]] || exit 0

PARAMETROS=$(jq -n --arg comandos "$(cat <<'GUEST'
printf '\nCloud-init e serviços\n'
cloud-init status --long || true
systemctl show cloud-final docker linkcheck --property=Id,ActiveState,SubState,Result
printf '\nÚltimas linhas do cloud-init\n'
tail -n 45 /var/log/cloud-init-output.log
printf '\nTransações de pacotes e recursos\n'
ps -eo pid,etime,stat,comm | awk 'NR == 1 || /dnf|rpm|containerd|dockerd/'
tail -n 15 /var/log/dnf.log 2>/dev/null || true
df -h /
free -m
printf '\nDocker e API\n'
journalctl --no-pager -u docker -u linkcheck -n 30
if command -v docker >/dev/null; then
    timeout 6s docker ps -a --format '{{.Names}} {{.Status}} {{.Ports}}' || true
    if docker container inspect linkcheck-worker >/dev/null 2>&1; then
        timeout 6s docker logs --tail 15 linkcheck-worker || true
    fi
fi
curl -fsS --max-time 4 http://127.0.0.1:8080/health || true
GUEST
)" '{commands:[$comandos],executionTimeout:["35"]}')
if ! COMANDO=$(aws_cli ssm send-command --document-name AWS-RunShellScript --instance-ids "$ID" \
    --comment 'Diagnostico de boot LinkCheck' --timeout-seconds 45 --parameters "$PARAMETROS" \
    --query Command.CommandId --output text); then
    echo "O perfil atual não conseguiu executar o diagnóstico no SSM."
    exit 0
fi
for ESPERA in 1 2 4 8 12; do
    sleep "$ESPERA"
    if SAIDA=$(aws_cli ssm get-command-invocation --command-id "$COMANDO" --instance-id "$ID" \
        2>/dev/null); then
        case $(jq -r .Status <<< "$SAIDA") in
            Pending|InProgress|Delayed) continue ;;
        esac
        jq -r '.Status, .StandardOutputContent, .StandardErrorContent' <<< "$SAIDA"
        exit 0
    fi
done
printf 'SSM ainda sem resultado. Consulte uma vez com:\naws ssm get-command-invocation --region %s --instance-id %s --command-id %s\n' \
    "$REGIAO" "$ID" "$COMANDO"
