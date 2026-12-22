defmodule ClientesMcp.Stdio do
  @moduledoc """
  Ponto de entrada do servidor MCP via stdio.

  Uso, a partir da raiz do projeto:

      mix clientes_mcp.server

  Ou a partir de uma release (veja o README):

      bin/clientes_mcp eval "ClientesMcp.Stdio.run()"

  A função `run/0`:

    1. garante que a aplicação está iniciada (no `eval` de uma release ela
       não sobe sozinha);
    2. coloca o `MCP.Server` debaixo do `ClientesMcp.Supervisor`;
    3. fica bloqueada enquanto o cliente estiver conectado;
    4. encerra a VM quando o stdin é fechado, para não sobrarem processos
       `erl.exe` órfãos quando o cliente desconecta.
  """

  @spec run() :: no_return()
  def run do
    {:ok, _apps} = Application.ensure_all_started(:clientes_mcp)

    # stdin/stdout em UTF-8. Sem isso, em alguns ambientes (como o Windows)
    # o "ã" de "João" pode sair em latin1, que é JSON inválido para o cliente.
    :ok = :io.setopts(:standard_io, encoding: :unicode)

    {:ok, server} = Supervisor.start_child(ClientesMcp.Supervisor, child_spec())

    # Quando o cliente fecha o stdin, o processo do transporte termina.
    # Monitoramos esse processo para saber a hora de encerrar a VM.
    ref = server |> MCP.Server.transport() |> Process.monitor()

    receive do
      {:DOWN, ^ref, :process, _pid, _reason} -> System.halt(0)
    end
  end

  @doc """
  Especificação de filho (child spec) do servidor MCP.

  `restart: :temporary`: se o servidor cair, o Supervisor não tenta
  reiniciá-lo, porque o stdin já foi consumido e o cliente MCP é quem deve
  abrir uma nova conexão (ele reinicia o processo inteiro).
  """
  @spec child_spec() :: Supervisor.child_spec()
  def child_spec do
    Supervisor.child_spec(
      {
        MCP.Server,
        # Identidade e instruções para o cliente e o modelo (ver ClientesMcp.Catalogo).
        transport: {MCP.Transport.Stdio, mode: :server},
        handler:
          {ClientesMcp.Server,
           data_dir: Application.get_env(:clientes_mcp, :data_dir),
           dados_exemplo: Application.get_env(:clientes_mcp, :dados_exemplo, true)},
        server_info: ClientesMcp.Catalogo.server_info(),
        instructions: ClientesMcp.Catalogo.instrucoes()
      },
      id: ClientesMcp.MCPServer,
      restart: :temporary
    )
  end
end
