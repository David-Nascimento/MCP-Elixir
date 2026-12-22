defmodule ClientesMcp.ServerTest do
  # Testa os callbacks do handler diretamente, sem stdio: rápido e sem
  # depender de processos externos.
  use ExUnit.Case, async: true

  alias ClientesMcp.{Armazenamento, Auditoria, Server}

  setup do
    {:ok, state} = Server.init([])
    %{state: state}
  end

  # Decodifica o JSON do primeiro bloco de conteúdo de texto.
  defp decodificar([%{"type" => "text", "text" => texto} | _]), do: Jason.decode!(texto)

  defp chamar(state, tool, args), do: Server.handle_call_tool(tool, args, state)

  @ana %{"name" => "Ana Lima", "email" => "ana@email.com", "consentimento" => true}

  describe "init/1" do
    test "sem pasta: 3 clientes de exemplo, só em memória", %{state: state} do
      assert length(state.clients) == 3
      assert state.proximo_id == 4
      assert state.data_dir == nil
    end

    test "dados_exemplo: false começa vazio" do
      assert {:ok, %{clients: [], proximo_id: 1}} = Server.init(dados_exemplo: false)
    end
  end

  describe "tools" do
    test "anuncia as 8 tools de clientes e as 4 de massa, com inputSchema",
         %{
           state: state
         } do
      assert {:ok, tools, nil, ^state} = Server.handle_list_tools(nil, state)

      nomes = Enum.map(tools, & &1["name"])

      assert Enum.take(nomes, 8) ==
               ~w(list_clients get_client search_clients add_client update_client anonymize_client delete_client export_client_data)

      assert length(nomes) == 12

      assert Enum.all?(tools, &(&1["inputSchema"]["type"] == "object"))
    end

    test "list_clients mascara e-mail e CPF", %{state: state} do
      assert {:ok, conteudo, ^state} = chamar(state, "list_clients", %{})
      [joao | _] = decodificar(conteudo)
      assert joao["email"] == "jo***@***"
      assert joao["cpf"] == "***.982.247-**"
    end

    test "nenhuma resposta de leitura contém e-mail ou CPF completos", %{state: state} do
      respostas = [
        chamar(state, "list_clients", %{}),
        chamar(state, "get_client", %{"id" => 1}),
        chamar(state, "search_clients", %{"query" => "joão"})
      ]

      for {:ok, conteudo, _} <- respostas do
        texto = Jason.encode!(conteudo)
        refute texto =~ "joao@email.com"
        refute texto =~ "email.com"
        refute texto =~ "52998224725"
      end
    end

    test "get_client aceita id como texto e devolve erro de execução se não existir", %{
      state: state
    } do
      assert {:ok, conteudo, ^state} = chamar(state, "get_client", %{"id" => "2"})
      assert %{"name" => "Maria Sousa"} = decodificar(conteudo)
      assert {:ok, _, true, ^state} = chamar(state, "get_client", %{"id" => 99})
      assert {:error, -32_602, _, ^state} = chamar(state, "get_client", %{"id" => "abc"})
      assert {:error, -32_602, _, ^state} = chamar(state, "get_client", %{})
    end

    test "search_clients vazio é erro de execução", %{state: state} do
      assert {:ok, [%{"text" => "O texto de busca não pode ser vazio."}], true, ^state} =
               chamar(state, "search_clients", %{"query" => "   "})
    end

    test "add_client com consentimento grava e devolve mascarado", %{state: state} do
      assert {:ok, conteudo, novo} = chamar(state, "add_client", @ana)
      assert %{"id" => 4, "email" => "an***@***"} = decodificar(conteudo)
      assert length(novo.clients) == 4
      assert novo.proximo_id == 5
    end

    test "add_client sem consentimento é recusado", %{state: state} do
      args = Map.delete(@ana, "consentimento")

      assert {:ok, [%{"text" => "Cadastro exige consentimento" <> _}], true, ^state} =
               chamar(state, "add_client", args)
    end

    test "ids nunca são reaproveitados depois de eliminar", %{state: state} do
      {:ok, _, s1} = chamar(state, "add_client", @ana)
      {:ok, _, s2} = chamar(s1, "delete_client", %{"id" => 4, "confirmar" => true})
      {:ok, conteudo, _} = chamar(s2, "add_client", %{@ana | "email" => "ana2@email.com"})
      assert %{"id" => 5} = decodificar(conteudo)
    end

    test "update_client corrige", %{state: state} do
      assert {:ok, conteudo, novo} =
               chamar(state, "update_client", %{"id" => 2, "name" => "Maria S."})

      assert %{"name" => "Maria S."} = decodificar(conteudo)
      assert hd(tl(novo.clients)).name == "Maria S."
    end

    test "operações irreversíveis exigem confirmar: true", %{state: state} do
      for tool <- ~w(anonymize_client delete_client) do
        assert {:ok, [%{"text" => "Operação irreversível" <> _}], true, ^state} =
                 chamar(state, tool, %{"id" => 1})

        assert {:ok, _, true, ^state} = chamar(state, tool, %{"id" => 1, "confirmar" => "sim"})
      end
    end

    test "anonymize_client e delete_client", %{state: state} do
      assert {:ok, c1, s1} = chamar(state, "anonymize_client", %{"id" => 1, "confirmar" => true})
      assert %{"anonimizado" => true, "email" => nil, "cpf" => nil} = decodificar(c1)

      assert {:ok, c2, s2} = chamar(s1, "delete_client", %{"id" => 2, "confirmar" => true})
      assert %{"eliminado" => true} = decodificar(c2)
      assert length(s2.clients) == 2
    end

    test "export_client_data sem pasta de dados é erro de execução", %{state: state} do
      assert {:ok, [%{"text" => "A exportação exige" <> _}], true, ^state} =
               chamar(state, "export_client_data", %{"id" => 1})
    end

    test "tool desconhecida é erro de protocolo", %{state: state} do
      assert {:error, -32_602, "Ferramenta não encontrada: nao_existe", ^state} =
               chamar(state, "nao_existe", %{})
    end
  end

  describe "com pasta de dados" do
    @describetag :tmp_dir

    test "persiste, recarrega e não perde o contador de ids", %{tmp_dir: dir} do
      {:ok, state} = Server.init(data_dir: dir)
      assert File.exists?(Path.join(dir, "clientes.json"))

      {:ok, _, s1} = chamar(state, "add_client", @ana)
      {:ok, _, _} = chamar(s1, "delete_client", %{"id" => 4, "confirmar" => true})

      {:ok, recarregado} = Server.init(data_dir: dir)
      assert length(recarregado.clients) == 3
      assert recarregado.proximo_id == 5
    end

    test "trilha de auditoria registra operações SEM dados pessoais", %{tmp_dir: dir} do
      {:ok, state} = Server.init(data_dir: dir)
      {:ok, _, s1} = chamar(state, "add_client", @ana)
      {:ok, _, true, _} = chamar(s1, "add_client", Map.delete(@ana, "consentimento"))
      {:ok, _, _} = chamar(s1, "update_client", %{"id" => 4, "email" => "ana.nova@email.com"})

      trilha = Auditoria.ler(dir)

      assert [
               %{"operacao" => "add_client", "cliente_id" => 4, "resultado" => "ok"},
               %{"operacao" => "add_client", "cliente_id" => nil, "resultado" => "erro"},
               %{"operacao" => "update_client", "cliente_id" => 4, "resultado" => "ok"}
             ] = trilha

      assert Enum.all?(trilha, &Map.has_key?(&1, "em"))
      bruto = File.read!(Path.join(dir, "auditoria.jsonl"))
      refute bruto =~ "ana"
      refute bruto =~ "@"
    end

    test "export_client_data grava arquivo local completo e devolve só o caminho", %{tmp_dir: dir} do
      {:ok, state} = Server.init(data_dir: dir)

      assert {:ok, [%{"text" => texto}], ^state} =
               chamar(state, "export_client_data", %{"id" => 1})

      refute texto =~ "joao@email.com"
      refute texto =~ "52998224725"
      [caminho] = Regex.run(~r/(\S+\.json)/, texto, capture: :all_but_first)

      exportado = caminho |> File.read!() |> Jason.decode!()
      assert exportado["titular"]["email"] == "joao@email.com"
      assert exportado["titular"]["cpf"] == "52998224725"
      assert exportado["fundamento"] =~ "Art. 18"
      assert [%{"operacao" => "export_client_data"}] = Auditoria.ler(dir)
    end

    test "arquivo de dados é gravado de forma atômica (sem .tmp sobrando)", %{tmp_dir: dir} do
      :ok = Armazenamento.salvar(dir, %{clientes: [], proximo_id: 1})
      assert File.ls!(dir) == ["clientes.json"]
    end

    test "arquivo corrompido impede a subida em vez de apagar dados", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "clientes.json"), "{ quebrado")
      assert {:error, "Não foi possível ler" <> _} = Server.init(data_dir: dir)
    end
  end

  describe "resources" do
    test "lista o aviso de privacidade e um resource por cliente", %{state: state} do
      assert {:ok, resources, nil, ^state} = Server.handle_list_resources(nil, state)

      assert Enum.map(resources, & &1["uri"]) ==
               ~w(privacidade://aviso clientes://1 clientes://2 clientes://3)
    end

    test "aviso de privacidade traz finalidade, base legal e direitos", %{state: state} do
      assert {:ok, [%{"text" => aviso}], ^state} =
               Server.handle_read_resource("privacidade://aviso", state)

      assert aviso =~ "Finalidade"
      assert aviso =~ "Art. 7º"
      assert aviso =~ "Art. 18"
    end

    test "lê um cliente mascarado", %{state: state} do
      assert {:ok, [conteudo], ^state} = Server.handle_read_resource("clientes://1", state)
      assert %{"email" => "jo***@***"} = Jason.decode!(conteudo["text"])
    end

    test "anuncia o template e recusa URIs inválidas", %{state: state} do
      assert {:ok, [%{"uriTemplate" => "clientes://{id}"}], nil, ^state} =
               Server.handle_list_resource_templates(nil, state)

      for uri <- ~w(clientes://99 clientes://abc outra://1) do
        assert {:error, -32_002, _msg, ^state} = Server.handle_read_resource(uri, state)
      end
    end
  end

  describe "prompts" do
    test "lista o prompt resumo_clientes", %{state: state} do
      assert {:ok, [%{"name" => "resumo_clientes"}], nil, ^state} =
               Server.handle_list_prompts(nil, state)
    end

    test "monta a mensagem com dados MASCARADOS e o foco sanitizado e limitado", %{state: state} do
      foco = "emails\u0000\n" <> String.duplicate("x", 500)

      assert {:ok, %{"messages" => [m]}, ^state} =
               Server.handle_get_prompt("resumo_clientes", %{"foco" => foco}, state)

      texto = m["content"]["text"]
      assert texto =~ "emails " <> String.duplicate("x", 193) <> "."
      assert texto =~ "jo***@***"
      refute texto =~ "email.com"
      refute texto =~ "joao@email.com"
      refute texto =~ "\u0000"
    end

    test "funciona sem argumentos e recusa prompt desconhecido", %{state: state} do
      assert {:ok, %{"messages" => [_]}, ^state} =
               Server.handle_get_prompt("resumo_clientes", nil, state)

      assert {:error, -32_602, _msg, ^state} = Server.handle_get_prompt("x", %{}, state)
    end
  end

  describe "catálogo (anotações, autocompletar)" do
    test "toda tool tem título e anotações coerentes", %{state: state} do
      {:ok, tools, nil, _} = Server.handle_list_tools(nil, state)

      for t <- tools do
        assert is_binary(t["title"]), t["name"]

        assert %{"readOnlyHint" => ro, "idempotentHint" => _, "openWorldHint" => _} =
                 t["annotations"]

        assert t["annotations"]["title"] == t["title"]

        if ro,
          do: refute(Map.has_key?(t["annotations"], "destructiveHint")),
          else: assert(is_boolean(t["annotations"]["destructiveHint"]))
      end

      por_nome = Map.new(tools, &{&1["name"], &1["annotations"]})

      destrutivas = for {n, a} <- por_nome, a["destructiveHint"] == true, do: n
      assert Enum.sort(destrutivas) == ~w(anonymize_client delete_client update_client)

      leitura = for {n, a} <- por_nome, a["readOnlyHint"], do: n

      assert Enum.sort(leitura) ==
               ~w(get_client list_clients listar_massas listar_segmentos search_clients status_dataseed)

      externas = for {n, a} <- por_nome, a["openWorldHint"], do: n
      assert Enum.sort(externas) == ~w(gerar_massa listar_segmentos status_dataseed)
    end

    test "tool sem anotação não sobe" do
      assert_raise ArgumentError, ~r/não tem anotações/, fn ->
        ClientesMcp.Catalogo.com_anotacoes([%{"name" => "nova_tool"}])
      end
    end

    test "autocompletar sugere só ids (nunca nomes)", %{state: state} do
      ref = %{"type" => "ref/resource", "uri" => "clientes://{id}"}

      assert {:ok, %{"values" => ["1", "2", "3"]}, _} =
               Server.handle_complete(ref, %{"name" => "id", "value" => ""}, state)

      assert {:ok, %{"values" => ["2"]}, _} =
               Server.handle_complete(ref, %{"name" => "id", "value" => "2"}, state)

      {:ok, completo, _} = Server.handle_complete(ref, %{"name" => "id", "value" => ""}, state)
      refute inspect(completo) =~ "Silva"
    end

    test "identidade e instruções do servidor" do
      info = ClientesMcp.Catalogo.server_info()
      assert info.name == "clientes-mcp"
      assert info.title == "ClientesMcp"
      assert info.version == to_string(Application.spec(:clientes_mcp, :vsn))
      assert ClientesMcp.Catalogo.instrucoes() =~ "IRREVERSÍVEIS"
    end
  end

  doctest ClientesMcp.Catalogo
end
