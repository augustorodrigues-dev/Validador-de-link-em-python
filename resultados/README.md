# Resultados

Este diretório recebe arquivos JSON produzidos por execuções reais.

- `funcional-aws.json` · verificação de carga, idempotência, concorrência e histórico na AWS.
- `benchmark-aws.json` · medição com uma e duas EC2 no Learner Lab.
- `falha-aws-<id>.json` · evidência da parada e reentrega na AWS.

O teste funcional concluiu 2.000 links em 35,705 s, com dois Workers e 10 threads por Worker. No teste de falha, a EC2 restante concluiu os 2.000 links 123,241 s após o aceite da parada, com reentrega da página 05. O benchmark comparativo está pendente. Os comandos estão no [README](../README.md).
