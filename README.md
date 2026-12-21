# ClientesMcp

Servidor **MCP (Model Context Protocol)** em Elixir, via **stdio**, que gerencia
uma carteira de clientes. Projeto de estudo construído com o pacote
[`mcp_elixir_sdk`](https://hex.pm/packages/mcp_elixir_sdk).

## O que o servidor oferece

| Tipo | Nome | O que faz |
|---|---|---|
| Tool | `list_clients` | Lista os clientes (e-mail e CPF mascarados) |
| Tool | `get_client` | Busca por `id`. Inexistente → `isError: true` |
| Tool | `search_clients` | Pesquisa por parte do nome (`query`); não pesquisa por e-mail |
| Tool | `add_client` | Cadastra (`name`, `email`, `cpf` opcional) **só com `consentimento: true`** |
| Tool | `update_client` | Corrige nome e/ou e-mail (LGPD Art. 18, III) |
| Tool | `anonymize_client` | Anonimiza de forma irreversível (Art. 18, IV); exige `confirmar: true` |
| Tool | `delete_client` | Elimina de forma irreversível (Art. 18, VI e IX); exige `confirmar: true` |
| Tool | `export_client_data` | Gera arquivo **local** com todos os dados do titular (Art. 18, II e V) |
| Tool | `status_dataseed` | Diz se o DataSeed (gerador de massa) está no ar |
| Tool | `listar_segmentos` | Segmentos de massa disponíveis (pf, pj, cliente, pedido…) |
| Tool | `gerar_massa` | Gera massa **fictícia** (`segmento`, `quantidade`, `formato` json/csv, `seed`…) e salva em arquivo |
| Tool | `listar_massas` | Lista os arquivos de massa já gerados |
| Tool | `jenkins_status` | O Jenkins está no ar e o login funciona? |
| Tool | `jenkins_listar_jobs` | Jobs com a situação e o último build |
| Tool | `jenkins_build` | Um build: resultado, duração, causa, totais de testes |
| Tool | `jenkins_testes` | Relatório JUnit: totais e **só os testes que falharam** |
| Tool | `jenkins_triagem` | Agrupa as falhas por causa e separa **ambiente** de **produto**, com a issue sugerida |
| Tool | `jenkins_log` | Últimas linhas do log do build, com segredos mascarados |
| Tool | `jira_status` | O Jira Cloud responde e o login funciona? |
| Tool | `jira_buscar` | Busca issues por JQL (paginada) |
| Tool | `jira_issue` | Uma issue com a descrição em texto simples |
| Tool | `jira_comentarios` | Comentários mais recentes de uma issue |
| Tool | `jira_criar_issue` | Cria Bug ou Tarefa: **prévia primeiro**, grava só com `confirmar: true`; não duplica |
| Resource | `clientes://{id}` | Ficha do cliente em JSON, mascarada |
| Resource | `privacidade://aviso` | Aviso de privacidade: finalidade, base legal, direitos |
| Prompt | `resumo_clientes` | Pede à IA um resumo da carteira (dados mascarados) |

## Massa de dados para testes (DataSeed)

As 4 tools de massa usam a API [DataSeed](https://dataseed.nascimento-dev.workers.dev/api), que
gera dados **fictícios** (CPF/CNPJ válidos, mas de ninguém). Exemplo de pedido
para a IA: *"gere 50 clientes em CSV com seed 42 para o teste de cadastro"*.

- O arquivo vai para `<pasta de dados>/massas/`; a resposta traz o caminho, a
  quantidade, uma amostra de 2 registros e a **seed**.
- **Mesma seed = mesmos dados.** Sem seed, o servidor sorteia uma e a devolve,
  então qualquer massa pode ser reproduzida depois.
- A quantidade passa do limite (`CLIENTES_MCP_MAX_REGISTROS`)? O pedido é
  recusado **antes** de chamar a API.
- A trilha de auditoria registra segmento, quantidade e seed, nunca o conteúdo.
- O DataSeed roda no Cloudflare Workers e aceita até **100** registros por
  pedido. Acima disso ele corta em silêncio; por isso o servidor recusa antes
  (`CLIENTES_MCP_MAX_REGISTROS`) e, se mesmo assim vier menos do que o pedido,
  a resposta traz o campo `incompleta`.

Nos testes automatizados (`mix test`) a API é trocada por um falso
(`test/support/data_seed_falso.ex`), então eles rodam sem internet. O teste
ponta a ponta (`scripts/test_mcp_client.exs`) fala com o DataSeed de verdade;
para pular essa parte: `set CLIENTES_MCP_E2E_SEM_INTERNET=1`.

## Jenkins (só leitura)

As 5 tools do Jenkins deixam a IA **ver** jobs, builds, testes que falharam e o
fim do log. Ela não consegue disparar, parar nem apagar nada. Exemplos de pedido:
*"como está a esteira?"*, *"por que o ruby-e2e-tests falhou?"*.

Configuração (no `infra/.env`):

```
CLIENTES_MCP_JENKINS_URL=http://localhost:8080
CLIENTES_MCP_JENKINS_USUARIO=admin
CLIENTES_MCP_JENKINS_TOKEN=<API token>
```

Crie o token no Jenkins: seu usuário > **Security** > **API Token** > *Add new
token*. Use o token, não a senha: ele pode ser revogado sem trocar a senha.

- O build pode ser um número ou `ultimo` (padrão), `ultimo_falho`, `ultimo_sucesso`.
- O nome do job é validado (letras, números, `.`, `_`, `-`) antes de montar a URL.
- `jenkins_testes` devolve no máximo 20 falhas, com o erro cortado em 500 caracteres.
- `jenkins_log` devolve até 500 linhas do fim do log (padrão 100) e mascara
  valores como `token=...`, `password: ...` e `Authorization: ...`.
- Sem as 3 variáveis, as tools respondem "Jenkins não configurado".

O teste ponta a ponta inclui o Jenkins quando as 3 variáveis estão no ambiente
ou no `infra/.env`; sem elas, essa parte é pulada.

## Do teste que falhou ao Jira

O caminho completo, que a IA faz sozinha e você aprova no fim:

1. `jenkins_triagem` lê o relatório JUnit do build e **agrupa as falhas pela
   causa** (`ClientesMcp.Triagem`):
   - **ambiente**: host não encontrado, conexão recusada, timeout, HTTP 502/503/504;
   - **produto**: uma asserção que falhou (agrupada pelo arquivo e linha do teste);
   - a falha "agregadora" do runner (`expected: <0> but was: <N>`) é descartada,
     porque só repete as outras.
2. Para cada causa, sugere a issue: **Tarefa** para ambiente, **Bug** para produto,
   com resumo, testes afetados, erro (com segredos mascarados) e link do build.
3. `jira_criar_issue` **sem** `confirmar` devolve a prévia; nada é gravado.
4. Você aprova; a IA chama de novo com `confirmar: true` e a issue é criada.

Cada causa tem uma **impressão digital** (`mcp-` + 10 caracteres de um SHA-256),
gravada como rótulo na issue. Antes de criar, a tool procura uma issue **aberta**
com esse rótulo: se existir, devolve a existente em vez de duplicar. Exemplo real:
um ServeRest parado derrubou 72 testes, que viraram **1** Tarefa de ambiente; um
teste de segurança que falhou contou 2 no Jenkins (cenário + runner) e virou **1** Bug.

O `POST` de criação nunca é repetido automaticamente (`retry: false`), para não
criar em dobro se a resposta se perder; repetir na mão é seguro graças à
impressão digital. Toda criação fica na trilha de auditoria (projeto, chave e
tipo, sem o texto da issue). O teste ponta a ponta só pede a **prévia**.

## Jira Cloud

As tools de leitura buscam issues e comentários; `jira_criar_issue` cria
(sempre em duas etapas). Nenhuma tool edita, comenta ou muda status. Exemplos de pedido: *"quais bugs abertos do
projeto QA estão sem responsável?"*, *"resume a QA-123 e os últimos comentários"*.

Configuração (no `infra/.env`):

```
CLIENTES_MCP_JIRA_URL=https://seu-site.atlassian.net
CLIENTES_MCP_JIRA_EMAIL=seu-email-da-atlassian
CLIENTES_MCP_JIRA_TOKEN=<API token>
```

Crie o token em https://id.atlassian.com/manage-profile/security/api-tokens
(**Create API token**, o sem escopos).

- A busca usa a rota `/rest/api/3/search/jql` (a antiga `/search` foi removida
  do Jira Cloud). Ela pagina por `nextPageToken`: a resposta traz
  `proxima_pagina`, que a IA devolve no parâmetro `pagina` para continuar.
- O Jira recusa JQL sem filtro; use algo como `project = QA` ou `updated >= -7d`.
- Descrições e comentários vêm em ADF (JSON) e são convertidos em texto
  (`ClientesMcp.Jira.ADF`), cortados (3.000 e 1.000 caracteres) e com segredos
  mascarados (`ClientesMcp.Segredos`).
- Pessoas aparecem só pelo nome de exibição: sem e-mail nem `accountId`.

## LGPD em uma frase

**Tudo o que uma tool devolve vai para o modelo de IA**, então o servidor só
devolve dados mascarados (e-mail como `jo***@***`, sem domínio; CPF como
`***.982.247-**`); os dados completos ficam no seu computador. Detalhes,
mapa de artigos e o que depende da organização: [`docs/LGPD.md`](docs/LGPD.md).

## Requisitos

- Elixir 1.19+ e Erlang/OTP 26+

## Como rodar

```bash
mix deps.get
mix test                              # testes unitários + doctests
mix run scripts/test_mcp_client.exs   # teste ponta a ponta (cliente + servidor)
```

O teste ponta a ponta usa uma pasta de dados temporária (apagada no fim),
imprime uma linha `[OK]` por checagem e termina com
`OK: todas as checagens passaram.`

Para subir só o servidor:

```bash
mix clientes_mcp.server
```

> Prefira a tarefa `mix clientes_mcp.server` a `mix run -e "ClientesMcp.Stdio.run()"`
> quando outro programa for abrir o servidor: a linha de comando fica sem aspas nem
> parênteses, que cada shell e cada cliente MCP tratam de um jeito.

## Integração contínua (CI)

As mesmas checagens rodam em três lugares:

| Onde | Como | Quando |
|---|---|---|
| Sua máquina | `mix ci` | Quando você quiser |
| Antes do push | hook `.githooks/pre-push` (roda `mix ci`) | Em todo `git push`; se falhar, o push é cancelado |
| GitHub Actions | `.github/workflows/ci.yml` (`mix ci` + teste ponta a ponta) | Em todo push para `main` e em pull requests |

O `mix ci` confere o formato do código, compila sem avisos, audita as
dependências (`mix hex.audit`) e roda os testes.

Ativar o hook (uma vez por clone):

```bash
git config core.hooksPath .githooks
```

Para pular o hook numa emergência: `git push --no-verify`.

No Windows, a validação completa (incluindo release, `start_server.bat` e o
MCP Inspector) está em `scripts\validar_windows.bat`.

## Testar no MCP Inspector (ferramenta oficial)

Interface web:

```bash
npx @modelcontextprotocol/inspector cmd.exe /c mix clientes_mcp.server --no-compile --no-deps-check
```

Modo linha de comando (exemplo):

```bash
npx @modelcontextprotocol/inspector --cli cmd.exe /c mix clientes_mcp.server --no-compile --no-deps-check --method tools/list
```

Rode `mix compile` antes: com `--no-compile --no-deps-check` o servidor sobe
rápido e o Mix não escreve nada no stdout.

## Release (executável sem precisar do Elixir instalado)

```bash
# Windows (cmd)
set MIX_ENV=prod
mix release

# Linux/macOS
MIX_ENV=prod mix release
```

O servidor fica em `_build/prod/rel/clientes_mcp/` e sobe com:

```bash
_build\prod\rel\clientes_mcp\bin\clientes_mcp.bat eval "ClientesMcp.Stdio.run()"   # Windows
_build/prod/rel/clientes_mcp/bin/clientes_mcp eval "ClientesMcp.Stdio.run()"       # Linux/macOS
```

A release é gerada para o sistema em que você roda o comando.

## Usar no Claude Desktop (ou outro cliente MCP)

A forma recomendada é apontar para o script de `infra/`, que carrega o
`infra/.env` e usa a release (ou o Mix, se não houver release):

```json
{
  "mcpServers": {
    "clientes-mcp": {
      "command": "E:\\Projetos\\dev\\clientes_mcp\\infra\\start_server.bat",
      "args": []
    }
  }
}
```

Depois de reiniciar o Claude Desktop, experimente: *"liste meus clientes"*,
*"cadastre a Ana Lima, ana@email.com, ela consentiu"* ou *"gere a exportação dos
dados do cliente 1"*.

## Configuração e ambiente

Tudo o que é de ambiente fica em [`infra/`](infra/README.md):

```
copy infra\.env.example infra\.env
```

| Variável | Padrão | O que faz |
|---|---|---|
| `CLIENTES_MCP_LOG_LEVEL` | `info` | Nível de log no stderr (`debug` … `error`) |
| `CLIENTES_MCP_DATA_DIR` | `%LOCALAPPDATA%\clientes_mcp` | Dados, trilha de auditoria e exportações |
| `CLIENTES_MCP_DADOS_EXEMPLO` | `true` | Cria 3 clientes fictícios se a pasta estiver vazia |
| `CLIENTES_MCP_CONTROLADOR` | — | Nome do controlador (LGPD) nas exportações |
| `CLIENTES_MCP_DATASEED_URL` | `https://dataseed.nascimento-dev.workers.dev` | API que gera a massa de dados |
| `CLIENTES_MCP_DATASEED_TIMEOUT_MS` | `20000` | Espera máxima pela resposta do DataSeed |
| `CLIENTES_MCP_MAX_REGISTROS` | `100` | Máximo de registros por `gerar_massa` |
| `CLIENTES_MCP_JENKINS_URL` | — | Endereço do Jenkins (ex.: `http://localhost:8080`) |
| `CLIENTES_MCP_JENKINS_USUARIO` | — | Usuário do Jenkins |
| `CLIENTES_MCP_JENKINS_TOKEN` | — | API token do usuário (nunca a senha) |
| `CLIENTES_MCP_JENKINS_TIMEOUT_MS` | `15000` | Espera máxima por resposta do Jenkins |
| `CLIENTES_MCP_JIRA_URL` | — | Site do Jira Cloud (ex.: `https://seu-site.atlassian.net`) |
| `CLIENTES_MCP_JIRA_EMAIL` | — | E-mail da conta Atlassian |
| `CLIENTES_MCP_JIRA_TOKEN` | — | API token da Atlassian (nunca a senha) |
| `CLIENTES_MCP_JIRA_TIMEOUT_MS` | `15000` | Espera máxima por resposta do Jira |
| `RELEASE_DISTRIBUTION` | — | `none` desliga a distribuição Erlang (não usada via stdio) |

O `infra/.env` nunca vai para o Git; o modelo versionado é o `infra/.env.example`.

## Sanitização das entradas

Tudo o que chega pelas tools e pelo prompt passa por `ClientesMcp.Clientes.sanitizar/1`:

- recusa texto que não é UTF-8 válido;
- remove caracteres de controle e invisíveis (`\n`, `\t`, `\u0000`, `\u200B`…);
- junta espaços repetidos e tira os das pontas;
- limita tamanhos: nome 100, e-mail 254, busca 100, foco do prompt 200;
- limita a carteira a 1.000 clientes (evita encher a memória);
- e-mail é normalizado para minúsculas e validado.

Os mesmos limites aparecem no `inputSchema` das tools (`maxLength`), para o
cliente já saber deles. O CPF é validado pelos dígitos verificadores.

## Estrutura

```
lib/
├── clientes_mcp.ex            # documentação do projeto
└── clientes_mcp/
    ├── application.ex         # Application OTP (ClientesMcp.Supervisor)
    ├── stdio.ex               # ponto de entrada stdio + child spec supervisionado
    ├── server.ex              # handler MCP: tools, resources, prompts
    ├── clientes.ex            # regras de negócio + sanitização (funções puras)
    ├── privacidade.ex         # LGPD: máscaras, CPF, visão pública
    ├── armazenamento.ex       # persistência local em JSON (gravação atômica)
    ├── auditoria.ex           # trilha de auditoria sem dados pessoais
    ├── exportacao.ex          # acesso/portabilidade: arquivo local do titular
    ├── massa.ex               # tools de massa de dados (validação + arquivo)
    ├── data_seed.ex           # contrato (behaviour) do cliente do DataSeed
    ├── data_seed/http.ex      # cliente HTTP real do DataSeed (Req)
    ├── jenkins.ex             # tools do Jenkins (só leitura) + validação
    ├── jenkins/cliente.ex     # contrato (behaviour) do cliente do Jenkins
    ├── jenkins/http.ex        # cliente HTTP real do Jenkins (usuário + token)
    ├── jira.ex                # tools do Jira Cloud (só leitura) + validação
    ├── jira/cliente.ex        # contrato (behaviour) do cliente do Jira
    ├── jira/http.ex           # cliente HTTP real do Jira (e-mail + API token)
    ├── jira/adf.ex            # converte ADF (texto rico do Jira) <-> texto simples
    ├── triagem.ex             # agrupa falhas por causa: ambiente x produto
    └── segredos.ex            # mascara token/senha em textos que vão para a IA
config/
├── config.exs                 # compilação: logs no stderr, padrões
└── runtime.exs                # subida: lê variáveis de ambiente
docs/LGPD.md                   # mapa LGPD x código e o que é organizacional
infra/                         # ambiente e execução (.env, start_server, Claude Desktop)
scripts/test_mcp_client.exs    # teste ponta a ponta (pasta de dados temporária)
test/                          # testes unitários e doctests
test/support/data_seed_falso.ex # DataSeed falso: os testes rodam sem internet
test/support/jenkins_falso.ex   # Jenkins falso: os testes rodam sem Jenkins
test/support/jira_falso.ex      # Jira falso: os testes rodam sem Jira
```

## Dois tipos de erro no MCP

- **Erro de protocolo** (`{:error, codigo, mensagem, state}`): o pedido é inválido,
  como uma tool inexistente ou um argumento faltando. Código `-32602` (parâmetros
  inválidos) ou `-32002` (resource não encontrado).
- **Erro de execução** (`{:ok, conteudo, true, state}` → `isError: true`): a tool
  rodou, mas não deu certo, como um cliente não encontrado. A IA lê a mensagem e
  pode reagir.

## Lições aprendidas

- **stdout é exclusivo do protocolo.** Logs vão para o stderr (`config/config.exs`).
- **No Windows, um cliente Erlang/Elixir não fala por stdio com um processo aberto via
  `cmd.exe`.** Foi a causa do timeout original: o script de teste abria o servidor com
  `cmd.exe /c mix ...` por um `Port` do Erlang, e nada chegava ao servidor (nem um eco
  simples funcionou). Abrindo o `erl.exe` direto funciona, e é o que o
  `scripts/test_mcp_client.exs` faz no Windows. Clientes em Node, como o Claude Desktop
  e o MCP Inspector, funcionam normalmente com `cmd.exe /c mix clientes_mcp.server`
  (testado no Windows).
- **UTF-8 explícito** no stdin/stdout (`:io.setopts/2`) para acentos como em "João".
- **Encerrar ao fechar o stdin** evita processos `erl.exe` órfãos.
- **O `{:req, ...}` é necessário** mesmo usando só stdio: o SDK usa `%Req.Response{}`
  em um dos transportes HTTP e não compila sem ele. Mantenha `mint`/`hpax`
  atualizados com `mix deps.update mint hpax`.

## Referências

- Especificação MCP: https://modelcontextprotocol.io/specification
- MCP Inspector: https://modelcontextprotocol.io/docs/tools/inspector
- Elixir: Application https://hexdocs.pm/elixir/Application.html ·
  Supervisor https://hexdocs.pm/elixir/Supervisor.html ·
  GenServer https://hexdocs.pm/elixir/GenServer.html ·
  Port https://hexdocs.pm/elixir/Port.html
- Mix: `mix run` https://hexdocs.pm/mix/Mix.Tasks.Run.html ·
  `mix release` https://hexdocs.pm/mix/Mix.Tasks.Release.html
- Config em tempo de execução (`runtime.exs`): https://hexdocs.pm/elixir/Config.html e https://hexdocs.pm/mix/Mix.Tasks.Release.html#module-runtime-configuration
- Regex e classes Unicode (`\p{Cc}`): https://hexdocs.pm/elixir/Regex.html
- ExUnit e doctests: https://hexdocs.pm/ex_unit/ExUnit.DocTest.html
- Erlang: `io:setopts/2` https://www.erlang.org/doc/apps/stdlib/io.html#setopts/2 ·
  `open_port/2` https://www.erlang.org/doc/apps/erts/erlang.html#open_port/2
