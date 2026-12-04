# Augusto — Implantação e arquitetura

**Duração · 3 minutos.** Você abre a apresentação, mostra o ambiente na AWS e explica como o pedido passa pelo sistema.

## Contexto

O LinkCheck verifica os links de um portal de teste com **20 páginas e 100 links por página**. Na AWS, duas instâncias EC2 em zonas diferentes executam a aplicação. Em cada instância, um contêiner roda a API e outro roda o Worker que verifica os links.

## 0:00–1:00 · Mostre o deploy e as duas instâncias

Abra `scripts/deploy.sh` e mostre o trecho que escolhe as sub-redes e cria as EC2. Use o horário real da implantação na saída do deploy. Com o Learner Lab ativo, rode na raiz do projeto:

```bash
./scripts/status.sh
```

Aponte os dois IDs, as zonas `us-east-1a` e `us-east-1b` e os dois alvos saudáveis. Você pode abrir a [interface do LinkCheck](http://linkcheck-fabio-alb-1086188719.us-east-1.elb.amazonaws.com/) rapidamente para apresentar o projeto.

**Fala sugerida.** “O LinkCheck recebe o endereço de um portal e verifica os links dele. O script de implantação criou as duas máquinas em zonas diferentes e configurou o balanceador, a fila e as tabelas.”

## 1:00–3:00 · Siga o caminho de um pedido no diagrama

Abra [diagrama.svg](../diagrama.svg) e aponte, nessa ordem, o navegador, o ALB, a API, o SQS, os Workers e o DynamoDB.

**Fala sugerida.** “O balanceador encaminha o navegador para uma API saudável. A API registra o pedido, envia uma tarefa por página ao SQS e devolve um identificador. A fila é compartilhada, então os dois Workers conseguem dividir as páginas do mesmo pedido. Eles gravam os resultados no DynamoDB e a API consulta esses dados para atualizar a tela. Num sistema em que a própria API fizesse tudo de uma vez, o usuário teria que esperar a verificação terminar para receber a resposta.”

**Transição.** “Agora o Cesar vai mostrar esse fluxo na interface, do primeiro clique até a conclusão.”
