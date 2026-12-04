# Estimativa mensal na AWS

Região **US East (N. Virginia), us-east-1**. Referência de 730 horas, 1.000 verificações por mês e 2 milhões de links. Os valores abaixo são uma estimativa aritmética das tarifas públicas consultadas em 3 de dezembro de 2026, em USD, antes de franquias, impostos e créditos do laboratório. O tráfego fica limitado aos CIDRs da equipe.

| Recurso na calculadora | Parâmetro para informar | Tarifa de referência | USD/mês |
|---|---|---:|---:|
| Amazon EC2 | 2 t3.micro, Linux, x86, tenancy compartilhada, On-Demand, 730 h por instância, créditos Standard | 0,0104 por instância-hora | 15,184 |
| Amazon EBS | 2 volumes gp3 × 8 GiB, 3.000 IOPS e 125 MiB/s incluídos, 730 h | 0,08 por GB-mês | 1,280 |
| Elastic Load Balancing | 1 Application Load Balancer por 730 h, IPv4, 0,25 LCU médio ou 182,5 LCU-h | 0,0225 por hora + 0,008 por LCU-h | 17,885 |
| Amazon VPC / IPv4 | 4 IPv4 em uso continuamente, 2 nas EC2 e 2 no ALB, 2.920 IP-h | 0,005 por IP-h | 14,600 |
| Amazon DynamoDB | Standard on-demand. Verificações 0,05 GB / 0,01 M WRU / 0,10 M RRU. Resultados 0,95 GB / 0,39 M WRU / 2,90 M RRU | 0,25 por GB-mês + 0,625 por milhão WRU + 0,125 por milhão RRU | 0,875 |
| Amazon SQS | Standard, 600 mil chamadas/mês, mensagens inferiores a 64 KB e SSE-SQS | 0,40 por milhão | 0,240 |
| Amazon S3 | Standard, 0,01 GB, 10 PUT, 40 GET, 0 GB para internet | 0,023 por GB-mês + 0,005 / mil PUT + 0,0004 / mil GET | 0,0003 |
| Transferência | 1 GB de saída para internet, 0 GB interzona faturável como hipótese, entrada sem custo | 0,09 por GB de saída na faixa inicial, antes da franquia | 0,090 |
| **Total de referência bruto** | **Produção 24 h/dia** | | **50,154** |

O long polling de 10 s com dois Workers ociosos pode produzir até 525.600 chamadas ao longo de 730 h. O cenário de 600 mil também inclui envio, consumo, confirmação e renovação. As unidades do DynamoDB consideram itens de resultado com detalhes de 100 links e leituras repetidas do progresso. A capacidade do ALB deve ser ajustada com o consumo real observado. Security Groups, sub-redes e perfil preexistente não acrescentam uma linha de custo neste cenário. O script usa criptografia gerenciada pelo serviço ou pela conta, sem criar uma chave KMS dedicada.

**Maior linha** · ALB, aproximadamente US$ 17,89/mês. Para reduzir despesas do laboratório, remova o ambiente ao fim de cada janela, mantenha duas zonas enquanto estiver em uso e recrie por script. Apenas parar as EC2 conserva o custo do ALB e do EBS.

**Laboratório de 3 horas** · Cerca de US$ 0,20 em EC2, ALB, IPv4 e EBS, antes das chamadas e do tráfego, supondo que a remoção encerre todos os recursos ao fim da janela. Horas parciais do ALB, franquias compartilhadas e consumo do restante da conta afetam o valor final.

Use os tipos exibidos por `scripts/status.sh` ao salvar a estimativa. Caso as duas EC2 tenham tipos diferentes, informe cada uma em uma linha de EC2 e registre essa diferença ao analisar o benchmark.

## Salvar a estimativa exigida

1. Abra a [AWS Pricing Calculator](https://calculator.aws/#/) e selecione **Create estimate**.
2. Adicione os serviços da tabela em **US East (N. Virginia)** com as quantidades indicadas. Informe quatro endereços por 730 h, equivalentes a 2.920 IP-h. Se a calculadora incluir IPv4 em outra linha, ajuste para contar cada endereço uma vez. Para ALB, use 0,25 LCU médio ou preencha o campo de bytes processados com 0,25 GB/h e verifique se as demais dimensões ficam abaixo de 0,25 LCU.
3. Em **My Estimate → Share**, confirme e copie o link público gerado. Cole-o na seção 7 do documento da equipe. O link salvo está pendente. [Instruções oficiais de compartilhamento](https://docs.aws.amazon.com/pricing-calculator/latest/userguide/save-share-estimate.html)

Tarifas consultadas. [EC2 T3](https://aws.amazon.com/ec2/instance-types/t3/), [EBS](https://aws.amazon.com/ebs/pricing/), [ALB](https://aws.amazon.com/elasticloadbalancing/pricing/), [exemplo ALB em us-east-1](https://docs.aws.amazon.com/solutions/latest/prebid-server-deployment-on-aws/cost1.html), [VPC IPv4](https://aws.amazon.com/vpc/pricing/), [DynamoDB](https://aws.amazon.com/dynamodb/pricing/), [SQS e S3 no exemplo AWS](https://docs.aws.amazon.com/solutions/latest/automated-security-response-on-aws/cost.html), [S3](https://aws.amazon.com/s3/pricing/) e [transferência EC2](https://aws.amazon.com/ec2/pricing/on-demand/).
