const $ = (id) => document.getElementById(id);
const estados = {PENDENTE: 'Pendente', PROCESSANDO: 'Processando', CONCLUIDO: 'Concluído', ERRO: 'Erro'};
const classes = {VALIDO: 'Válido', QUEBRADO: 'Quebrado', INDISPONIVEL: 'Indisponível'};
const numeros = new Intl.NumberFormat('pt-BR');
const porPagina = 50;
let ultima = null;
let selecionada = '';
let geracao = 0;
let paginasLidas = 0;
let linhas = [];
let paginaTabela = 0;
let enviando = false;

try {
  ultima = JSON.parse(sessionStorage.getItem('linkcheck-ultima'));
} catch {
  // A verificação também funciona quando o navegador bloqueia o armazenamento.
}

function salvarEnvio() {
  try {
    sessionStorage.setItem('linkcheck-ultima', JSON.stringify(ultima));
  } catch {
    // A chave segue disponível na página atual.
  }
}

function novaChave() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
}

async function pedir(caminho, opcoes = {}) {
  const timeout = opcoes.method === 'POST' ? 45000 : 12000;
  const resposta = await fetch(caminho, {...opcoes, signal: AbortSignal.timeout(timeout)});
  const dados = await resposta.json().catch(() => ({}));
  if (!resposta.ok) {
    throw Object.assign(new Error(dados.erro || 'O serviço está temporariamente indisponível.'), {
      status: resposta.status, dados,
    });
  }
  return dados;
}

function renderizarTabela() {
  const filtro = $('filtro').value;
  const resultados = filtro ? linhas.filter((link) => link.classificacao === filtro) : linhas;
  const maximo = Math.max(0, Math.ceil(resultados.length / porPagina) - 1);
  paginaTabela = Math.min(paginaTabela, maximo);
  const inicio = paginaTabela * porPagina;
  const visiveis = resultados.slice(inicio, inicio + porPagina);
  const corpo = document.createDocumentFragment();
  for (const link of visiveis) {
    const linha = corpo.appendChild(document.createElement('tr'));
    for (const valor of [link.pagina, link.url, link.codigo_http ?? '—', classes[link.classificacao], link.tempo_ms + ' ms']) {
      linha.insertCell().textContent = valor;
    }
  }
  if (!visiveis.length) {
    const celula = corpo.appendChild(document.createElement('tr')).insertCell();
    celula.colSpan = 5;
    celula.textContent = filtro ? 'Nenhum link nesta classificação.' : 'Aguardando resultados.';
  }
  $('linhas').replaceChildren(corpo);
  $('faixa').textContent = visiveis.length
    ? (inicio + 1) + '–' + (inicio + visiveis.length) + ' de ' + numeros.format(resultados.length)
    : '0 links';
  $('anterior').disabled = paginaTabela === 0;
  $('proxima').disabled = paginaTabela >= maximo;
}

function mostrar(dados) {
  $('estado').textContent = estados[dados.estado];
  $('estado').dataset.estado = dados.estado;
  $('verificacao').textContent = dados.id;
  $('progresso').value = dados.percentual;
  $('percentual').textContent = dados.percentual + '%';
  $('paginas').textContent = dados.paginas_concluidas + ' de ' + dados.paginas_esperadas + ' páginas concluídas';
  $('tempo').textContent = dados.tempo_total_s == null ? '—' : numeros.format(dados.tempo_total_s) + ' s';
  $('workers').textContent = dados.workers.join(', ') || '—';
  for (const campo of ['total_links', 'analisados', 'validos', 'quebrados', 'indisponiveis']) {
    $(campo).textContent = numeros.format(dados[campo]);
  }
}

function botoes() {
  $('iniciar').disabled = enviando;
  $('repetir').disabled = enviando || !ultima || (selecionada && selecionada !== ultima.id);
}

async function acompanhar(id, atual, falhas = 0) {
  if (atual !== geracao) return;
  try {
    const dados = await pedir('/api/verificacoes/' + id);
    if (atual !== geracao) return;
    mostrar(dados);
    if (dados.paginas_concluidas > paginasLidas) {
      const resultado = await pedir('/api/verificacoes/' + id + '/resultado');
      if (atual !== geracao) return;
      paginasLidas = resultado.paginas_concluidas;
      linhas = resultado.paginas.flatMap((pagina) =>
        pagina.links.map((link) => ({...link, pagina: pagina.pagina_id})),
      );
      mostrar(resultado);
      renderizarTabela();
    }
    if (dados.estado === 'ERRO') {
      $('aviso').textContent = 'Páginas com erro: ' + dados.paginas_com_erro.join(', ');
    } else if (dados.estado !== 'CONCLUIDO') {
      setTimeout(() => acompanhar(id, atual), 2000);
    }
  } catch (erro) {
    if (atual !== geracao) return;
    if (falhas < 2) {
      setTimeout(() => acompanhar(id, atual, falhas + 1), 500 * 2 ** falhas);
    } else {
      $('aviso').textContent = erro.message + ' Selecione o pedido no histórico para atualizar.';
    }
  }
}

function selecionar(id) {
  selecionada = id;
  paginasLidas = 0;
  paginaTabela = 0;
  linhas = [];
  mostrar({
    id, estado: 'PENDENTE', percentual: 0, paginas_concluidas: 0, paginas_esperadas: 20,
    workers: [], total_links: 2000, analisados: 0, validos: 0, quebrados: 0, indisponiveis: 0,
  });
  renderizarTabela();
  for (const botao of $('historico').querySelectorAll('button')) {
    botao.setAttribute('aria-current', String(botao.dataset.id === id));
  }
  botoes();
  acompanhar(id, ++geracao);
}

async function carregarHistorico() {
  const lista = $('historico');
  try {
    const {verificacoes} = await pedir('/api/verificacoes');
    if (!verificacoes.length) {
      lista.replaceChildren(Object.assign(document.createElement('li'), {textContent: 'Nenhuma verificação ainda.'}));
      return;
    }
    lista.replaceChildren(...verificacoes.map((pedido) => {
      const item = document.createElement('li');
      const botao = item.appendChild(document.createElement('button'));
      botao.type = 'button';
      botao.textContent = pedido.verificacao_id.slice(0, 8);
      botao.dataset.id = pedido.verificacao_id;
      botao.title = pedido.verificacao_id;
      botao.setAttribute('aria-current', String(selecionada === pedido.verificacao_id));
      botao.appendChild(document.createElement('small')).textContent = new Date(pedido.criado_em).toLocaleString('pt-BR');
      botao.addEventListener('click', () => {
        $('aviso').textContent = '';
        selecionar(pedido.verificacao_id);
      });
      return item;
    }));
  } catch {
    lista.replaceChildren(Object.assign(document.createElement('li'), {textContent: 'Histórico indisponível.'}));
  }
}

async function enviar(repeticao) {
  if (enviando) return;
  if (!repeticao) {
    ultima = {url: $('url').value.trim(), chave: novaChave(), id: ''};
    selecionada = '';
    geracao += 1;
    salvarEnvio();
  }
  enviando = true;
  botoes();
  $('aviso').textContent = 'Enviando…';
  try {
    let dados;
    for (let tentativa = 0; tentativa < 3; tentativa += 1) {
      try {
        dados = await pedir('/api/verificacoes', {
          method: 'POST',
          headers: {'Content-Type': 'application/json', 'Idempotency-Key': ultima.chave},
          body: JSON.stringify({url: ultima.url}),
        });
        break;
      } catch (erro) {
        if (erro.dados?.id) {
          ultima.id = erro.dados.id;
          salvarEnvio();
        }
        if (tentativa === 2 || (erro.status && erro.status < 500)) throw erro;
        await new Promise((resolve) => setTimeout(resolve, 500 * 2 ** tentativa));
      }
    }
    ultima.id = dados.id;
    salvarEnvio();
    if (selecionada !== dados.id) selecionar(dados.id);
    $('aviso').textContent = dados.criado ? 'Verificação recebida.' : 'Mesmo identificador para a mesma solicitação.';
  } catch (erro) {
    if (ultima.id && selecionada !== ultima.id) selecionar(ultima.id);
    $('aviso').textContent = erro.message;
  } finally {
    enviando = false;
    botoes();
    carregarHistorico();
  }
}

$('formulario').addEventListener('submit', (evento) => {
  evento.preventDefault();
  enviar(false);
});
$('repetir').addEventListener('click', () => enviar(true));
$('filtro').addEventListener('change', () => { paginaTabela = 0; renderizarTabela(); });
$('anterior').addEventListener('click', () => { paginaTabela -= 1; renderizarTabela(); });
$('proxima').addEventListener('click', () => { paginaTabela += 1; renderizarTabela(); });
if (ultima?.id) selecionar(ultima.id);
botoes();
carregarHistorico();
