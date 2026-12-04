---
title: "LinkCheck — Verificador Distribuído de Links"
lang: pt-BR
---

Modelo editável para a equipe do CESUPA. Reescrevam as decisões na própria voz e preencham os campos entre colchetes antes da entrega. Equipe · Augusto, Cesar, Filipe e Everton.

## 1. Tema

[Descrever quem usa o serviço, o problema dos links quebrados e por que a carga mínima é representativa.]

Dados da implementação · 20 páginas, 100 alvos por página, 2.000 URLs distintas. O portal produz 1.600 respostas HTTP 200 e 400 respostas HTTP 404. A API devolve o ID após registrar e distribuir o pedido. A verificação completa ocorre nos Workers.

## 2. Arquitetura

![Serviços, zonas de disponibilidade e canais de comunicação](diagrama.svg)

[Justificar fila e trabalhadores a partir de um requisito do Tema C. Substituir as zonas A e B pelas obtidas no Learner Lab.]

## 3. Serviços

| Serviço | Responsabilidade | Dados que possui | Chamada | Réplicas e zonas |
|---|---|---|---|---|
| API Flask + portal | Criar pedidos, descobrir páginas, enfileirar e consultar | Tabela de verificações | REST HTTP pelo ALB | 2 · [zonas] |
| Worker | Extrair e verificar links, confirmar entrega | Tabela de resultados | Consumo SQS | 2 · [zonas] |
| SQS Standard | Entregar tarefas por página | Mensagens e recibos | API AWS HTTPS | Multi-AZ gerenciado |
| DynamoDB | Persistir pedidos e resultados | Duas tabelas on-demand | API AWS HTTPS | Multi-AZ gerenciado |
| ALB | Distribuir HTTP às APIs saudáveis | Configuração e saúde dos alvos | HTTP, health check /health | 2 zonas · [zonas] |
| S3 Standard | Distribuir o pacote de implantação | app.tar.gz | API AWS HTTPS | Multi-AZ gerenciado |

## 4. Comunicação

| Chamada | Protocolo e timeout | Tentativas e backoff | Idempotência |
|---|---|---|---|
| Navegador → API | REST HTTP, 45 s POST e 12 s leitura | Até 3 no POST e no polling, 0,5 s e 1 s | Cabeçalho Idempotency-Key preservado |
| API / Worker → portal | HTTP dentro da rede Docker, 3 s Requests | Até 3 para conexão, timeout e 500/502/503/504, 0,5 s e 1 s | GET com destino fixo e redirecionamento desativado |
| API / Worker → DynamoDB e SQS | HTTPS, 2 s conexão e 5 s leitura | Até 3, SDK modo standard com backoff e jitter | Operações condicionais e união atômica das confirmações |
| Worker → ReceiveMessage | HTTPS, espera de 10 s e leitura de 20 s | Até 3, SDK modo standard | Visibilidade de 90 s, renovada a cada 30 s quando necessário |
| ALB → API | HTTP e health check com timeout de 4 s | Health checks a cada 10 s, 2 falhas marcam unhealthy | Health check GET |
| EC2 → S3 no boot | HTTPS, 3 s conexão e 30 s leitura | Até 3 por chamada AWS CLI | SHA-256 identifica a revisão do pacote baixado |

[Explicar a janela entre a publicação e o registro de confirmação. Repetir a chave usa o mesmo UUID e restabelece os envios pendentes. A chave da página garante um único resultado persistido mesmo que o SQS Standard entregue uma tarefa de novo.]

## 5. Dados e consistência

| Dado | Local | Quem escreve e lê | Onde está a cópia | Atualização observada |
|---|---|---|---|---|
| Pedido e manifesto | Verificações, PK verificacao_id | API escreve e lê | DynamoDB em três AZ da região | GetItem forte observa gravações já confirmadas |
| Confirmações de envio | Conjunto de IDs na mesma tabela | API escreve e lê | Mesma replicação | União atômica e leitura forte no pedido repetido |
| Atividade e resultado por página | Resultados, PK verificacao_id e SK pagina_id | Worker escreve e lê, API lê | DynamoDB em três AZ da região | Query forte, progresso por chaves concluídas |
| Histórico | Varredura da tabela de verificações | API lê | Mesma replicação | Scan forte por leitura, com possíveis mudanças durante a varredura |
| Entrega | SQS Standard regional | API produz, Worker consome | SQS em múltiplas AZ | Entrega pelo menos uma vez, ordem por melhor esforço |
| Pacote | S3 Standard privado | CLI publica, EC2 lê | S3 em múltiplas AZ | Leitura forte após PUT bem-sucedido |

[Explicar por que o histórico poderia aceitar algum atraso e por que o progresso em andamento usa leituras fortes. Se a equipe trocar o histórico por consistência eventual, a AWS não garante um teto fixo de atraso.]

Referências AWS. [Replicação do DynamoDB](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/disaster-recovery-resiliency.html) e [leitura consistente](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadConsistency.html).

## 6. Falhas

| Evento | O que o usuário percebe | Recuperação ou tratamento |
|---|---|---|
| EC2 cai com página em andamento | A página fica pendente até a recuperação. O ALB detecta a perda do alvo. | SQS volta a disponibilizar a mensagem quando a visibilidade expira |
| API registra, mas publica parcialmente | 503 com ID para nova tentativa | POST com a mesma chave reenvia as páginas sem confirmação |
| Worker grava e cai antes de excluir a mensagem | Página já aparece concluída | Worker seguinte lê a linha forte e confirma a entrega repetida |
| Alvo HTTP cai ou retorna 5xx | Link pode aparecer indisponível | Classificação depois de até 3 tentativas |
| Portal não fornece o HTML da página | Página com erro e verificação em ERRO quando terminar | Registrar o erro depois das tentativas limitadas |

| Evidência AWS | Valor observado |
|---|---|
| Pedido, zona e ID da EC2 parada | `791926e4-0b50-596b-a6a0-175c2ab30ca9` · `us-east-1a` · `i-03f9a9a64068cae18` |
| Página e Worker que receberam a reentrega | Página 05, segundo recebimento em `i-00b3f4cceac184963`, `us-east-1b` |
| Parada solicitada / aceita / conclusão (UTC) | 03/12/2026 · 18:11:48.338 / 18:11:49.981 / 18:13:53.222 |
| API restante observada | HTTP 200 às 18:11:59.301 UTC, 9,320 s após o aceite |
| Recuperação = conclusão − parada aceita | 123,241 s |
| Páginas distintas / links distintos | 20 / 2.000 |

| Ambiente | Workers | Threads por Worker | Latência | Links | Tempo | Links/s | Speedup | Eficiência |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| AWS · funcional | 2 | 10 | 350 ms | 2.000 | 35,705 s | 56,015 | — | — |
| AWS · comparativo | 1 / 2 | [ ] | [ ] | 2.000 | [ ] | [ ] | [ ] | [ ] |

## 7. Custo

| Recurso | Quantidade / hipótese | USD/mês na calculadora |
|---|---|---:|
| EC2 | 2 t3.micro Linux On-Demand, 730 h cada | [ ] |
| EBS | 2 gp3 de 8 GiB | [ ] |
| ALB | 1, 730 h, 0,25 LCU médio | [ ] |
| IPv4 | 4, 730 h | [ ] |
| DynamoDB | 1 GB, 0,4 milhão WRU, 3 milhões RRU | [ ] |
| SQS | 0,6 milhão de chamadas Standard | [ ] |
| S3 Standard | 0,01 GB, 10 PUT e 40 GET | [ ] |
| Transferência | 1 GB de saída internet e 0 GB interzona faturável como hipótese | [ ] |
| Total | us-east-1 | [ ] |

[Inserir link salvo da AWS Pricing Calculator, data da estimativa, recurso mais caro e proposta de redução. Ver custos.md.]

## 8. Alternativas descartadas

| Decisão para revisar em equipe | Alternativa | Motivo a validar |
|---|---|---|
| Serviço de entrada + fila + trabalhadores | Endpoint monolítico com processamento síncrono | Tempo da requisição fica associado à carga inteira e às falhas do processo |
| Mensagem por página | Mensagem única por pedido | Uma tarefa única impede as duas EC2 de trabalhar no mesmo pedido |
| [decisão da equipe] | [alternativa] | [motivo] |

## 9. Uso de IA

Codex (OpenAI) apoiou a implementação e revisão do código Python, frontend, contêineres e scripts de implantação, teste e benchmark. Também preparou este modelo de campos, o diagrama e os roteiros de apoio. ChatGPT [registrar usos adicionais reais da equipe, ou indicar que não houve uso separado]. A equipe revisa o código e redige e valida o documento final e as justificativas.
