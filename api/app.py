import json
import logging
import os
import re
from datetime import datetime
from decimal import Decimal
from time import sleep
from uuid import NAMESPACE_URL, uuid4, uuid5

from flask import Flask, jsonify, render_template, request
from flask.json.provider import DefaultJSONProvider
from markupsafe import escape

from shared.aws_config import ERROS_AWS, agora, cliente, tabelas
from shared.portal import (
    LINKS_POR_PAGINA, PAGINA, PAGINAS, caminhos_html, codigo_do_alvo, numeros_da_pagina, obter,
    sessao_http, url_portal, validar_portal,
)

LOG = logging.getLogger(__name__)
CHAVE_VALIDA = re.compile(r"[a-zA-Z0-9._:-]{1,128}")


class DistribuicaoIncompleta(Exception):
    pass


class JsonDynamo(DefaultJSONProvider):
    @staticmethod
    def default(valor):
        if isinstance(valor, Decimal):
            return int(valor)  # Os números persistidos são contagens e milissegundos.
        return DefaultJSONProvider.default(valor)


def manifestar(verificacoes, pedido):
    if "manifesto" in pedido:
        return pedido
    with sessao_http() as sessao:
        resposta = obter(sessao, "/portal")
    if resposta is None or resposta.status_code != 200:
        raise DistribuicaoIncompleta("Portal temporariamente indisponível.")
    paginas = sorted(caminhos_html(resposta.text, pedido["url"], PAGINA))
    if len(paginas) != PAGINAS:
        raise DistribuicaoIncompleta(f"O portal deve disponibilizar {PAGINAS} páginas.")
    chave = {"verificacao_id": pedido["verificacao_id"]}
    atualizado = verificacoes.atualizar(
        chave, "SET manifesto = :m", {":m": paginas},
        ConditionExpression="attribute_not_exists(manifesto)",
    )
    return atualizado or verificacoes.ler(**chave)


def publicar(verificacoes, sqs, fila, pedido):
    id_verificacao = pedido["verificacao_id"]
    pag_pendentes = [
        pagina for pagina in pedido["manifesto"]
        if pagina.rsplit("/", 1)[1] not in pedido.get("enviadas", set())
    ]
    incompleto = False
    for inicio in range(0, len(pag_pendentes), 10):
        lote = []
        for pagina in pag_pendentes[inicio:inicio + 10]:
            id_pagina = pagina.rsplit("/", 1)[1]
            tarefa_id = f"{id_verificacao}:{id_pagina}"
            lote.append({
                "Id": id_pagina,
                "MessageBody": json.dumps({
                    "tarefa_id": tarefa_id, "verificacao_id": id_verificacao,
                    "pagina_id": id_pagina, "pagina": pagina,
                }),
            })
        resposta = sqs.send_message_batch(QueueUrl=fila, Entries=lote)
        confirmadas = {entrada["Id"] for entrada in resposta.get("Successful", [])}
        if confirmadas:
            # União atômica: duas APIs podem repetir o envio sem sobrescrever confirmações.
            verificacoes.atualizar(
                {"verificacao_id": id_verificacao}, "ADD enviadas :paginas",
                {":paginas": confirmadas}, ConditionExpression="attribute_exists(verificacao_id)",
            )
        incompleto |= len(confirmadas) != len(lote)
    if incompleto:
        raise DistribuicaoIncompleta("Envio parcial. Repita a solicitação com a mesma chave.")


def resumir(pedido, itens):
    finalizadas = [item for item in itens if "concluiu_em" in item]
    ativas = [item for item in itens if "concluiu_em" not in item]
    esperadas = int(pedido["paginas_esperadas"])
    erros = [p["pagina_id"] for p in finalizadas if p.get("erro_pagina")]
    terminou = len(finalizadas) == esperadas
    fim = max((p["concluiu_em"] for p in finalizadas), default=None) if terminou else None
    duracao = None
    if fim:
        duracao = max(0, (datetime.fromisoformat(fim) - datetime.fromisoformat(
            pedido["criado_em"]
        )).total_seconds())
    estado = "PENDENTE"
    if terminou:
        estado = "ERRO" if erros else "CONCLUIDO"
    elif itens:
        estado = "PROCESSANDO"
    return {
        "id": pedido["verificacao_id"], "url": pedido["url"], "estado": estado,
        "criado_em": pedido["criado_em"], "concluiu_em": fim, "tempo_total_s": duracao,
        "paginas_esperadas": esperadas, "paginas_enviadas": len(pedido.get("enviadas", [])),
        "paginas_concluidas": len(finalizadas), "paginas_em_processamento": ativas,
        "paginas_com_erro": erros, "percentual": 100 * len(finalizadas) // esperadas,
        "total_links": esperadas * LINKS_POR_PAGINA,
        "workers": sorted({p["worker_id"] for p in itens}),
        **{
            campo: sum(int(p[campo]) for p in finalizadas)
            for campo in ("analisados", "validos", "quebrados", "indisponiveis")
        },
    }


def create_app(dynamodb=None, sqs=None, fila=None):
    app = Flask(__name__)
    app.json = JsonDynamo(app)
    app.config["MAX_CONTENT_LENGTH"] = 4096
    latencia_ms = int(os.environ.get("PORTAL_LATENCY_MS", "30"))
    if not 0 <= latencia_ms <= 2500:
        raise ValueError("PORTAL_LATENCY_MS deve estar entre 0 e 2500.")
    verificacoes, resultados = tabelas(dynamodb or cliente("dynamodb"))
    sqs = sqs or cliente("sqs")
    fila = fila or os.environ["SQS_QUEUE_URL"]

    @app.after_request
    def chaves_de_cache(resposta):
        if request.path.startswith("/api/") or request.path == "/health":
            resposta.headers["Cache-Control"] = "no-store"
        return resposta

    def falha_aws(erro):
        dados = getattr(erro, "response", {})
        LOG.warning(
            "Falha AWS em %s %s operação=%s código=%s",
            request.method, request.endpoint, getattr(erro, "operation_name", ""),
            dados.get("Error", {}).get("Code", type(erro).__name__),
        )
        return jsonify(erro="Serviço de dados temporariamente indisponível."), 503

    for erro in ERROS_AWS:
        app.register_error_handler(erro, falha_aws)

    @app.get("/")
    def index():
        return render_template("index.html", url_portal=url_portal())

    @app.get("/health")
    def health():
        return {
            "status": "ok", "instancia": os.environ.get("WORKER_ID", "api-local"),
            "zona": os.environ.get("WORKER_AZ", "local"), "portal": url_portal(),
            "portal_latencia_ms": latencia_ms,
        }

    @app.get("/portal", strict_slashes=False)
    def portal():
        links = "".join(
            f'<li><a href="/portal/paginas/{n:02}">Página {n:02}</a></li>'
            for n in range(1, PAGINAS + 1)
        )
        return pagina_portal("Portal de teste", links)

    @app.get("/portal/paginas/<pagina>")
    def portal_pagina(pagina):
        if not PAGINA.fullmatch(f"/portal/paginas/{pagina}"):
            return "Página inexistente", 404
        links = "".join(
            f'<li><a href="/portal/alvos/{n:04}">Link {n:04}</a></li>'
            for n in numeros_da_pagina(pagina)
        )
        return pagina_portal(f"Página {pagina}", links)

    @app.get("/portal/alvos/<int:numero>")
    def portal_alvo(numero):
        if not 1 <= numero <= PAGINAS * LINKS_POR_PAGINA:
            return "Link inexistente", 404
        sleep(latencia_ms / 1000)
        codigo = codigo_do_alvo(numero)
        return ("Link quebrado" if codigo == 404 else "Link válido"), codigo

    @app.post("/api/verificacoes")
    def criar():
        conteudo = request.get_json(silent=True)
        if not isinstance(conteudo, dict) or set(conteudo) != {"url"}:
            return jsonify(erro="Envie um objeto JSON com o campo url."), 400
        try:
            url = validar_portal(conteudo["url"])
        except ValueError as erro:
            return jsonify(erro=str(erro)), 400
        chave = request.headers.get("Idempotency-Key", str(uuid4()))
        if not CHAVE_VALIDA.fullmatch(chave):
            return jsonify(erro="Idempotency-Key inválida. Use até 128 caracteres."), 400
        id_verificacao = str(uuid5(NAMESPACE_URL, f"linkcheck:{chave}"))
        pedido = {
            "verificacao_id": id_verificacao, "idempotency_key": chave, "url": url,
            "criado_em": agora(), "paginas_esperadas": PAGINAS,
        }
        criado = verificacoes.gravar(pedido, "attribute_not_exists(verificacao_id)")
        if not criado:
            pedido = verificacoes.ler(verificacao_id=id_verificacao)
            if pedido["url"] != url or pedido["idempotency_key"] != chave:
                return jsonify(erro="A chave já foi utilizada com outro conteúdo."), 409
        cabecalhos = {
            "Idempotency-Key": chave,
            "Location": f"/api/verificacoes/{id_verificacao}",
        }
        try:
            pedido = manifestar(verificacoes, pedido)
            publicar(verificacoes, sqs, fila, pedido)
        except (DistribuicaoIncompleta, *ERROS_AWS) as erro:
            LOG.warning("Distribuição incompleta id=%s (%s)", id_verificacao, type(erro).__name__)
            return jsonify(
                id=id_verificacao, criado=criado,
                erro="Distribuição incompleta. Repita a solicitação com a mesma chave.",
            ), 503, {**cabecalhos, "Retry-After": "1"}
        return jsonify(id=id_verificacao, criado=criado), 202 if criado else 200, cabecalhos

    @app.get("/api/verificacoes")
    def historico():
        pedidos = sorted(verificacoes.historico(), key=lambda p: p["criado_em"], reverse=True)
        return jsonify(verificacoes=pedidos[:30])

    @app.get("/api/verificacoes/<uuid:id_verificacao>")
    @app.get("/api/verificacoes/<uuid:id_verificacao>/resultado", defaults={"com_links": True})
    def consultar(id_verificacao, com_links=False):
        id_verificacao = str(id_verificacao)
        pedido = verificacoes.ler(verificacao_id=id_verificacao)
        if pedido is None:
            return jsonify(erro="Verificação inexistente."), 404
        itens = list(resultados.consultar(id_verificacao, resumo=not com_links))
        resumo = resumir(pedido, itens)
        if com_links:
            resumo["paginas"] = [p for p in itens if "concluiu_em" in p]
        return jsonify(resumo)

    return app


def pagina_portal(titulo, links):
    return (
        '<!doctype html><html lang="pt-BR"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        f"<title>{escape(titulo)} · LinkCheck</title>"
        '<link rel="stylesheet" href="/static/style.css">'
        f'<main class="portal"><a href="/">LinkCheck</a><h1>{escape(titulo)}</h1>'
        f"<ul>{links}</ul></main></html>"
    )
