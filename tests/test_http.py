import unittest
from types import SimpleNamespace
from unittest.mock import Mock, call, patch

import requests

from shared.portal import (
    ALVO, PAGINA, PAGINAS, caminhos_html, codigo_do_alvo, numeros_da_pagina, obter, url_portal,
    validar_portal,
)
from worker.checker import classificar, verificar_pagina


class ClienteHTTPTest(unittest.TestCase):
    def test_timeout_tres_tentativas_e_backoff(self):
        sessao = Mock()
        sessao.get.side_effect = requests.Timeout
        with patch("shared.portal.time.sleep") as espera:
            self.assertIsNone(obter(sessao, "/portal"))
        self.assertEqual(sessao.get.call_count, 3)
        self.assertTrue(all(c.kwargs == {"timeout": 3, "allow_redirects": False} for c in sessao.get.call_args_list))
        self.assertEqual(espera.call_args_list, [call(0.5), call(1.0)])

    def test_retry_conexao_e_503(self):
        sessao = Mock()
        falha = Mock(status_code=503)
        sucesso = Mock(status_code=200)
        sessao.get.side_effect = [requests.ConnectionError, falha, sucesso]
        with patch("shared.portal.time.sleep") as espera:
            self.assertIs(obter(sessao, "/portal"), sucesso)
        falha.close.assert_called_once()
        self.assertEqual(espera.call_args_list, [call(0.5), call(1.0)])

    def test_404_e_302_sem_retry_ou_redirecionamento(self):
        for codigo in (404, 302):
            with self.subTest(codigo=codigo), patch("shared.portal.time.sleep") as espera:
                sessao = Mock()
                sessao.get.return_value.status_code = codigo
                self.assertEqual(obter(sessao, "/portal/alvos/0001").status_code, codigo)
                sessao.get.assert_called_once()
                self.assertFalse(sessao.get.call_args.kwargs["allow_redirects"])
                espera.assert_not_called()

    def test_restricao_do_portal_e_dos_caminhos(self):
        self.assertEqual(validar_portal(url_portal() + "/"), url_portal())
        sessao = Mock()
        for url in ("http://169.254.169.254", url_portal() + "?x=1", url_portal() + "/../health"):
            with self.subTest(url=url), self.assertRaises(ValueError):
                validar_portal(url)
        for caminho in ("/health", "/portal/../health", "/portal/alvos/0000", "//api/health"):
            with self.subTest(caminho=caminho), self.assertRaises(ValueError):
                obter(sessao, caminho)
        sessao.get.assert_not_called()

    def test_descoberta_de_rotas_autorizadas_e_distintas(self):
        html = """
        <a href="/portal/paginas/01">Página</a>
        <a href="/portal/paginas/01">Repetida</a>
        <a href="/portal/paginas/99">Inexistente</a>
        <a href="http://169.254.169.254/portal/paginas/02">Outra origem</a>
        <a href="/portal/alvos/0001">Alvo</a>
        <a href="/health">Fora do portal</a>
        """
        self.assertEqual(caminhos_html(html, url_portal(), PAGINA), ["/portal/paginas/01"])
        self.assertEqual(caminhos_html(html, url_portal(), ALVO), ["/portal/alvos/0001"])

    def test_classificacao(self):
        for codigo, esperado in (
            (200, "VALIDO"), (204, "VALIDO"), (404, "QUEBRADO"), (410, "QUEBRADO"),
            (302, "INDISPONIVEL"), (403, "INDISPONIVEL"), (503, "INDISPONIVEL"),
            (None, "INDISPONIVEL"),
        ):
            with self.subTest(codigo=codigo):
                self.assertEqual(classificar(codigo), esperado)

    def test_verificacao_de_pagina(self):
        html = "".join(f'<a href="/portal/alvos/{n:04}">Alvo</a>' for n in range(1, 101))
        respostas = [SimpleNamespace(status_code=200, text=html)]
        respostas.extend(
            SimpleNamespace(status_code=404 if n % 5 == 0 else 200) for n in range(1, 100)
        )
        respostas.append(None)
        renovar = Mock()
        with patch("worker.checker.obter", side_effect=respostas) as requisicao:
            dados = verificar_pagina("/portal/paginas/01", renovar)
        self.assertEqual(requisicao.call_count, 101)
        self.assertEqual(renovar.call_count, 100)
        self.assertEqual((dados["analisados"], dados["validos"], dados["quebrados"], dados["indisponiveis"]), (100, 80, 19, 1))
        self.assertIsNone(dados["erro_pagina"])

    def test_carga_deterministica_de_2000_links(self):
        alvos = [
            numero for pagina in range(1, PAGINAS + 1) for numero in numeros_da_pagina(pagina)
        ]
        self.assertEqual(alvos, list(range(1, 2001)))
        self.assertTrue(all(ALVO.fullmatch(f"/portal/alvos/{n:04}") for n in alvos))
        codigos = [codigo_do_alvo(numero) for numero in alvos]
        self.assertEqual((codigos.count(200), codigos.count(404)), (1600, 400))


if __name__ == "__main__":
    unittest.main()
