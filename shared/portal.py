"""Endereços do portal fictício e cliente HTTP usado pelos dois serviços."""

import os
import re
import time
from urllib.parse import urljoin, urlsplit

import requests
from bs4 import BeautifulSoup

PAGINAS = 20
LINKS_POR_PAGINA = 100
PAGINA = re.compile(r"/portal/paginas/(0[1-9]|1[0-9]|20)")
ALVO = re.compile(r"/portal/alvos/(?!0000)(?:[01][0-9]{3}|2000)")
TIMEOUT_HTTP = 3
BACKOFF_HTTP = (0.5, 1.0)
TRANSITORIOS = {500, 502, 503, 504}


def origem_publica():
    return os.environ.get("PORTAL_PUBLIC_ORIGIN", "http://localhost:8080").rstrip("/")


def url_portal():
    return origem_publica() + "/portal"


def validar_portal(url):
    if not isinstance(url, str) or url not in {url_portal(), url_portal() + "/"}:
        raise ValueError(f"Informe a URL autorizada do portal: {url_portal()}")
    return url_portal()


def numeros_da_pagina(pagina):
    inicio = (int(pagina) - 1) * LINKS_POR_PAGINA + 1
    return range(inicio, inicio + LINKS_POR_PAGINA)


def codigo_do_alvo(numero):
    return 404 if numero % 5 == 0 or not 1 <= numero <= PAGINAS * LINKS_POR_PAGINA else 200


def caminhos_html(html, url_base, padrao):
    caminhos = {}
    for ancora in BeautifulSoup(html, "html.parser").find_all("a", href=True):
        try:
            url = urlsplit(urljoin(url_base, ancora["href"]))
        except ValueError:
            continue
        if (
            f"{url.scheme}://{url.netloc}" == origem_publica()
            and not url.query
            and not url.fragment
            and padrao.fullmatch(url.path)
        ):
            caminhos[url.path] = None
    return list(caminhos)


def sessao_http():
    sessao = requests.Session()
    sessao.trust_env = False
    return sessao


def obter(sessao, caminho):
    """Conecta à réplica do portal da rede Docker, com destino fixo pela equipe."""
    if caminho != "/portal" and not any(p.fullmatch(caminho) for p in (PAGINA, ALVO)):
        raise ValueError("Caminho fora do portal autorizado")
    origem = os.environ.get("PORTAL_INTERNAL_ORIGIN", "http://127.0.0.1:8080").rstrip("/")
    for espera in (*BACKOFF_HTTP, None):
        try:
            resposta = sessao.get(origem + caminho, timeout=TIMEOUT_HTTP, allow_redirects=False)
        except (requests.Timeout, requests.ConnectionError):
            resposta = None
        except requests.RequestException:
            return None
        if espera is None or (resposta is not None and resposta.status_code not in TRANSITORIOS):
            return resposta
        if resposta is not None:
            resposta.close()
        time.sleep(espera)
