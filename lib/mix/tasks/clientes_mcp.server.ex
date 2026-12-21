defmodule Mix.Tasks.ClientesMcp.Server do
  @shortdoc "Sobe o servidor MCP ClientesMcp via stdio"

  @moduledoc """
  Sobe o servidor MCP via stdio.

      mix clientes_mcp.server
      mix clientes_mcp.server --no-compile --no-deps-check

  Por que uma tarefa Mix em vez de `mix run -e "ClientesMcp.Stdio.run()"`?
  A linha de comando fica sem aspas nem parênteses, que cada shell e cada
  cliente MCP (Claude Desktop, Inspector, scripts) tratam de um jeito.
  O comando é o mesmo em qualquer sistema.

  ## Opções

    * `--no-compile` — não compila antes (use quando já compilou; assim o
      Mix não escreve "Compiling..." no stdout, que é exclusivo do JSON-RPC)
    * `--no-deps-check` — não confere as dependências
  """

  use Mix.Task

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start", args)
    ClientesMcp.Stdio.run()
  end
end
