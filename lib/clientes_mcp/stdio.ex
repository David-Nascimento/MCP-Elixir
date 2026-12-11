defmodule ClientesMcp.Stdio do
  def run do
    {:ok, _server} =
      MCP.Server.start_link(
        transport: {MCP.Transport.Stdio, mode: :server},
        handler: {ClientesMcp.Server, []},
        server_info: %{
          name: "clientes-mcp",
          version: "1.0.0"
        }
      )
  end
end
