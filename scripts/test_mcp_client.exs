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

# Jenkins e Jira: usam as variáveis do ambiente ou, se faltarem, as do
# infra/.env. Só as variáveis pedidas; tokens nunca são impressos.
ler_env = fn nomes ->
  arquivo =
    case File.read("infra/.env") do
      {:ok, conteudo} -> String.split(conteudo, ~r/\r?\n/)
      _ -> []
    end

  for nome <- nomes, into: %{} do
    do_arquivo =
      Enum.find_value(arquivo, fn linha ->
        case String.split(String.trim(linha), "=", parts: 2) do
          [^nome, valor] when valor != "" -> String.trim(valor)
          _ -> nil
        end
      end)

    {nome, System.get_env(nome) || do_arquivo}
  end
end

completo? = fn mapa -> Enum.all?(mapa, fn {_, v} -> is_binary(v) and v != "" end) end

jenkins_env =
  ler_env.(~w(CLIENTES_MCP_JENKINS_URL CLIENTES_MCP_JENKINS_USUARIO CLIENTES_MCP_JENKINS_TOKEN))

jira_env = ler_env.(~w(CLIENTES_MCP_JIRA_URL CLIENTES_MCP_JIRA_EMAIL CLIENTES_MCP_JIRA_TOKEN))

jenkins_configurado? = completo?.(jenkins_env)
jira_configurado? = completo?.(jira_env)

env =
  [
    {"CLIENTES_MCP_DATA_DIR", pasta_teste},
    {"CLIENTES_MCP_DADOS_EXEMPLO", "true"},
    {"CLIENTES_MCP_LOG_LEVEL", "warning"}
  ] ++
    if(jenkins_configurado?, do: Map.to_list(jenkins_env), else: []) ++
    if(jira_configurado?, do: Map.to_list(jira_env), else: [])

defmodule Checagem do
  # (Um módulo definido no próprio script não pode ser importado com `import`
  # no nível do arquivo, por isso chamamos Checagem.ok!/3 pelo nome.)
  @moduledoc false

  # Confere um resultado; se falhar, mostra o erro e encerra com código 1.
  def ok!(descricao, {:ok, resultado}, validar) do
    # Se a validação quebrar (ex.: veio uma mensagem de erro em vez de JSON),
    # conta como falha e mostra a resposta, em vez de derrubar o script.
    valido =
      try do
        validar.(resultado)
      rescue
        _ -> false
      end

    if valido do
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
    # 120 s: o DataSeed (massa de dados) pode estar hibernando e levar
    # perto de 1 minuto para responder a primeira chamada.
    request_timeout: 120_000
  )

call = fn tool, argumentos ->
  MCP.Client.call_tool(client, tool, argumentos, timeout: 125_000)
end

try do
  IO.puts("\nConexão")

  Checagem.ok!(
    "initialize",
    MCP.Client.connect(client, 35_000),
    &(&1.server_info.name == "clientes-mcp")
  )

  IO.puts("\nTools de leitura (com dados mascarados)")

  Checagem.ok!(
    "tools/list tem 23 tools (8 clientes + 4 massa + 6 Jenkins + 5 Jira)",
    MCP.Client.list_tools(client),
    &(length(&1["tools"]) == 23)
  )

  Checagem.ok!("list_clients: 3 clientes, e-mail mascarado", call.("list_clients", %{}), fn r ->
    lista = Checagem.json(r)
    length(lista) == 3 and hd(lista)["email"] == "jo***@***"
  end)

  Checagem.ok!(
    "list_clients não vaza e-mail, domínio nem CPF",
    call.("list_clients", %{}),
    fn r ->
      t = Checagem.texto(r)
      not (t =~ "joao@email.com" or t =~ "email.com" or t =~ "52998224725")
    end
  )

  Checagem.ok!(
    "search_clients NÃO pesquisa por e-mail",
    call.("search_clients", %{"query" => "email.com"}),
    fn r -> Checagem.json(r) == [] end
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
    fn r -> Checagem.json(r)["email"] == "an***@***" end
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
      Jason.decode!(t)["email"] == "jo***@***"
    end
  )

  IO.puts("\nPrompts")

  Checagem.ok!("prompts/list", MCP.Client.list_prompts(client), &(length(&1["prompts"]) == 1))

  Checagem.ok!(
    "prompts/get resumo_clientes (dados mascarados)",
    MCP.Client.get_prompt(client, "resumo_clientes", %{"foco" => "clientes cadastrados no mês"}),
    fn r ->
      t = r["messages"] |> hd() |> get_in(["content", "text"])
      t =~ "clientes cadastrados no mês" and not (t =~ "email.com")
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

  # Massa de dados: fala com o DataSeed de verdade (precisa de internet).
  # Para rodar sem internet:  set CLIENTES_MCP_E2E_SEM_INTERNET=1
  if System.get_env("CLIENTES_MCP_E2E_SEM_INTERNET") == "1" do
    IO.puts("\nMassa de dados: pulada (CLIENTES_MCP_E2E_SEM_INTERNET=1)")
  else
    IO.puts(
      "\nMassa de dados (DataSeed no ar; a 1ª chamada pode demorar se ele estiver hibernando)"
    )

    Checagem.ok!("status_dataseed", call.("status_dataseed", %{}), fn r ->
      Checagem.json(r)["status"] == "no ar"
    end)

    Checagem.ok!("listar_segmentos", call.("listar_segmentos", %{}), fn r ->
      "cliente" in Checagem.json(r)["segmentos"]
    end)

    args_cliente = %{"segmento" => "cliente", "quantidade" => 3, "seed" => 42}

    ler = fn r ->
      r |> Checagem.json() |> Map.fetch!("arquivo") |> File.read!() |> Jason.decode!()
    end

    primeira =
      Checagem.ok!("gerar_massa cliente x3, seed 42", call.("gerar_massa", args_cliente), fn r ->
        Checagem.json(r)["registros"] == 3 and length(ler.(r)["dados"]) == 3
      end)

    Checagem.ok!("mesma seed gera os mesmos dados", call.("gerar_massa", args_cliente), fn r ->
      ler.(r)["dados"] == ler.(primeira)["dados"]
    end)

    Checagem.ok!(
      "gerar_massa pf x2 em CSV",
      call.("gerar_massa", %{
        "segmento" => "pf",
        "quantidade" => 2,
        "formato" => "csv",
        "seed" => 7
      }),
      fn r ->
        resumo = Checagem.json(r)
        resumo["registros"] == 2 and File.exists?(resumo["arquivo"])
      end
    )

    Checagem.ok!(
      "quantidade acima do limite -> recusada",
      call.("gerar_massa", %{"segmento" => "pf", "quantidade" => 500}),
      &(&1["isError"] == true)
    )

    Checagem.ok!("listar_massas", call.("listar_massas", %{}), fn r ->
      length(Checagem.json(r)["massas"]) == 3
    end)

    Checagem.ok!(
      "trilha registra as massas sem conteúdo",
      {:ok, ClientesMcp.Auditoria.ler(pasta_teste)},
      fn trilha ->
        Enum.count(trilha, &(&1["operacao"] == "gerar_massa" and &1["resultado"] == "ok")) == 3
      end
    )
  end

  # Jenkins (só leitura): roda se URL, usuário e token estiverem definidos.
  if jenkins_configurado? do
    IO.puts("\nJenkins (#{jenkins_env["CLIENTES_MCP_JENKINS_URL"]})")

    Checagem.ok!("jenkins_status", call.("jenkins_status", %{}), fn r ->
      Checagem.json(r)["status"] == "no ar"
    end)

    jobs =
      Checagem.ok!("jenkins_listar_jobs", call.("jenkins_listar_jobs", %{}), fn r ->
        Checagem.json(r)["total"] >= 1
      end)
      |> Checagem.json()
      |> Map.fetch!("jobs")

    case Enum.find(jobs, & &1["ultimo_build"]) do
      nil ->
        IO.puts("  [aviso] nenhum job tem build ainda: rode um no Jenkins para testar o resto")

      %{"nome" => job} ->
        Checagem.ok!(
          "jenkins_build #{job} (último)",
          call.("jenkins_build", %{"job" => job}),
          fn r ->
            is_integer(Checagem.json(r)["numero"])
          end
        )

        Checagem.ok!(
          "jenkins_log #{job} (10 linhas)",
          call.("jenkins_log", %{"job" => job, "linhas" => 10}),
          fn r ->
            Checagem.json(r)["linhas_mostradas"] in 1..10
          end
        )

        Checagem.ok!(
          "jenkins_triagem #{job} (agrupa por causa)",
          call.("jenkins_triagem", %{"job" => job}),
          fn r -> is_integer(Checagem.json(r)["causas"]) end
        )

        # Com JUnit vem o relatório; sem JUnit vem um erro explicado. Os dois valem.
        Checagem.ok!(
          "jenkins_testes #{job} responde",
          call.("jenkins_testes", %{"job" => job}),
          fn r ->
            r["isError"] == true or is_integer(Checagem.json(r)["passaram"])
          end
        )
    end

    Checagem.ok!(
      "jenkins_build com nome perigoso -> recusado",
      call.("jenkins_build", %{"job" => "../script"}),
      &(&1["isError"] == true)
    )
  else
    IO.puts(
      "\nJenkins: pulado (defina CLIENTES_MCP_JENKINS_URL, _USUARIO e _TOKEN no infra/.env)"
    )
  end

  # Jira Cloud (só leitura): roda se URL, e-mail e token estiverem definidos.
  if jira_configurado? do
    IO.puts("\nJira (#{jira_env["CLIENTES_MCP_JIRA_URL"]})")

    Checagem.ok!("jira_status", call.("jira_status", %{}), fn r ->
      Checagem.json(r)["status"] == "no ar"
    end)

    # O Jira Cloud recusa JQL sem filtro; "updated >= -365d" limita a busca.
    busca =
      Checagem.ok!(
        "jira_buscar (atualizadas no último ano, até 5)",
        call.("jira_buscar", %{
          "jql" => "updated >= -365d ORDER BY updated DESC",
          "quantidade" => 5
        }),
        fn r -> is_list(Checagem.json(r)["issues"]) end
      )

    case Checagem.json(busca)["issues"] do
      [%{"chave" => chave} | _] ->
        Checagem.ok!("jira_issue #{chave}", call.("jira_issue", %{"chave" => chave}), fn r ->
          Checagem.json(r)["chave"] == chave
        end)

        # SÓ a prévia: o teste ponta a ponta nunca cria nada no seu Jira.
        [projeto | _] = String.split(chave, "-")

        Checagem.ok!(
          "jira_criar_issue SEM confirmar -> só prévia (#{projeto})",
          call.("jira_criar_issue", %{
            "projeto" => projeto,
            "tipo" => "tarefa",
            "resumo" => "Prévia do teste ponta a ponta do ClientesMcp (não deve ser criada)"
          }),
          fn r -> Checagem.json(r)["previa"] == true end
        )

        Checagem.ok!(
          "jira_comentarios #{chave}",
          call.("jira_comentarios", %{"chave" => chave, "quantidade" => 3}),
          fn r -> is_list(Checagem.json(r)["comentarios"]) end
        )

      [] ->
        IO.puts("  [aviso] nenhuma issue atualizada no último ano: crie uma para testar o resto")
    end

    Checagem.ok!(
      "jira_issue com chave fora do formato -> recusada",
      call.("jira_issue", %{"chave" => "../QA-1"}),
      &(&1["isError"] == true)
    )
  else
    IO.puts("\nJira: pulado (defina CLIENTES_MCP_JIRA_URL, _EMAIL e _TOKEN no infra/.env)")
  end

  IO.puts("\nOK: todas as checagens passaram.")
after
  MCP.Client.close(client)
  File.rm_rf(pasta_teste)
end
