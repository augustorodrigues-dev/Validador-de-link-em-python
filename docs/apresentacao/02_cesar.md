# Cesar — Do clique ao resultado

**Duração · 2 minutos.** Narre por cima da captura preparada pelo Augusto. Assista ao trecho uma vez para ver quando começa o pedido, quando ele é repetido e quando os resultados aparecem.

## Contexto

O LinkCheck testa os links de um portal fictício. São **20 páginas com 100 links em cada**. O navegador manda o pedido à API e recebe um ID para acompanhá-lo. Os dois Workers são processos na AWS que retiram páginas da mesma fila e fazem as requisições HTTP de verdade.

## 0:00–0:40 · O pedido começa

**Na imagem.** Aparecem o endereço do portal, o clique em **Iniciar verificação**, o ID e o progresso.

**Fala sugerida.** “O endereço já está preenchido. Quando a equipe inicia a verificação, o navegador envia um POST à API. A API devolve um identificador e coloca uma tarefa por página no SQS. A tela consulta o andamento pelo ID enquanto os Workers processam as páginas.”

## 0:40–1:20 · As páginas rodam em paralelo

**Na imagem.** O progresso sobe e aparecem os Workers. Se o vídeo mostrar `ThreadPoolExecutor`, esse trecho está em [worker/worker.py](../../worker/worker.py).

**Fala sugerida.** “Cada Worker tem dez threads. Cada thread cuida de uma página, então outras páginas avançam enquanto uma requisição aguarda resposta. Cada tentativa HTTP tem um limite de três segundos. Para uma falha temporária, o sistema pode tentar novamente até duas vezes. Uma resposta 404 já identifica um link quebrado.”

## 1:20–2:00 · O mesmo ID e os resultados

**Na imagem.** O botão **Repetir com a mesma chave** confirma o mesmo ID. O painel mostra o total e o filtro dos links quebrados. Ajuste a ordem da fala à ordem do vídeo.

**Fala sugerida.** “Quando repetimos o pedido com a mesma chave, a API devolve o mesmo identificador. Isso é idempotência. A carga de teste tem 2.000 links, com 1.600 válidos e 400 quebrados. Pelo filtro dá para abrir só os quebrados.”

**Transição.** “O Filipe vai mostrar onde esse pedido e os resultados ficaram gravados.”
