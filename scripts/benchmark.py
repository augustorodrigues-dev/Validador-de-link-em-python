#!/usr/bin/env python3
"""Mede execuções completas, com validação dos 2.000 alvos do portal."""

import argparse
import json
import os
import subprocess
import sys
from itertools import combinations
from pathlib import Path
from time import monotonic, sleep
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import UUID, uuid4

ROOT = Path(__file__).resolve().parents[1]


def http_json(base, rota, *, dados=None, chave=None):
    req = Request(base.rstrip("/") + rota)
    if dados is not None:
        req = Request(
            req.full_url, data=json.dumps(dados).encode(), method="POST",
            headers={"Content-Type": "application/json", "Idempotency-Key": chave},
        )
    for espera in (0.5, 1.0, None):
        try:
            with urlopen(req, timeout=10) as resposta:
                return json.load(resposta)
        except HTTPError as erro:
            if erro.code not in {500, 502, 503, 504} or espera is None:
                try:
                    detalhe = json.load(erro).get("erro", erro.reason)
                except (ValueError, AttributeError):
                    detalhe = erro.reason
                raise RuntimeError(f"{req.get_method()} {rota}: HTTP {erro.code} · {detalhe}") from erro
        except (URLError, TimeoutError):
            if espera is None:
                raise
        sleep(espera)


def validar_resultado(resultado):
    """Verifica páginas e URLs distintas, contagens e códigos reais retornados."""
    esperado = ("CONCLUIDO", 20, 2000, 1600, 400, 0)
    campos = ("estado", "paginas_concluidas", "analisados", "validos", "quebrados", "indisponiveis")
    if tuple(resultado[campo] for campo in campos) != esperado:
        raise ValueError("Contagens ou estado final divergentes da carga conhecida.")
    ids = {f"{n:02}" for n in range(1, 21)}
    paginas = resultado["paginas"]
    if len(paginas) != 20 or {p["pagina_id"] for p in paginas} != ids:
        raise ValueError("O resultado não tem 20 páginas distintas.")
    origem = resultado["url"].removesuffix("/portal")
    for pagina in paginas:
        inicio = (int(pagina["pagina_id"]) - 1) * 100 + 1
        links = pagina["links"]
        esperado = {
            (f"{origem}/portal/alvos/{n:04}", 404 if n % 5 == 0 else 200)
            for n in range(inicio, inicio + 100)
        }
        if len(links) != 100 or {(link["url"], link["codigo_http"]) for link in links} != esperado:
            raise ValueError(f"URLs ou códigos divergentes na página {pagina['pagina_id']}.")


def chave_persistida(id_verificacao):
    projeto = os.environ.get("LINKCHECK_PROJECT", "linkcheck-fabio")
    consulta = subprocess.run(
        [
            "aws", "--region", "us-east-1", "--no-cli-pager", "--cli-connect-timeout", "3",
            "--cli-read-timeout", "8", "dynamodb", "get-item",
            "--table-name", f"{projeto}-verificacoes",
            "--key", json.dumps({"verificacao_id": {"S": id_verificacao}}),
            "--consistent-read", "--projection-expression", "idempotency_key",
            "--query", "Item.idempotency_key.S", "--output", "text",
        ],
        check=True, stdout=subprocess.PIPE, text=True, timeout=20,
    )
    chave = consulta.stdout.strip()
    if not chave or chave == "None":
        raise ValueError(f"Pedido {id_verificacao} sem chave de idempotência na tabela.")
    return chave


def medir(base, instancia, threads, timeout, *, funcional=False, pedido_id=None):
    saude = http_json(base, "/health")
    portal = saude["portal"]
    latencia = saude["portal_latencia_ms"]
    dados = {"url": portal}
    if pedido_id:
        chave = chave_persistida(pedido_id)
        pedido = {"id": pedido_id}
    else:
        chave = str(uuid4())
        pedido = http_json(base, "/api/verificacoes", dados=dados, chave=chave)
    rota = "/api/verificacoes/" + pedido["id"]
    print(f"{instancia} Worker(s) · {threads} threads · {latencia} ms · {pedido['id']}", flush=True)
    limite = monotonic() + timeout
    estados = set()
    simultaneos = False
    while monotonic() < limite:
        status = http_json(base, rota)
        estados.add(status["estado"])
        ativos = {pagina["worker_id"] for pagina in status["paginas_em_processamento"]}
        simultaneos |= len(ativos) == 2
        if status["estado"] in {"CONCLUIDO", "ERRO"}:
            break
        sleep(1)
    else:
        raise TimeoutError("O prazo do benchmark terminou.")
    resultado = http_json(base, rota + "/resultado")
    validar_resultado(resultado)
    workers = sorted({pagina["worker_id"] for pagina in resultado["paginas"]})
    if len(workers) != instancia:
        raise ValueError(f"Esperados {instancia} Workers, encontrados {workers}.")
    if {pagina["threads_configuradas"] for pagina in resultado["paginas"]} != {threads}:
        raise ValueError("A quantidade de threads medida difere da configuração solicitada.")
    zonas = sorted({pagina["zona"] for pagina in resultado["paginas"]})
    if len(zonas) != instancia:
        raise ValueError(f"Esperadas {instancia} zonas, encontradas {zonas}.")
    tempo = resultado["tempo_total_s"]
    if tempo <= 0:
        raise ValueError("As marcas de tempo não produziram uma duração positiva.")
    medicao = {
        "instancias": instancia, "threads_por_instancia": threads, "latencia_portal_ms": latencia,
        "total_links": 2000, "tempo_total_s": tempo, "links_por_segundo": round(2000 / tempo, 3),
        "verificacao_id": pedido["id"], "workers": workers, "zonas": zonas,
        "criado_em": resultado["criado_em"], "concluiu_em": resultado["concluiu_em"], "portal": portal,
    }
    if funcional:
        repeticao = http_json(base, "/api/verificacoes", dados=dados, chave=chave)
        if repeticao["id"] != pedido["id"] or repeticao["criado"]:
            raise ValueError("A repetição com a mesma chave não preservou o pedido.")
        historico = http_json(base, "/api/verificacoes")["verificacoes"]
        if sum(registro["verificacao_id"] == pedido["id"] for registro in historico) != 1:
            raise ValueError("Esperado um registro da verificação no histórico.")
        # Um pedido retomado pode já estar concluído. Use os intervalos gravados pelas páginas.
        simultaneos |= any(
            a["worker_id"] != b["worker_id"]
            and a["recebido_em"] < b["concluiu_em"]
            and b["recebido_em"] < a["concluiu_em"]
            for a, b in combinations(resultado["paginas"], 2)
        )
        if not simultaneos or (not pedido_id and "PROCESSANDO" not in estados):
            raise ValueError("Não foi possível comprovar dois Workers simultâneos neste pedido.")
        confirmado = http_json(base, rota + "/resultado")
        validar_resultado(confirmado)
        medicao.update({
            "ambiente": "aws", "estados_observados": sorted(estados),
            "workers_simultaneos_observados": simultaneos,
            "id_repetido": repeticao["id"], "ocorrencias_no_historico": 1,
            "threads_observadas": sorted({
                f'{p["worker_id"]}/{p["thread"]}' for p in resultado["paginas"]
            }),
            **{campo: confirmado[campo] for campo in (
                "estado", "paginas_concluidas", "analisados", "validos", "quebrados", "indisponiveis",
            )},
        })
    return medicao


def registrar(saida, medicao):
    registro = {"ambiente": "aws", "medicoes": []}
    if saida.exists():
        registro = json.loads(saida.read_text())
        if registro["ambiente"] != "aws":
            raise ValueError("Informe um arquivo de resultados da AWS.")
    medicoes = {med["instancias"]: med for med in registro["medicoes"]}
    if medicao["instancias"] == 1:
        medicoes.clear()
    medicoes[medicao["instancias"]] = medicao
    registro["medicoes"] = [medicoes[n] for n in sorted(medicoes)]
    if medicoes.keys() == {1, 2}:
        primeira, segunda = medicoes[1], medicoes[2]
        for campo in ("threads_por_instancia", "latencia_portal_ms", "total_links", "portal"):
            if primeira[campo] != segunda[campo]:
                raise ValueError(f"Execute as duas fases com o mesmo valor em {campo}.")
        speedup = primeira["tempo_total_s"] / segunda["tempo_total_s"]
        registro["speedup"] = round(speedup, 3)
        registro["eficiencia_percentual"] = round(speedup / 2 * 100, 2)
    else:
        registro.pop("speedup", None)
        registro.pop("eficiencia_percentual", None)
    gravar_json(saida, registro)


def gravar_json(saida, registro):
    saida.parent.mkdir(parents=True, exist_ok=True)
    temporario = saida.with_suffix(saida.suffix + ".tmp")
    temporario.write_text(json.dumps(registro, indent=2, ensure_ascii=False) + "\n")
    temporario.replace(saida)
    print(json.dumps(registro, indent=2, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True, help="URL do ALB no Learner Lab.")
    modo = parser.add_mutually_exclusive_group(required=True)
    modo.add_argument("--fase", type=int, choices=[1, 2])
    modo.add_argument("--verificar", action="store_true", help="Valida carga, idempotência e histórico com duas EC2.")
    parser.add_argument("--pedido", type=UUID, help="Reaproveita um pedido existente no modo --verificar.")
    parser.add_argument("--threads", type=int, default=10)
    parser.add_argument("--timeout", type=int, default=600)
    parser.add_argument("--saida", type=Path)
    args = parser.parse_args()
    if args.pedido and not args.verificar:
        parser.error("--pedido requer --verificar.")
    try:
        if args.verificar:
            saida = args.saida or ROOT / "resultados" / "funcional-aws.json"
            gravar_json(saida, medir(
                args.base, 2, args.threads, args.timeout, funcional=True,
                pedido_id=str(args.pedido) if args.pedido else None,
            ))
        else:
            saida = args.saida or ROOT / "resultados" / "benchmark-aws.json"
            registrar(saida, medir(args.base, args.fase, args.threads, args.timeout))
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as erro:
        sys.exit(str(erro))


if __name__ == "__main__":
    main()
