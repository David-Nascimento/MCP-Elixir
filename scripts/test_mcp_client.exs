# Cliente de teste ponta a ponta do servidor ClientesMcp.
#
# Uso (na raiz do projeto):
#
#     mix run scripts/test_mcp_client.exs
#
# O `mix run` compila o projeto ANTES de executar este script. Assim, quando o
# servidor (processo filho) sobe, não há compilação pendente.
#
# O servidor usa uma pasta de dados TEMPORÁRIA, apagada no fim: o teste
# nunca mexe nos seus dados reais.

# Argumentos do `mix` para subir o servidor: a tarefa `mix clientes_mcp.server`.
# --no-compile / --no-deps-check: o projeto já foi compilado por este `mix run`,
# então o servidor não precisa checar nada e não imprime mensagens do Mix
# (como "Compiling...") no stdout, que é exclusivo do JSON-RPC.
mix_args = ["clientes_mcp.server", "--no-compile", "--no-deps-check"]

# Como abrir o processo do servidor.
#
# Windows: o Port do Erlang NÃO consegue conversar por stdio com um filho
# aberto via cmd.exe (testado: nem um eco simples responde). Abrindo o
# erl.exe DIRETO funciona. Então montamos aqui a mesma linha que o
# mix.bat/elixir.bat montariam, sem passar pelo cmd.exe.
#
# Outros sistemas: `mix` é um executável comum e pode ser aberto direto.
{command, args} =
  case :os.type() do
    {:win32, _} ->
      bin = "elixir" |> System.find_executable() |> Path.dirname()
      raiz = bin |> Path.join("../lib") |> Path.expand()

      {System.find_executable("erl"),
       [
         "-noshell",
         "-elixir_root",
         raiz,
         "-pa",
         Path.join(raiz, "elixir/ebin"),
         "-s",
         "elixir",
         "start_cli",
         "-extra",
         Path.join(bin, "mix") | mix_args
       ]}

    _ ->
      {System.find_executable("mix"), mix_args}
  end

pasta_teste =
  Path.join(System.tmp_dir!(), "clientes_mcp_e2e_#{System.unique_integer([:positive])}")

env = [
  {"CLIENTES_MCP_DATA_DIR", pasta_teste},
  {"CLIENTES_MCP_DADOS_EXEMPLO", "true"},
  {"CLIENTES_MCP_LOG_LEVEL", "warning"}
]

defmodule Checagem do
  # (Um módulo definido no próprio script não pode ser importado com `import`
  # no nível do arquivo, por isso chamamos Checagem.ok!/3 pelo nome.)
  @moduledoc false

  # Confere um resultado; se falhar, mostra o erro e encerra com código 1.
  def ok!(descricao, {:ok, resultado}, validar) do
    if validar.(resultado) do
      IO.puts("  [OK]    #{descricao}")
      resultado
    else
      falhar(descricao, resultado)
    end
  end

  def ok!(descricao, outro, _validar), do: falhar(descricao, outro)

  def texto(%{"content" => [%{"text" => t} | _]}), do: t
  def json(r), do: Jason.decode!(texto(r))

  defp falhar(descricao, resultado) do
    IO.puts("  [FALHA] #{descricao}: #{inspect(resultado)}")
    System.halt(1)
  end
end

IO.puts("Iniciando o servidor: #{Enum.join(args, " ")}")
IO.puts("Pasta de dados temporária: #{pasta_teste}")

{:ok, client} =
  MCP.Client.start_link(
    transport: {MCP.Transport.Stdio, command: command, args: args, env: env},
    client_info: %{name: "clientes-mcp-test", version: "1.0.0"},
    # A subida de uma VM Erlang no Windows pode passar de 5 s.
    request_timeout: 30_000
  )

call = fn tool, argumentos -> MCP.Client.call_tool(client, tool, argumentos) end

try do
  IO.puts("\nConexão")

  Checagem.ok!(
    "initialize",
    MCP.Client.connect(client, 35_000),
    &(&1.server_info.name == "clientes-mcp")
  )

  IO.puts("\nTools de leitura (com dados mascarados)")

  Checagem.ok!(
    "tools/list tem 8 tools",
    MCP.Client.list_tools(client),
    &(length(&1["tools"]) == 8)
  )

  Checagem.ok!("list_clients: 3 clientes, e-mail mascarado", call.("list_clients", %{}), fn r ->
    lista = Checagem.json(r)
    length(lista) == 3 and hd(lista)["email"] == "jo***@email.com"
  end)

  Checagem.ok!(
    "list_clients não vaza e-mail nem CPF completos",
    call.("list_clients", %{}),
    fn r ->
      not (Checagem.texto(r) =~ "joao@email.com" or Checagem.texto(r) =~ "52998224725")
    end
  )

  Checagem.ok!("get_client id=2", call.("get_client", %{"id" => 2}), fn r ->
    Checagem.json(r)["name"] == "Maria Sousa"
  end)

  Checagem.ok!(
    "get_client id=99 -> isError",
    call.("get_client", %{"id" => 99}),
    &(&1["isError"] == true)
  )

  Checagem.ok!("search_clients 'joão'", call.("search_clients", %{"query" => "joão"}), fn r ->
    match?([%{"id" => 1}], Checagem.json(r))
  end)

  IO.puts("\nLGPD: consentimento e direitos do titular")

  ana = %{"name" => "Ana Lima", "email" => "ana@email.com", "cpf" => "111.444.777-35"}

  Checagem.ok!("add_client SEM consentimento -> recusado", call.("add_client", ana), fn r ->
    r["isError"] == true and Checagem.texto(r) =~ "consentimento"
  end)

  Checagem.ok!(
    "add_client COM consentimento",
    call.("add_client", Map.put(ana, "consentimento", true)),
    fn r -> Checagem.json(r)["id"] == 4 and Checagem.json(r)["cpf"] == "***.444.777-**" end
  )

  Checagem.ok!(
    "update_client (correção)",
    call.("update_client", %{"id" => 4, "email" => "ana.lima@email.com"}),
    fn r -> Checagem.json(r)["email"] == "an***@email.com" end
  )

  Checagem.ok!(
    "export_client_data grava arquivo local",
    call.("export_client_data", %{"id" => 4}),
    fn r ->
      t = Checagem.texto(r)
      caminho = Regex.run(~r/(\S+\.json)/, t, capture: :all_but_first) |> List.first()
      exportado = caminho |> File.read!() |> Jason.decode!()
      not (t =~ "ana.lima@email.com") and exportado["titular"]["email"] == "ana.lima@email.com"
    end
  )

  Checagem.ok!(
    "anonymize_client sem confirmar -> recusado",
    call.("anonymize_client", %{"id" => 4}),
    &(&1["isError"] == true)
  )

  Checagem.ok!(
    "anonymize_client (anonimização)",
    call.("anonymize_client", %{"id" => 4, "confirmar" => true}),
    fn r -> Checagem.json(r)["anonimizado"] == true and Checagem.json(r)["email"] == nil end
  )

  Checagem.ok!(
    "delete_client (eliminação)",
    call.("delete_client", %{"id" => 4, "confirmar" => true}),
    fn r -> Checagem.json(r)["eliminado"] == true end
  )

  Checagem.ok!(
    "list_clients voltou a ter 3",
    call.("list_clients", %{}),
    &(length(Checagem.json(&1)) == 3)
  )

  IO.puts("\nResources")

  Checagem.ok!("resources/list (aviso + 3 clientes)", MCP.Client.list_resources(client), fn r ->
    length(r["resources"]) == 4
  end)

  Checagem.ok!(
    "resources/read privacidade://aviso",
    MCP.Client.read_resource(client, "privacidade://aviso"),
    fn r ->
      [%{"text" => t}] = r["contents"]
      t =~ "Art. 18"
    end
  )

  Checagem.ok!(
    "resources/read clientes://1 (mascarado)",
    MCP.Client.read_resource(client, "clientes://1"),
    fn r ->
      [%{"text" => t}] = r["contents"]
      Jason.decode!(t)["email"] == "jo***@email.com"
    end
  )

  IO.puts("\nPrompts")

  Checagem.ok!("prompts/list", MCP.Client.list_prompts(client), &(length(&1["prompts"]) == 1))

  Checagem.ok!(
    "prompts/get resumo_clientes (dados mascarados)",
    MCP.Client.get_prompt(client, "resumo_clientes", %{"foco" => "domínios de e-mail"}),
    fn r ->
      t = r["messages"] |> hd() |> get_in(["content", "text"])
      t =~ "domínios de e-mail" and not (t =~ "joao@email.com")
    end
  )

  IO.puts("\nTrilha de auditoria")
  trilha = ClientesMcp.Auditoria.ler(pasta_teste)
  bruto = File.read!(Path.join(pasta_teste, "auditoria.jsonl"))

  Checagem.ok!("operações registradas", {:ok, trilha}, &(length(&1) == 6))

  Checagem.ok!(
    "trilha sem dados pessoais",
    {:ok, bruto},
    &(not (&1 =~ "@") and not (&1 =~ "Ana"))
  )

  IO.puts("\nOK: todas as checagens passaram.")
after
  MCP.Client.close(client)
  File.rm_rf(pasta_teste)
end
