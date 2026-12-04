from time import perf_counter

from shared.portal import ALVO, LINKS_POR_PAGINA, caminhos_html, obter, origem_publica, sessao_http


def classificar(codigo):
    if codigo is not None and 200 <= codigo < 300:
        return "VALIDO"
    if codigo in {404, 410}:
        return "QUEBRADO"
    return "INDISPONIVEL"


def verificar_pagina(pagina, renovar_visibilidade):
    origem = origem_publica()
    inicio_pagina = perf_counter()
    links = []
    totais = {"VALIDO": 0, "QUEBRADO": 0, "INDISPONIVEL": 0}
    erro_pagina = None
    with sessao_http() as sessao:
        resposta = obter(sessao, pagina)
        if resposta is None or resposta.status_code != 200:
            codigo = resposta.status_code if resposta is not None else "sem resposta"
            erro_pagina = f"Falha ao ler a página ({codigo})"
            caminhos = []
        else:
            caminhos = caminhos_html(resposta.text, origem + pagina, ALVO)
            if len(caminhos) != LINKS_POR_PAGINA:
                erro_pagina = f"Encontrados {len(caminhos)} de {LINKS_POR_PAGINA} links autorizados"
        for caminho in caminhos:
            renovar_visibilidade()
            inicio_link = perf_counter()
            resposta = obter(sessao, caminho)
            codigo = resposta.status_code if resposta is not None else None
            classificacao = classificar(codigo)
            totais[classificacao] += 1
            links.append({
                "url": origem + caminho, "codigo_http": codigo, "classificacao": classificacao,
                "tempo_ms": round((perf_counter() - inicio_link) * 1000),
            })
    return {
        "links": links, "analisados": len(links), "validos": totais["VALIDO"],
        "quebrados": totais["QUEBRADO"], "indisponiveis": totais["INDISPONIVEL"],
        "erro_pagina": erro_pagina, "tempo_ms": round((perf_counter() - inicio_pagina) * 1000),
    }
