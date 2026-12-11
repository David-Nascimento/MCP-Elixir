command = System.find_executable("cmd.exe")

{:ok, client} =
  MCP.Client.start_link(
    transport: {
      MCP.Transport.Stdio,
      command: command,
      args: [
        "/c",
        "mix run --no-halt -e \"ClientesMcp.Stdio.run()\""
      ]
    },
    client_info: %{
      name: "clientes-mcp-test",
      version: "1.0.0"
    },
  request_timeout: 5_000
  )
try do
  IO.puts("2. Cliente iniciado.")
  IO.inspect(MCP.Client.status(client), label: "Status")

  IO.puts("3. Tentando conectar ao servidor...")

  case MCP.Client.connect(client, 10_000) do
    {:ok, info} ->
      IO.puts("4. Conexão estabelecida!")
      IO.inspect(info.server_info)

      IO.puts("5. Consultando ferramentas...")

      {:ok, tools} = MCP.Client.list_tools(client)

      IO.inspect(tools, label: "Ferramentas disponíveis")

      IO.puts("6. Executando list_clients...")

      {:ok, result} =
        MCP.Client.call_tool(client, "list_clients", %{})

      IO.inspect(result, label: "Resultado")

    {:error, reason} ->
      IO.inspect(reason, label: "Erro de conexão")
  end
after
  MCP.Client.close(client)
end
