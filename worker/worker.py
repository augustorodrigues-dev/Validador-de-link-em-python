import json
import logging
import os
import signal
import socket
import threading
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from time import gmtime, monotonic
from uuid import UUID

import boto3

from shared.aws_config import ERROS_AWS, ESPERA_SQS, VISIBILIDADE_SQS, agora, cliente, tabelas
from shared.portal import PAGINA
from worker.checker import verificar_pagina

LOG = logging.getLogger(__name__)


class Worker:
    def __init__(self, fila, sqs, sqs_poll, resultados, threads, identidade, zona):
        self.fila = fila
        self.sqs = sqs
        self.sqs_poll = sqs_poll
        self.resultados = resultados
        self.threads = threads
        self.identidade = identidade
        self.zona = zona

    def receber(self, capacidade):
        return self.sqs_poll.receive_message(
            QueueUrl=self.fila, WaitTimeSeconds=ESPERA_SQS, VisibilityTimeout=VISIBILIDADE_SQS,
            MaxNumberOfMessages=min(capacidade, 10),
            MessageSystemAttributeNames=["ApproximateReceiveCount"],
        ).get("Messages", [])

    def excluir(self, recibo):
        self.sqs.delete_message(QueueUrl=self.fila, ReceiptHandle=recibo)

    def processar(self, mensagem):
        tarefa = json.loads(mensagem["Body"])
        id_verificacao = str(UUID(tarefa["verificacao_id"]))
        pagina = tarefa["pagina"]
        rota = PAGINA.fullmatch(pagina)
        if rota is None or tarefa["pagina_id"] != rota[1]:
            raise ValueError("Página da tarefa inválida")
        id_pagina = rota[1]
        tarefa_id = f"{id_verificacao}:{id_pagina}"
        if tarefa["tarefa_id"] != tarefa_id:
            raise ValueError("Identificador da tarefa inválido")
        chave = {"verificacao_id": id_verificacao, "pagina_id": id_pagina}
        recibo = mensagem["ReceiptHandle"]
        existente = self.resultados.ler(**chave)
        if existente and "concluiu_em" in existente:
            LOG.info("resultado existente tarefa=%s worker=%s", tarefa_id, self.identidade)
            self.excluir(recibo)
            return

        meta = {
            "pagina": pagina, "worker_id": self.identidade, "zona": self.zona,
            "thread": threading.current_thread().name, "recebido_em": agora(),
            "threads_configuradas": self.threads,
            "recebimentos": int(mensagem.get("Attributes", {}).get("ApproximateReceiveCount", 1)),
        }
        dados = {f":v{indice}": valor for indice, valor in enumerate(meta.values())}
        # A marca de atividade é substituída pelo resultado final em uma única escrita.
        campos = ", ".join(f"#{nome} = :v{indice}" for indice, nome in enumerate(meta))
        ativo = self.resultados.atualizar(
            chave, f"SET {campos}", dados,
            ExpressionAttributeNames={f"#{nome}": nome for nome in meta},
            ConditionExpression="attribute_not_exists(concluiu_em)",
        )
        if ativo is None:
            self.excluir(recibo)
            return
        LOG.info(
            "início worker=%s zona=%s tarefa=%s página=%s thread=%s recebimento=%s",
            self.identidade, self.zona, tarefa_id, pagina, meta["thread"], meta["recebimentos"],
        )

        intervalo = min(30, VISIBILIDADE_SQS / 3)
        proxima_renovacao = monotonic() + intervalo

        def renovar_visibilidade():
            nonlocal proxima_renovacao
            if monotonic() >= proxima_renovacao:
                self.sqs.change_message_visibility(
                    QueueUrl=self.fila, ReceiptHandle=recibo, VisibilityTimeout=VISIBILIDADE_SQS,
                )
                proxima_renovacao = monotonic() + intervalo

        resultado = verificar_pagina(pagina, renovar_visibilidade)
        renovar_visibilidade()
        # SQS entrega pelo menos uma vez. Um HTTP pode ser repetido; a escrita final só vence uma vez.
        persistiu = self.resultados.gravar(
            {**chave, **meta, **resultado, "concluiu_em": agora()},
            "attribute_not_exists(concluiu_em)",
        )
        LOG.info(
            "fim worker=%s zona=%s tarefa=%s página=%s thread=%s válidos=%s quebrados=%s "
            "indisponíveis=%s duração_ms=%s persistido=%s erro_página=%s",
            self.identidade, self.zona, tarefa_id, pagina, meta["thread"], resultado["validos"],
            resultado["quebrados"], resultado["indisponiveis"], resultado["tempo_ms"],
            persistiu, resultado["erro_pagina"],
        )
        self.excluir(recibo)

    def executar(self, parada):
        LOG.info("worker=%s zona=%s threads=%s", self.identidade, self.zona, self.threads)
        with ThreadPoolExecutor(max_workers=self.threads, thread_name_prefix="pagina") as pool:
            tarefas = set()
            while not parada.is_set():
                if len(tarefas) >= self.threads:
                    wait(tarefas, timeout=1, return_when=FIRST_COMPLETED)
                concluidas = {tarefa for tarefa in tarefas if tarefa.done()}
                for tarefa in concluidas:
                    if tarefa.exception():
                        LOG.error("Tarefa sem confirmação (%s)", type(tarefa.exception()).__name__)
                tarefas.difference_update(concluidas)
                if len(tarefas) >= self.threads:
                    continue
                try:
                    for mensagem in self.receber(self.threads - len(tarefas)):
                        tarefas.add(pool.submit(self.processar, mensagem))
                except ERROS_AWS as erro:
                    LOG.warning("Falha no long polling (%s)", type(erro).__name__)
                    parada.wait(2)


def main():
    logging.Formatter.converter = gmtime
    logging.basicConfig(level=logging.INFO, format="%(asctime)sZ %(levelname)s %(message)s")
    logging.getLogger("botocore.credentials").setLevel(logging.WARNING)
    parada = threading.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: parada.set())
    sessao = boto3.Session()
    _, resultados = tabelas(cliente("dynamodb", sessao=sessao))
    worker = Worker(
        os.environ["SQS_QUEUE_URL"], cliente("sqs", sessao=sessao),
        cliente("sqs", long_poll=True, sessao=sessao), resultados,
        int(os.environ.get("WORKER_THREADS", "10")),
        os.environ.get("WORKER_ID", socket.gethostname()), os.environ.get("WORKER_AZ", "local"),
    )
    worker.executar(parada)


if __name__ == "__main__":
    main()
