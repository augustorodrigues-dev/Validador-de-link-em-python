# Filipe — O que fica salvo

**Duração · 1 minuto e 30 segundos.** Narre as telas do DynamoDB gravadas pelo Augusto. Você vai explicar o que a aplicação guarda quando alguém verifica um portal.

## Contexto

O usuário envia um pedido e recebe um ID. A API guarda esse pedido no DynamoDB. Os Workers verificam as 20 páginas e guardam um resultado por página. Por isso o vídeo mostra **duas tabelas ligadas pelo mesmo ID**.

## Primeira tela · O pedido

**Na imagem.** A tabela `linkcheck-fabio-verificacoes` mostra um pedido com a URL do portal e 20 páginas esperadas.

**Fala sugerida.** “Esta é a tabela dos pedidos. Aqui a API grava o identificador, o endereço do portal e quantas páginas espera receber. É com esse identificador que a interface consulta a verificação.”

## Segunda tela · O resultado de uma página

**Na imagem.** A tabela `linkcheck-fabio-resultados` mostra uma página desse mesmo pedido. Nela aparecem a página, o Worker e as quantidades de links válidos e quebrados.

**Fala sugerida.** “Aqui fica o que cada Worker encontrou. Cada linha representa uma página. O ID do pedido junto com o da página identifica o resultado. O DynamoDB mantém cópias em zonas diferentes da mesma região.”

Se o vídeo mostrar [shared/aws_config.py](../../shared/aws_config.py), aponte `ConsistentRead=True` e diga: “A API usa leitura forte para contar as páginas já gravadas e mostrar o progresso atualizado.”

O [resultado funcional](../../resultados/funcional-aws.json) é a referência da execução mostrada nas telas.

**Transição.** “O Everton vai mostrar o que acontece quando uma das máquinas para no meio do pedido.”
