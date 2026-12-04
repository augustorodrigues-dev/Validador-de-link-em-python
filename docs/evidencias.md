# Evidências e execução da entrega

## Verificações realizadas

| Verificação | Resultado observado |
|---|---|
| Testes unitários Python | 8 passaram. Exercitaram timeout configurado, três tentativas com backoff, conexão/503, 404/302, classificação, extração, caminhos autorizados e a geração dos 2.000 alvos com proporção 1.600/400. Usaram respostas controladas e a regra de geração do portal. |
| Sintaxe e exportação | Compilação Python, sintaxe Bash e sintaxe JavaScript passaram. O Pandoc gerou o HTML editável para impressão com o diagrama incorporado. |
| AWS · Primeira API | O diagnóstico executado pela equipe confirmou a EC2 `i-03f9a9a64068cae18` em `us-east-1a`, Docker ativo, alvo saudável no ALB e HTTP 200 em `/health`. O último registro disponível do console nesse diagnóstico era de 3 de dezembro de 2026 às 17:50:20 UTC. |
| AWS · Worker e retomada | O journal registrou `curl` com código 56 às 17:45:50 UTC, antes da inicialização do Worker. A retomada via SSM teve sucesso. Às 17:54:30 UTC, o log confirmou o Worker da EC2 `i-03f9a9a64068cae18` em `us-east-1a` com 10 threads, com a API ainda em execução. |
| AWS · Duas APIs no ALB | Na saída do deploy iniciado em 3 de dezembro de 2026 às 17:59:17 UTC, as EC2 `i-03f9a9a64068cae18` em `us-east-1a` e `i-00b3f4cceac184963` em `us-east-1b` apareceram com alvo saudável. Ambas usam `t3.micro`. O ALB informou a [URL da aplicação](http://linkcheck-fabio-alb-1086188719.us-east-1.elb.amazonaws.com/). |
| AWS · Segundo Worker | A equipe confirmou por SSM o processo na EC2 `i-00b3f4cceac184963` em `us-east-1b`, com 10 threads às 18:01:30 UTC. |
| AWS · Histórico | O histórico passou a responder HTTP 200 nas duas réplicas após aplicar o alias para `url` e recarregar o Gunicorn por SSM. |
| AWS · Teste funcional | O pedido `a3d8c1ff-ed17-5c8e-a66c-1d1985fe5875` concluiu 20 páginas e 2.000 links em 35,705 s, com 1.600 válidos, 400 quebrados e 0 indisponíveis. Houve trabalho simultâneo em duas zonas, com 10 threads por Worker e latência de 350 ms no portal. A repetição manteve o ID e o histórico apresentou uma ocorrência. [Evidência JSON](../resultados/funcional-aws.json) |
| AWS · Falha durante o processamento | No pedido `791926e4-0b50-596b-a6a0-175c2ab30ca9`, a AWS aceitou a parada da EC2 em `us-east-1a` às 18:11:49.981 UTC. O Worker em `us-east-1b` recebeu a página 05 pela segunda vez e o pedido concluiu às 18:13:53.222 UTC, com 20 páginas e 2.000 links distintos. A recuperação levou 123,241 s e a API restante respondeu em uma consulta 9,320 s após o aceite da parada. A equipe religou a EC2 e confirmou os dois alvos saudáveis. [Evidência JSON](../resultados/falha-aws-791926e4-0b50-596b-a6a0-175c2ab30ca9.json) |

A lauda de seis páginas foi lida integralmente. O PDF chamado **Material de Apoio - Projeto - Sistema Distribuido na Nuvem.pdf** não foi localizado na pasta nem nas buscas realizadas. Revisar a entrega contra esse material quando a equipe o disponibilizar.

## R1 a R8

| Requisito | Estado |
|---|---|
| R1 · Serviços separados | APIs e Workers em contêineres independentes, verificados nas duas EC2. |
| R2 · Paralelismo | A execução de 2.000 links com dois Workers simultâneos e 10 threads por Worker levou 35,705 s, a 56,015 links/s. O comparativo com um Worker está pendente. |
| R3 · Comunicação | Cliente HTTP testado com respostas controladas. A execução na AWS confirmou a distribuição pelo SQS e a repetição com a mesma chave retornou o mesmo ID. |
| R4 · Dados gerenciados | Progresso, histórico e resultados consultados com sucesso. O código usa SQS Standard e leituras fortes nas tabelas DynamoDB sob demanda. |
| R5 · Falha e balanceamento | Parada real de EC2 durante o pedido na AWS, reentrega confirmada ao Worker restante e conclusão de 2.000 links distintos em 123,241 s após o aceite da parada. |
| R6 · Automação | Deploy encerrado no Learner Lab com duas EC2 e dois alvos saudáveis. O teste funcional confirmou os dois Workers. |
| R7 · Custo | Cenário e valores de referência documentados. Pendente salvar o link da Calculadora AWS. |
| R8 · Segurança | SSH fechado, ALB restrito a CIDRs, origens fixas e papel de instância configurados. DynamoDB usa IAM e HTTPS para controlar acesso às tabelas, pois o endpoint regional gerenciado não recebe o Security Group das EC2. Confirmar com o professor a aplicação desse controle ao requisito da lauda. |

## Evidências para acrescentar

1. JSON do benchmark AWS comparando um e dois Workers, com speedup e eficiência.
2. Estimativa AWS salva, link do repositório da equipe e PDF de até oito páginas.

## Exportar o documento revisado

Edite `arquitetura_base.md` e mantenha `diagrama.svg` na mesma pasta. A partir da raiz, use Pandoc para gerar um HTML autocontido com o diagrama.

```bash
pandoc docs/arquitetura_base.md --from=gfm+yaml_metadata_block --standalone \
  --embed-resources --resource-path=docs -o docs/arquitetura_revisada.html
```

Abra o HTML local no navegador e selecione **Imprimir → Salvar como PDF**, papel A4, escala 90% e cabeçalhos e rodapés desativados. Confira o limite de oito páginas na visualização ou com `pdfinfo docs/arquitetura.pdf` após salvar. A equipe deve revisar e assinar o texto final.

O formato de gravações separadas depende da autorização do professor. A lauda pede demonstração ao vivo e duas perguntas de arguição por integrante, uma sobre outra parte do trabalho.
