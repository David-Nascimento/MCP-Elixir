defmodule ClientesMcp.Server do
  @behaviour MCP.Server.Handler

  @impl true
  def init(_opts) do
    clients = [
      %{id: 1, name: "João Silva", email: "joao@email.com"},
      %{id: 2, name: "Maria Sousa", email: "maria@email.com"},
      %{id: 3, name: "Pedro Santos", email: "pedro@email.com"}
    ]

    {:ok, %{clients: clients}}
  end

  @impl true
  def handle_list_tools(_cursor, state) do
    tools = [
      %{
        "name" => "list_clients",
        "description" => "Lista todos os clientes cadastrados",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{},
          "additionalProperties" => false
        }
      }
    ]

    {:ok, tools, nil, state}
  end

  @impl true
  def handle_call_tool("list_clients", _args, state) do
    clients_json = Jason.encode!(state.clients)

    {
      :ok,
      [
        %{
          "type" => "text",
          "text" => clients_json
        }
      ],
      state
    }
  end

  @impl true
  def handle_call_tool(_name, _args, state) do
    {:error, -32_602, "Ferramenta não encontrada", state}
  end
end
