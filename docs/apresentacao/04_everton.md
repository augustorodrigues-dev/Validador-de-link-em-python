# Everton — O que acontece quando uma máquina para

**Duração · 3 minutos e 30 segundos.** Narre a gravação do teste feita pelo Augusto. Reserve cerca de 2 minutos e 30 segundos para a falha e 1 minuto para os custos.

## Contexto

Cada página do portal é uma tarefa na fila SQS. Quando um Worker pega uma tarefa, ela fica invisível para o outro por um tempo. Se a máquina parar antes de concluí-la, a fila volta a disponibilizar a tarefa. O outro Worker pode então terminar a página.

## 0:00–2:30 · A falha real

1. **O pedido começou e uma EC2 parou.** “Esta é uma execução que a equipe fez na AWS. Aqui o pedido já está em andamento e a AWS aceita a parada de uma das máquinas.”
2. **O outro Worker continuou.** Quando aparecer a API restante e o progresso, diga: “A outra instância segue atendendo. Quando acaba o tempo de invisibilidade da tarefa, ela recebe a página que ficou pendente.”
3. **O pedido terminou.** No JSON final, aponte a página reentregue, os dois recebimentos e os 2.000 links distintos. Explique que uma mensagem repetida produz um único resultado para aquela página.

**Use os números do vídeo.** Se no vídeo aparecer a página **04**, a [evidência dessa execução](../../resultados/falha-aws-cb8a1343-5591-56ef-827c-42843eab8c77.json) registra **123,428 segundos** entre o aceite da parada e a conclusão. A [execução da página 05](../../resultados/falha-aws-791926e4-0b50-596b-a6a0-175c2ab30ca9.json) levou **123,241 segundos**. Mantenha a duração e a página que aparecem na gravação enviada pelo Augusto.

## 2:30–3:30 · Custos e encerramento

Na tela da estimativa, aponte o total mensal e a linha de maior custo. “A estimativa considera 730 horas por mês. Neste cenário, o maior item é [item que aparece na tela]. Para economizar no laboratório, a equipe pode remover os recursos entre sessões.”

[Custos e parâmetros da calculadora](../custos.md).

**Encerramento.** “O teste confirmou que a outra EC2 concluiu o pedido e entregou os 2.000 links distintos mesmo após a parada.”
