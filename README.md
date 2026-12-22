# ClientesMcp

Servidor **MCP** em **Elixir/OTP**, via **stdio**, que liga um assistente de IA a uma
carteira de clientes com **LGPD** e a um gerador de **massa de dados** para testes.

`12 tools` · `2 resources` · `1 prompt` · `autocompletar` · `14 doctests + 84 testes` · `mix ci` no pre-push

![Arquitetura do ClientesMcp](docs/img/arquitetura.svg)

> A integração com **Jenkins e Jira** (triagem de falhas e abertura de bugs) vive no
> [agentes-qa-hub](https://github.com/David-Nascimento/agentes-qa-hub), na agente Mnemósine.

## Tools

| Grupo | Tools | Destaque |
|---|---|---|
| **Clientes (LGPD)** | `list_clients` `get_client` `search_clients` `add_client` `update_client` `anonymize_client` `delete_client` `export_client_data` | dados mascarados; `consentimento: true` para cadastrar; `confirmar: true` para anonimizar/eliminar |
| **Massa de dados** | `status_dataseed` `listar_segmentos` `gerar_massa` `listar_massas` | API [DataSeed](https://dataseed.nascimento-dev.workers.dev/api) · seed reproduzível · até 100 registros · arquivo local |
| Resources | `clientes://{id}` `privacidade://aviso` | ficha mascarada · aviso de privacidade |
| Prompt | `resumo_clientes` | resumo da carteira com dados mascarados |

## O que o cliente MCP recebe

| No `initialize` | Conteúdo |
|---|---|
| `serverInfo` | `clientes-mcp` · título **ClientesMcp** · versão do `mix.exs` · descrição · site |
| `instructions` | regras para o modelo: máscaras, busca só por nome, `consentimento`, pedir confirmação antes do irreversível, massa só fictícia |
| `capabilities` | `tools` · `resources` (com template) · `prompts` · `completions` |

Cada tool traz `title` e `annotations` (`ClientesMcp.Catalogo`). Os clientes usam as dicas para aprovar leituras sozinhos e pedir confirmação no que é destrutivo:

| Dica | Tools |
|---|---|
| `readOnlyHint` | `list_clients` `get_client` `search_clients` `status_dataseed` `listar_segmentos` `listar_massas` |
| `destructiveHint` | `update_client` `anonymize_client` `delete_client` |
| `openWorldHint` (fala com serviço externo) | `status_dataseed` `listar_segmentos` `gerar_massa` |

As dicas não substituem a proteção: o irreversível continua exigindo `confirmar: true`, validado no servidor.

**Autocompletar** (`completion/complete`): ids para `clientes://{id}` (só ids, nunca nomes) e sugestões para o argumento `foco` do prompt `resumo_clientes`.

## LGPD

![O que fica no disco e o que vai para a IA](docs/img/lgpd.svg)

Mapa artigo × código e o que depende da organização: [`docs/LGPD.md`](docs/LGPD.md).

## Massa de dados

- **Mesma seed = mesmos dados.** Sem seed, o servidor sorteia uma e a devolve.
- **Arquivo local, amostra para a IA.** A massa inteira vai para `massas/`; a conversa recebe o caminho, 2 registros e a seed.
- **Limite antes da API.** Acima de `CLIENTES_MCP_MAX_REGISTROS` (100) o pedido é recusado; se o DataSeed devolver menos do que o pedido, a resposta traz `incompleta`.
- **Nunca sobrescreve.** Gravação com `:exclusive`; nomes iguais ganham `-2`, `-3`…

## Rodar

Requisitos: Elixir 1.19+ e Erlang/OTP 26+.

```bash
mix deps.get
mix ci                                 # formato, hex.audit, compile sem avisos, testes
mix run scripts/test_mcp_client.exs    # ponta a ponta: cliente MCP real + servidor
```

O ponta a ponta usa uma pasta de dados temporária. Sem internet (pula o DataSeed):
`CLIENTES_MCP_E2E_SEM_INTERNET=1`.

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
| `RELEASE_DISTRIBUTION` | — | `none` desliga a distribuição Erlang |

## Estrutura

```
lib/clientes_mcp/
├── application.ex · stdio.ex · server.ex       # OTP, transporte stdio, roteamento MCP
├── catalogo.ex                                 # identidade, instruções, anotações, autocompletar
├── clientes.ex · privacidade.ex                # regras, sanitização, máscaras LGPD
├── armazenamento.ex · auditoria.ex · exportacao.ex
└── massa.ex · data_seed.ex · data_seed/http.ex # massa de dados (behaviour + HTTP)
config/{config,runtime}.exs · infra/ · docs/ · scripts/ · test/support/data_seed_falso.ex
```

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
- **Um dono por integração**: Jenkins e Jira ficaram no agentes-qa-hub para não haver dois robôs escrevendo no mesmo Jira.

## Licença

Proprietária — todos os direitos reservados. Código publicado só para consulta; veja [`LICENSE`](LICENSE).

## Referências

- MCP: [especificação](https://modelcontextprotocol.io/specification) · [Inspector](https://modelcontextprotocol.io/docs/tools/inspector)
- Elixir: [Application](https://hexdocs.pm/elixir/Application.html) · [Supervisor](https://hexdocs.pm/elixir/Supervisor.html) · [Config](https://hexdocs.pm/elixir/Config.html) · [DocTest](https://hexdocs.pm/ex_unit/ExUnit.DocTest.html)
- Mix: [release](https://hexdocs.pm/mix/Mix.Tasks.Release.html) · Req: [retry](https://hexdocs.pm/req/Req.Steps.html#retry/1)
- Erlang: [io:setopts/2](https://www.erlang.org/doc/apps/stdlib/io.html#setopts/2) · [open_port/2](https://www.erlang.org/doc/apps/erts/erlang.html#open_port/2)
