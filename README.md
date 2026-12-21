# ClientesMcp

Servidor **MCP** em **Elixir/OTP**, via **stdio**, que liga um assistente de IA a uma
carteira de clientes com LGPD, a um gerador de massa de dados, ao **Jenkins** e ao
**Jira Cloud** — incluindo a triagem de testes que falharam e a abertura da issue certa.

`23 tools` · `2 resources` · `1 prompt` · `18 doctests + 127 testes` · `mix ci` no pre-push

![Arquitetura do ClientesMcp](docs/img/arquitetura.svg)

## Funcionando hoje

Servidor registrado no Codex (OpenAI) como MCP local — sobe em menos de 1 s com as 23 tools:

<img src="docs/img/codex-servidor.png" alt="Painel de servidores MCP do Codex mostrando clientes-mcp com inicialização em 788 ms e 23 ferramentas" width="560">

Triagem de um build real e criação da issue no Jira, chamando as tools direto pelo MCP Inspector:

![Saída real do MCP Inspector: triagem, prévia, criação da KAN-9 e bloqueio de duplicata](docs/img/inspector-jira.svg)

## Tools

| Grupo | Tools | Destaque |
|---|---|---|
| **Clientes (LGPD)** | `list_clients` `get_client` `search_clients` `add_client` `update_client` `anonymize_client` `delete_client` `export_client_data` | dados mascarados; `consentimento: true` para cadastrar; `confirmar: true` para anonimizar/eliminar |
| **Massa de dados** | `status_dataseed` `listar_segmentos` `gerar_massa` `listar_massas` | API [DataSeed](https://dataseed.nascimento-dev.workers.dev/api) · seed reproduzível · até 100 registros · arquivo local |
| **Jenkins** | `jenkins_status` `jenkins_listar_jobs` `jenkins_build` `jenkins_testes` `jenkins_triagem` `jenkins_log` | só leitura · log com segredos mascarados |
| **Jira Cloud** | `jira_status` `jira_buscar` `jira_issue` `jira_comentarios` `jira_criar_issue` | JQL com `nextPageToken` · criação em 2 etapas, sem duplicata |
| Resources | `clientes://{id}` `privacidade://aviso` | ficha mascarada · aviso de privacidade |
| Prompt | `resumo_clientes` | resumo da carteira com dados mascarados |

## Do build que falhou à issue no Jira

![Pipeline da triagem com os builds 16 e 15](docs/img/triagem.svg)

![Sequência completa: triagem, prévia, aprovação, criação e bloqueio de duplicata](docs/img/fluxo-jira.svg)

- **Ambiente vira Tarefa, produto vira Bug.** 71 testes derrubados pelo ServeRest parado = 1 Tarefa.
- **Prévia primeiro.** Sem `confirmar: true` (o booleano, não o texto) nada é gravado.
- **Sem duplicata.** A impressão digital da causa vira rótulo; issue aberta com o mesmo rótulo é devolvida em vez de criada.
- **`POST` sem retry automático.** Repetir à mão é seguro por causa da impressão digital.

## LGPD

![O que fica no disco e o que vai para a IA](docs/img/lgpd.svg)

Mapa artigo × código e o que depende da organização: [`docs/LGPD.md`](docs/LGPD.md).

## Rodar

Requisitos: Elixir 1.19+ e Erlang/OTP 26+.

```bash
mix deps.get
mix ci                                 # formato, hex.audit, compile sem avisos, testes
mix run scripts/test_mcp_client.exs    # ponta a ponta: cliente MCP real + servidor
```

O ponta a ponta usa uma pasta de dados temporária e roda as seções de DataSeed, Jenkins
e Jira só quando há configuração (no Jira, só pede a **prévia** — nunca cria).
Sem internet: `CLIENTES_MCP_E2E_SEM_INTERNET=1`.

Release (sobe sem Elixir instalado):

```powershell
$env:MIX_ENV = "prod"; mix release --overwrite; Remove-Item Env:MIX_ENV
```

## Conectar a um cliente MCP

Sempre pelo `infra/start_server.bat`: ele carrega o `infra/.env` e usa a release.

**Codex** (`~/.codex/config.toml`, ou *Plugins > MCPs > Adicionar servidor MCP*):

```toml
[mcp_servers.clientes-mcp]
command = "cmd.exe"
args = ["/d", "/c", "E:\\Projetos\\dev\\clientes_mcp\\infra\\start_server.bat"]
tool_timeout_sec = 120
```

**Claude Desktop** (`claude_desktop_config.json`):

```json
{ "mcpServers": { "clientes-mcp": {
  "command": "E:\\Projetos\\dev\\clientes_mcp\\infra\\start_server.bat", "args": [] } } }
```

**MCP Inspector** (sem IA no meio):

```powershell
npx @modelcontextprotocol/inspector --cli cmd.exe /d /c infra\start_server.bat --method tools/list
```

## Configuração

`copy infra\.env.example infra\.env` — o `.env` nunca vai para o Git.

| Variável | Padrão | Uso |
|---|---|---|
| `CLIENTES_MCP_DATA_DIR` | `%LOCALAPPDATA%\clientes_mcp` | clientes, auditoria, exportações, massas |
| `CLIENTES_MCP_LOG_LEVEL` | `info` | log no stderr (use `warning` em produção) |
| `CLIENTES_MCP_DADOS_EXEMPLO` | `true` | 3 clientes fictícios se a pasta estiver vazia |
| `CLIENTES_MCP_CONTROLADOR` | — | controlador (LGPD) nas exportações |
| `CLIENTES_MCP_DATASEED_URL` | `https://dataseed.nascimento-dev.workers.dev` | API de massa |
| `CLIENTES_MCP_DATASEED_TIMEOUT_MS` | `20000` | espera pelo DataSeed |
| `CLIENTES_MCP_MAX_REGISTROS` | `100` | limite por `gerar_massa` |
| `CLIENTES_MCP_JENKINS_URL` / `_USUARIO` / `_TOKEN` | — | Jenkins (usuário + API token) |
| `CLIENTES_MCP_JENKINS_TIMEOUT_MS` | `15000` | espera pelo Jenkins |
| `CLIENTES_MCP_JIRA_URL` / `_EMAIL` / `_TOKEN` | — | Jira Cloud (e-mail + API token sem escopos) |
| `CLIENTES_MCP_JIRA_TIMEOUT_MS` | `15000` | espera pelo Jira |
| `RELEASE_DISTRIBUTION` | — | `none` desliga a distribuição Erlang |

Tokens: Jenkins em *usuário > Security > API Token*; Jira em
[id.atlassian.com › API tokens](https://id.atlassian.com/manage-profile/security/api-tokens) (**Create API token**).

## Estrutura

```
lib/clientes_mcp/
├── application.ex · stdio.ex · server.ex       # OTP, transporte stdio, roteamento MCP
├── clientes.ex · privacidade.ex                # regras, sanitização, máscaras LGPD
├── armazenamento.ex · auditoria.ex · exportacao.ex
├── massa.ex · data_seed.ex · data_seed/http.ex
├── jenkins.ex · jenkins/cliente.ex · jenkins/http.ex
├── triagem.ex                                  # ambiente × produto, impressão digital
├── jira.ex · jira/cliente.ex · jira/http.ex · jira/adf.ex
└── segredos.ex                                 # token/senha/JWT → *** antes da IA
config/{config,runtime}.exs · infra/ · docs/ · scripts/ · test/support/*_falso.ex
```

Cada integração = **behaviour** + cliente **HTTP real** (Req) + **falso** em `test/support`:
`mix test` roda sem rede.

## Erros no MCP

| Tipo | Retorno | Quando |
|---|---|---|
| Protocolo | `-32602` / `-32002` | argumento faltando, tool ou resource inexistente |
| Execução | `isError: true` | a tool rodou e não deu certo (a IA lê a mensagem e reage) |

## Lições aprendidas

- **stdout é só do protocolo**: logs no stderr.
- **Windows**: um `Port` do Erlang não conversa com filho aberto via `cmd.exe`; o teste abre o `erl.exe` direto. Clientes em Node (Codex, Claude Desktop, Inspector) funcionam com `cmd.exe /c`.
- **UTF-8 explícito** (`:io.setopts/2`) e **encerrar no EOF** do stdin (sem `erl.exe` órfão).
- **`{:req, ...}` é necessário**: o SDK não compila sem ele.
- **O assistente pode recusar um tema** (o Codex recusou um bug de segurança): o servidor não contorna — a issue é aberta à mão.

## Referências

- MCP: [especificação](https://modelcontextprotocol.io/specification) · [Inspector](https://modelcontextprotocol.io/docs/tools/inspector)
- Elixir: [Application](https://hexdocs.pm/elixir/Application.html) · [Supervisor](https://hexdocs.pm/elixir/Supervisor.html) · [Config](https://hexdocs.pm/elixir/Config.html) · [Enum.group_by/3](https://hexdocs.pm/elixir/Enum.html#group_by/3) · [DocTest](https://hexdocs.pm/ex_unit/ExUnit.DocTest.html)
- Mix: [release](https://hexdocs.pm/mix/Mix.Tasks.Release.html) · Req: [retry](https://hexdocs.pm/req/Req.Steps.html#retry/1)
- Erlang: [io:setopts/2](https://www.erlang.org/doc/apps/stdlib/io.html#setopts/2) · [crypto:hash/2](https://www.erlang.org/doc/apps/crypto/crypto.html#hash/2) · [open_port/2](https://www.erlang.org/doc/apps/erts/erlang.html#open_port/2)
- APIs: [Jenkins remote API](https://www.jenkins.io/doc/book/using/remote-access-api/) · [Jira Cloud REST v3](https://developer.atlassian.com/cloud/jira/platform/rest/v3/)
