# LinkCheck — Verificador Distribuído de Links

Projeto do CESUPA para Sistemas Distribuídos e Paralelos, com o professor Fábio Araújo. Tema C, verificação de links de um portal.

**Equipe** · Augusto, Cesar, Filipe e Everton

## Instalação no Windows e no Linux

Para usar a [interface do LinkCheck](http://linkcheck-fabio-alb-1086188719.us-east-1.elb.amazonaws.com/), basta um navegador e um IPv4 autorizado. Para operar o projeto na AWS, siga a instalação abaixo. O Docker e a aplicação são instalados pelo deploy nas EC2.

### Windows

- **Consultar ou autorizar o próprio IPv4** · Para consultar, use o navegador ou o PowerShell. Para adicionar a regra com seu acesso autorizado, instale a [AWS CLI v2 para Windows](https://awscli.amazonaws.com/AWSCLIV2.msi), reabra o PowerShell e confira com `aws --version`. Siga o bloco PowerShell em [Acesso da equipe à interface](#acesso-da-equipe-à-interface).
- **Rodar deploy, status ou demonstração de falha** · Use Ubuntu via WSL. No PowerShell como administrador, rode o comando abaixo. Reinicie o Windows se a instalação pedir, abra o aplicativo **Ubuntu** e siga o bloco Linux. Abra a pasta do projeto no terminal do Ubuntu. Se estiver no disco C:, o caminho começa com `/mnt/c/Users/`. [Instalação do WSL](https://learn.microsoft.com/windows/wsl/install)

```powershell
wsl --install -d Ubuntu
```

### Linux ou Ubuntu no WSL

No Ubuntu, Debian ou Zorin, instale os utilitários de terminal. Para rodar deploy e testes, use Python 3.11 ou superior.

```bash
sudo apt update
sudo apt install -y curl unzip jq python3
python3 --version
aws --version
```

Se a AWS CLI v2 ainda não estiver instalada, rode o bloco abaixo em Linux x86_64. Para outra arquitetura ou para atualizar uma instalação existente, use o instalador correspondente. [Guia oficial da AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)

```bash
(
  set -e
  pasta_cli=$(mktemp -d)
  trap 'rm -rf -- "$pasta_cli"' EXIT
  curl -fsSL https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o "$pasta_cli/awscliv2.zip"
  unzip -q "$pasta_cli/awscliv2.zip" -d "$pasta_cli"
  sudo "$pasta_cli/aws/install"
)
aws --version
```

## Learner Lab e instâncias antes da gravação

| Quem | O que precisa estar disponível |
|---|---|
| **Augusto** | Acesso autorizado à conta do projeto. Terminal Linux ou Ubuntu no WSL com AWS CLI para mostrar as EC2 e o ALB. |
| **Cesar** | Para narrar, use a captura da interface. Para demonstrar ao vivo, use navegador com IPv4 autorizado e as duas EC2 em execução. |
| **Filipe** | Para narrar, use a captura das duas tabelas. Para demonstrar ao vivo, use acesso autorizado ao DynamoDB do projeto em `us-east-1`. |
| **Everton** | Para narrar, use a captura da falha e dos custos. Para demonstrar ao vivo, use acesso autorizado à conta do projeto, duas EC2 saudáveis e confirmação da equipe antes da parada. |

**Gravações separadas com evidências:** o Filipe explica os dados usando o [resultado funcional](resultados/funcional-aws.json). O Everton explica a reentrega usando o [registro da falha](resultados/falha-aws-791926e4-0b50-596b-a6a0-175c2ab30ca9.json). Cada um pode abrir os arquivos no próprio computador. Como a lauda pede o banco no console e a parada da EC2 ao vivo, confirmem com o professor se esse formato pode valer como demonstração.

**Gravações narradas depois.** Se o professor aprovar, Augusto prepara as capturas sem áudio e envia o trecho com o roteiro de cada integrante. Cesar recebe o fluxo da interface, Filipe recebe as duas tabelas e Everton recebe o teste de falha e os custos. Cada integrante grava a voz no próprio computador e usa os números que aparecem no seu trecho. Gravem apenas as janelas da demonstração e mantenham os horários da falha visíveis.

Para iniciar uma sessão própria no **AWS Academy Learner Lab**, entre pelo curso da AWS Academy disponibilizado pela instituição. Os recursos do LinkCheck aparecem na conta onde ele foi implantado. Para o console ou a CLI, use somente seu próprio acesso autorizado pelo curso e confirme que ele mostra os recursos do projeto. [AWS Academy Learner Lab](https://aws.amazon.com/training/awsacademy/)

**Responsável pelo ambiente:** abra o Learner Lab do projeto, clique em **Start Lab** e aguarde o indicador verde. Se usar a CLI, obtenha as credenciais temporárias em **AWS Details → AWS CLI** e configure-as fora da pasta do projeto. No Linux e no WSL, o arquivo é `~/.aws/credentials`. No PowerShell nativo, fica em `%USERPROFILE%\.aws\credentials`. A instalação e o perfil do Windows e do WSL devem ser conferidos no terminal em que o comando será executado.

Abra a raiz do projeto no Linux ou Ubuntu no WSL e confira os dois alvos. Se a sessão anterior parou as EC2 e o ALB do projeto ainda existe, o comando de retomada religa as máquinas e mantém os IPv4 autorizados.

```bash
aws sts get-caller-identity --region us-east-1
./scripts/status.sh
```

Se as EC2 estiverem paradas, rode:

```bash
env -u TEAM_CIDRS ./scripts/deploy.sh --retomar
```

Antes de capturar a interface ou o teste de falha, aguarde as duas EC2 em execução e os dois alvos `healthy`. O script de falha começa nesse estado e interrompe uma instância durante o teste. Se o projeto ainda precisar ser criado ou tiver sido removido, siga [Implantar no AWS Academy Learner Lab](#implantar-no-aws-academy-learner-lab) e use a URL impressa pelo deploy.

## Acesso da equipe à interface

Cada integrante deve autorizar o **próprio IPv4 público** da rede que vai usar para abrir ou gravar a [interface do LinkCheck](http://linkcheck-fabio-alb-1086188719.us-east-1.elb.amazonaws.com/). Faça isso pelo terminal com a AWS CLI autenticada na mesma conta do Learner Lab onde o projeto foi implantado. A regra libera a porta HTTP 80 apenas para aquele endereço, com o sufixo `/32`.

### Linux (Bash)

Abra o terminal na rede que vai usar e execute:

```bash
IPV4=$(curl -4fsS --max-time 8 https://checkip.amazonaws.com) &&
printf 'Seu CIDR: %s/32\n' "$IPV4" &&
SG_ALB=$(aws elbv2 describe-load-balancers --region us-east-1 --names linkcheck-fabio-alb \
  --query 'LoadBalancers[0].SecurityGroups[0]' --output text) &&
aws ec2 authorize-security-group-ingress --region us-east-1 --group-id "$SG_ALB" \
  --protocol tcp --port 80 --cidr "$IPV4/32"
```

### Windows (PowerShell)

Abra o PowerShell na rede que vai usar e execute:

```powershell
$IPv4 = curl.exe -4fsS --max-time 8 https://checkip.amazonaws.com
if ($LASTEXITCODE -ne 0 -or -not $IPv4) { throw 'Não foi possível descobrir seu IPv4 público.' }
$CIDR = "$($IPv4.Trim())/32"
Write-Host "Seu CIDR: $CIDR"
$SG_ALB = aws elbv2 describe-load-balancers --region us-east-1 --names linkcheck-fabio-alb --query 'LoadBalancers[0].SecurityGroups[0]' --output text
if ($LASTEXITCODE -ne 0 -or $SG_ALB -notmatch '^sg-[0-9a-f]+$') { throw 'Confira o acesso ao Learner Lab do projeto.' }
aws ec2 authorize-security-group-ingress --region us-east-1 --group-id $SG_ALB --protocol tcp --port 80 --cidr $CIDR
```

Depois, abra o link no navegador. Se a AWS retornar `InvalidPermission.Duplicate`, esse IPv4 já está autorizado. Se precisar apenas descobrir o endereço, execute a primeira linha do seu bloco ou abra a [consulta de IP da AWS](https://checkip.amazonaws.com/). Caso você não tenha permissão para editar o grupo de segurança, envie apenas o IPv4 com `/32` a quem administra o Learner Lab. Se mudar de rede ou o IPv4 mudar, execute os passos novamente. [Referência do comando AWS CLI](https://docs.aws.amazon.com/cli/latest/reference/ec2/authorize-security-group-ingress.html)

Para preservar os acessos adicionados individualmente ao retomar a implantação, execute `env -u TEAM_CIDRS ./scripts/deploy.sh --retomar` no Linux. Se definir `TEAM_CIDRS`, informe a lista completa da equipe, pois o deploy ajusta as regras para essa lista.

## Roteiros da apresentação

1. [Augusto · implantação e arquitetura](docs/apresentacao/01_augusto.md)
2. [Cesar · comunicação e paralelismo](docs/apresentacao/02_cesar.md)
3. [Filipe · dados e consistência](docs/apresentacao/03_filipe.md)
4. [Everton · teste de falha e custos](docs/apresentacao/04_everton.md)

A lauda prevê demonstração ao vivo e arguição individual. Se o professor autorizar gravações separadas, mantenham a ordem dos roteiros e mostrem o horário real nas demonstrações.

## O que o LinkCheck faz

LinkCheck descobre 20 páginas de um portal fictício e verifica os 100 links de cada página com HTTP. A carga prevista é de **2.000 URLs distintas, 1.600 respostas 200 e 400 respostas 404**. A página inicial serve para descobrir as páginas e fica fora da contagem. Os estados são Pendente, Processando, Concluído e Erro. Links individuais também podem ficar indisponíveis.

## Arquitetura

O navegador usa REST com a API Flask. A API registra o pedido no DynamoDB e envia ao SQS uma tarefa por página. Dois Workers independentes retiram tarefas da mesma fila, executam páginas em paralelo com `ThreadPoolExecutor` e gravam os resultados no DynamoDB. A API consulta esses resultados com leitura forte. A interface usa HTML, CSS e JavaScript com polling HTTP.

Na AWS, cada EC2 hospeda uma API e um Worker em contêineres distintos. Um Application Load Balancer (ALB) distribui as chamadas REST pelas duas zonas. Cada Worker acessa a réplica local do portal por HTTP dentro da rede Docker. Uma origem pública configurada identifica as URLs exibidas. A origem interna fixa, os caminhos permitidos e a desativação de redirecionamentos controlam para onde as requisições saem.

Python 3.11+, Flask, Gunicorn, Requests, BeautifulSoup, Boto3, Docker, AWS CLI e Bash. A execução e os testes funcionais usam o Learner Lab. Veja o [diagrama](docs/diagrama.svg) e o [modelo de arquitetura](docs/arquitetura_base.md).

## Verificação via REST

```bash
read -r -p 'URL base do deploy (http://…): ' BASE
PORTAL=$(curl -fsS "$BASE/health" | jq -r .portal)
CHAVE=$(python3 -c 'from uuid import uuid4; print(uuid4())')
enviar() {
  curl -fsS --max-time 15 "$BASE/api/verificacoes" \
    -H 'Content-Type: application/json' -H "Idempotency-Key: $CHAVE" \
    --data "$(jq -n --arg url "$PORTAL" '{url: $url}')"
}
PEDIDO=$(enviar)
ID=$(jq -r .id <<< "$PEDIDO")
printf '%s\n' "$PEDIDO"
enviar
curl -fsS "$BASE/api/verificacoes/$ID" | jq .
curl -fsS "$BASE/api/verificacoes/$ID/resultado" | jq 'del(.paginas)'
curl -fsS "$BASE/api/verificacoes" | jq .
```

Uma resposta `503` com ID indica distribuição incompleta. Reenvie o mesmo corpo com a mesma chave para publicar as páginas sem confirmação. Uma entrega repetida pode disparar trabalho HTTP novamente. O par `(verificacao_id, pagina_id)` e a escrita condicional protegem o resultado final.

## Implantar no AWS Academy Learner Lab

1. Abra **AWS Academy Learner Lab** no curso e selecione **Start Lab**. Quando o indicador ficar verde, abra **AWS Details → AWS CLI**.
2. Use AWS CLI v2, `jq`, `curl` e Python 3.11+ na máquina que fará a implantação. Use AWS CLI v2 atual para a opção `--skip-os-shutdown` no teste. O user data instala o Docker nas EC2.
3. Reutilize o perfil que já funciona com `aws sts get-caller-identity`. Para criar um perfil, preencha `[learner-lab]` em `~/.aws/credentials` com os três campos fornecidos pelo laboratório, `aws_access_key_id`, `aws_secret_access_key` e `aws_session_token`, e exporte `AWS_PROFILE=learner-lab`. Atualize as credenciais quando a sessão expirar.
4. Defina os CIDRs IPv4 públicos autorizados da equipe. O script seleciona duas sub-redes públicas existentes em zonas diferentes, prefere a VPC padrão e usa `LabInstanceProfile`/`LabRole` nas EC2. A pré-checagem consulta os serviços e usa `--dry-run` nas operações EC2 de criação.

```bash
aws sts get-caller-identity --region us-east-1
read -r -p 'CIDRs IPv4 autorizados, separados por vírgula: ' TEAM_CIDRS
export TEAM_CIDRS
./scripts/deploy.sh --preflight
./scripts/deploy.sh
./scripts/status.sh
```

Para autorizar o IP público IPv4 da máquina atual, atribua `TEAM_CIDRS="$(curl -4fsS --max-time 8 https://checkip.amazonaws.com | tr -d '\r\n')/32"`. Acrescente os CIDRs dos demais integrantes separados por vírgula.

Abra a URL impressa pelo deploy e clique em **Abrir portal de teste**. Inicie uma verificação, acompanhe o progresso, filtre por **Quebrados** e repita a solicitação com a mesma chave. O script usa Amazon Linux 2023 x86_64 e prefere `t3.micro`. Para cada EC2 nova, consulta os tipos ofertados na zona e verifica a permissão de lançamento. Se precisar fixar o tipo da nova EC2, informe, por exemplo, `INSTANCE_TYPE=t3a.micro`. Uma EC2 existente mantém o tipo atual. O ALB aceita HTTP na porta 80 dos CIDRs da equipe. As EC2 aceitam HTTP na porta 8080 do grupo do ALB. SSH fica fechado.

O deploy reutiliza recursos com as duas tags do projeto e religa EC2 paradas. Se o pacote e sua configuração mudarem, atualiza as EC2 uma por vez. A atualização exige acesso das instâncias ao S3 e aos repositórios de pacotes pela saída da sub-rede pública. Veja horário, zonas e saúde com `status.sh`. Consulte os logs de Worker do console serial da EC2, que pode demorar a refletir as últimas linhas.

```bash
read -r -p 'ID da EC2 da equipe: ' INSTANCIA
aws ec2 get-console-output --region us-east-1 --latest --instance-id "$INSTANCIA" \
  --query Output --output text | tail -n 80
```

### Diagnosticar uma EC2 que fica em running durante o deploy

O ALB verifica `/health` via HTTP na porta 8080. Consulte a resposta pelo ALB. A porta 8080 da EC2 recebe tráfego do grupo de segurança do balanceador. O status da EC2 cobre a máquina, e o status do alvo cobre a API.

```bash
read -r -p 'ID da EC2 do projeto: ' INSTANCIA
./scripts/diagnose.sh "$INSTANCIA"
```

O diagnóstico mostra o motivo do health check, as regras de rede, o carimbo do console e o log recente. Quando o agente SSM está online e o papel permite Run Command, coleta também cloud-init, DNF, serviço Docker e HTTP pelo loopback da EC2.

Se a API estiver saudável, o build do Worker tiver terminado e faltar o contêiner do Worker, inicie apenas esse contêiner por SSM. Encerre o processo do deploy antigo com Ctrl+C antes de executar o deploy atualizado. O modo `--retomar` publica o pacote corrigido, preserva as EC2 em execução e cria apenas as que faltarem. Se `TEAM_CIDRS` estiver ausente, mantém o grupo de segurança e os acessos já autorizados no ALB do projeto.

```bash
./scripts/resume_worker.sh "$INSTANCIA"
./scripts/deploy.sh --retomar
```

Se o console ou o SSM confirmar que o primeiro bootstrap falhou e não for possível corrigir na instância via SSM, reaplique o user data somente à EC2 afetada. Encerre o processo do deploy antigo com Ctrl+C antes de retomar. O script pede confirmação para parar a EC2 e reiniciá-la, mantendo o volume EBS e o ID. O IP público da EC2 pode mudar. [Execução de user data em reinicializações](https://repost.aws/knowledge-center/execute-user-data-ec2)

```bash
./scripts/recover_boot.sh "$INSTANCIA"
./scripts/deploy.sh
```

### Verificação funcional na AWS

Com os dois alvos saudáveis, execute um pedido real. O script verifica os códigos dos 2.000 endereços, as duas zonas, o progresso, a repetição pela mesma chave e o histórico. A evidência fica em `resultados/funcional-aws.json`.

```bash
read -r -p 'URL base mostrada no deploy (http://…): ' BASE
python3 scripts/benchmark.py --verificar --base "$BASE" --threads 10
```

### Benchmark

Use o mesmo ALB e as mesmas variáveis na primeira e na segunda rodada. Escolha uma das EC2 identificadas por `status.sh`, pare-a com a equipe ciente, e aguarde a API restante ficar saudável. Execute em uma sessão sem outras verificações em andamento. O deploy religa a segunda instância.

```bash
read -r -p 'URL base mostrada no deploy (http://…): ' BASE
read -r -p 'ID da EC2 do projeto que ficará desligada na fase 1: ' INSTANCIA
aws ec2 stop-instances --region us-east-1 --instance-ids "$INSTANCIA"
aws ec2 wait instance-stopped --region us-east-1 --instance-ids "$INSTANCIA"
./scripts/status.sh
python3 scripts/benchmark.py --fase 1 --base "$BASE" --threads 10
./scripts/deploy.sh --retomar
python3 scripts/benchmark.py --fase 2 --base "$BASE" --threads 10
```

O tempo vai do registro do pedido à última página persistida. A vazão é `2.000 / tempo`. O speedup é `T₁ / T₂`, e a eficiência é `speedup / 2 × 100`. Resultados em `resultados/benchmark-aws.json`.

### Demonstrar falha durante uma verificação

Com as duas zonas saudáveis, use `PORTAL_LATENCY_MS=350`, o padrão do deploy. Execute o roteiro com a equipe e confirme digitando a frase solicitada antes do envio. O script identifica uma página ativa, envia a ordem real de parada da EC2 pela AWS CLI, mostra a API restante e exige reentrega da mesma página ao Worker sobrevivente. Também checa a duração mínima de 30 segundos e as 2.000 URLs únicas.

```bash
./scripts/status.sh
./scripts/test_failure.sh
```

O arquivo em `resultados/falha-aws-<id>.json` registra a parada solicitada, a resposta da AWS indicando `stopping`, a conclusão no DynamoDB e o intervalo entre a resposta e a conclusão. Religue a EC2 com `./scripts/deploy.sh --retomar` após coletar os registros.

### Parar e remover

```bash
./scripts/stop.sh
./scripts/destroy.sh
```

Parar só as EC2 mantém EBS, ALB e dados provisionados. O destruidor pede confirmação com o nome do projeto e confere as tags antes de excluir os recursos. O script preserva VPC, sub-redes e IAM já existentes. Veja [custos e parâmetros da Calculadora AWS](docs/custos.md).

## Testes e limites

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python -m unittest discover -s tests -v
for script in scripts/*.sh; do bash -n "$script" || break; done
node --check api/static/script.js
```

- **Escopo.** Um único portal controlado, com estrutura e URLs conhecidas. Usa HTTP para a demonstração com acesso restrito por IPv4. Os serviços AWS usam HTTPS e IAM.
- **Publicação parcial.** O cliente repete o POST com a mesma chave para retomar as páginas pendentes. A API registra o manifesto antes da primeira publicação. A retenção da fila é de quatro dias.
- **Leituras.** O histórico exibe os 30 pedidos mais recentes a partir de uma varredura fortemente consistente, adequada ao volume acadêmico. Progresso e resultados também usam leituras fortes, sem contadores incrementais.
- **Falhas.** Marcas de atividade persistidas representam a última tentativa conhecida de uma página. Se um Worker cair, a marca permanece visível até a próxima tentativa. Uma falha na leitura do HTML após os retries é registrada como erro de página.
- **Validação.** Veja [evidências e pendências](docs/evidencias.md). A [pasta de roteiros](docs/apresentacao) mantém a ordem da lauda. A equipe deve obter autorização do professor para o formato gravado, pois a lauda prevê demonstração ao vivo e arguição individual.
# Validador-de-link-em-python
