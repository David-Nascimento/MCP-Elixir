# elixir-mcp — ClientesMcp

Servidor [MCP (Model Context Protocol)](https://modelcontextprotocol.io) escrito em Elixir com o [`mcp_elixir_sdk`](https://hex.pm/packages/mcp_elixir_sdk), usando transporte **stdio**.

## Ferramentas expostas

| Ferramenta     | Descrição                              |
| -------------- | -------------------------------------- |
| `list_clients` | Lista todos os clientes cadastrados (JSON) |

## Estrutura

```
lib/
  clientes_mcp/
    application.ex   # aplicação OTP
    server.ex        # handler MCP (tools)
    stdio.ex         # inicia o servidor via stdio
scripts/
  test_mcp_client.exs  # cliente MCP de teste
test/
```

## Como rodar

Requer Elixir `~> 1.19`.

```bash
mix deps.get
mix run --no-halt -e "ClientesMcp.Stdio.run()"
```

### Testar com o cliente de exemplo

```bash
mix run scripts/test_mcp_client.exs
```

> O script usa `cmd.exe` para iniciar o servidor (Windows).

## Referências

- [Documentação do Elixir](https://hexdocs.pm/elixir/)
- [Mix](https://hexdocs.pm/mix/)
- [Erlang/OTP — Design Principles](https://www.erlang.org/doc/system/design_principles.html)
