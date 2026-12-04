"""Clientes Boto3 e operações usadas nas duas tabelas."""

import os
from datetime import datetime, timezone

import boto3
from boto3.dynamodb.types import TypeDeserializer, TypeSerializer
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

ERROS_AWS = (BotoCoreError, ClientError)
REGIAO = os.environ.get("AWS_DEFAULT_REGION", "us-east-1")
ESPERA_SQS = int(os.environ.get("SQS_WAIT_SECONDS", "10"))
VISIBILIDADE_SQS = int(os.environ.get("SQS_VISIBILITY_SECONDS", "90"))


def agora():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def cliente(servico, *, long_poll=False, sessao=None):
    return (sessao or boto3).client(
        servico,
        region_name=REGIAO,
        config=Config(
            connect_timeout=2,
            read_timeout=ESPERA_SQS + 10 if long_poll else 5,
            retries={"mode": "standard", "total_max_attempts": 3},
            max_pool_connections=32,
        ),
    )


def valores(dados):
    serializador = TypeSerializer()
    return {nome: serializador.serialize(valor) for nome, valor in dados.items()}


def item_python(item):
    deserializador = TypeDeserializer()
    return {nome: deserializador.deserialize(valor) for nome, valor in item.items()}


def lista_itens(paginador, **parametros):
    for pagina in paginador.paginate(ConsistentRead=True, **parametros):
        yield from (item_python(item) for item in pagina["Items"])


class Tabela:
    # Clientes de baixo nível podem ser compartilhados pelas threads.
    def __init__(self, dynamodb, nome):
        self.dynamodb = dynamodb
        self.nome = nome

    def ler(self, **chave):
        resposta = self.dynamodb.get_item(
            TableName=self.nome, Key=valores(chave), ConsistentRead=True
        )
        return item_python(resposta["Item"]) if "Item" in resposta else None

    def gravar(self, item, condicao):
        try:
            self.dynamodb.put_item(
                TableName=self.nome, Item=valores(item), ConditionExpression=condicao
            )
        except self.dynamodb.exceptions.ConditionalCheckFailedException:
            return False
        return True

    def atualizar(self, chave, expressao, dados, **condicao):
        try:
            resposta = self.dynamodb.update_item(
                TableName=self.nome, Key=valores(chave), UpdateExpression=expressao,
                ExpressionAttributeValues=valores(dados), ReturnValues="ALL_NEW", **condicao,
            )
        except self.dynamodb.exceptions.ConditionalCheckFailedException:
            return None
        return item_python(resposta["Attributes"])

    def consultar(self, id_verificacao, *, resumo=False):
        projecao = {}
        if resumo:
            projecao = {"ProjectionExpression": (
                "pagina_id, pagina, worker_id, zona, thread, recebido_em, recebimentos, "
                "threads_configuradas, concluiu_em, erro_pagina, analisados, "
                "validos, quebrados, indisponiveis, tempo_ms"
            )}
        return lista_itens(
            self.dynamodb.get_paginator("query"), TableName=self.nome,
            KeyConditionExpression="verificacao_id = :id",
            ExpressionAttributeValues=valores({":id": id_verificacao}), **projecao,
        )

    def historico(self):
        return lista_itens(
            self.dynamodb.get_paginator("scan"), TableName=self.nome,
            ProjectionExpression="verificacao_id, #url, criado_em",
            ExpressionAttributeNames={"#url": "url"},
        )


def tabelas(dynamodb):
    return (
        Tabela(dynamodb, os.environ.get("DDB_VERIFICACOES", "linkcheck-verificacoes")),
        Tabela(dynamodb, os.environ.get("DDB_RESULTADOS", "linkcheck-resultados")),
    )
