#!/usr/bin/env bash
source "$(dirname "$0")/aws_common.sh"
conectar_aws
INSTANCIAS=$(instancias_projeto)
mapfile -t IDS < <(jq -r '.[] | select(.State.Name == "running" or .State.Name == "pending") | .InstanceId' <<< "$INSTANCIAS")
if (("${#IDS[@]}" > 0)); then
    aws_cli ec2 stop-instances --instance-ids "${IDS[@]}"
    aws_cli ec2 wait instance-stopped --instance-ids "${IDS[@]}"
fi
printf 'EC2 paradas. O ALB e os volumes EBS continuam provisionados.\n'
