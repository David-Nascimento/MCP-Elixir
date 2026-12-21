defmodule ClientesMcp.JiraTest do
  use ExUnit.Case, async: true

  alias ClientesMcp.Jira
  alias ClientesMcp.Jira.Falso

  doctest ClientesMcp.Jira.ADF
  doctest ClientesMcp.Jira.Cliente

  @config %{
    url: "https://exemplo.atlassian.net",
    email: "qa@exemplo.com",
    token: "token-de-teste",
    timeout_ms: 1_000
  }
  @ctx %{cliente: Falso, config: @config, data_dir: nil}

  defp chamar(nome, args \\ %{}, ctx \\ @ctx), do: Jira.chamar(nome, args, ctx)

  test "as 5 tools têm nome, descrição e inputSchema" do
    tools = Jira.tools()
    assert Enum.map(tools, & &1["name"]) == Jira.nomes()

    for t <- tools do
      assert t["inputSchema"]["additionalProperties"] == false
    end
  end

  test "sem e-mail ou token: não configurado" do
    ctx = %{@ctx | config: %{@config | email: nil}}
    assert {:erro, m} = chamar("jira_status", %{}, ctx)
    assert m =~ "não configurado"
  end

  describe "jira_status" do
    test "mostra quem está logado, sem e-mail, accountId nem token" do
      assert {:ok, r} = chamar("jira_status")
      assert r.logado_como == "David QA"
      texto = inspect(r)
      refute texto =~ "token-de-teste"
      refute texto =~ "123:abc"
      refute texto =~ "x@y.z"
    end

    test "login recusado" do
      Process.put(:jira_falso, :login_recusado)
      assert {:erro, m} = chamar("jira_status")
      assert m =~ "401"
    end
  end

  describe "jira_buscar" do
    test "busca, resume e devolve a próxima página" do
      assert {:ok, r} = chamar("jira_buscar", %{"jql" => " project = QA "})

      assert {"/rest/api/3/search/jql", params} = Process.get(:jira_falso_chamada)
      assert params[:jql] == "project = QA"
      assert params[:maxResults] == 20

      assert [issue] = r.issues
      assert issue.chave == "QA-1"
      assert issue.status == "Em andamento"
      assert issue.responsavel == "Ana Dev"
      assert issue.link == "https://exemplo.atlassian.net/browse/QA-1"
      assert r.proxima_pagina == "pagina2"
      refute inspect(r) =~ "999:zzz"
    end

    test "segue para a próxima página e para no fim" do
      assert {:ok, r} =
               chamar("jira_buscar", %{
                 "jql" => "project = QA",
                 "pagina" => "pagina2",
                 "quantidade" => 5
               })

      assert {_, params} = Process.get(:jira_falso_chamada)
      assert params[:nextPageToken] == "pagina2"
      assert params[:maxResults] == 5
      assert [%{chave: "QA-2"}] = r.issues
      assert r.proxima_pagina == nil
    end

    test "repassa o erro de JQL do Jira" do
      assert {:erro, m} = chamar("jira_buscar", %{"jql" => "INVALIDA"})
      assert m =~ "xpto"
    end

    test "recusa entradas inválidas antes de chamar o Jira" do
      Process.delete(:jira_falso_chamada)

      for args <- [
            %{"jql" => ""},
            %{"jql" => "   "},
            %{"jql" => String.duplicate("a", 1001)},
            %{"jql" => 5},
            %{"jql" => "x", "quantidade" => 0},
            %{"jql" => "x", "quantidade" => 51},
            %{"jql" => "x", "pagina" => "a b"},
            %{"jql" => "x", "pagina" => "../../x?y"}
          ] do
        assert {:erro, _} = chamar("jira_buscar", args), inspect(args)
      end

      assert Process.get(:jira_falso_chamada) == nil
      assert {:invalido, _} = chamar("jira_buscar", %{})
    end
  end

  describe "jira_issue" do
    test "detalhes com descrição em texto, cortada e mascarada" do
      assert {:ok, i} = chamar("jira_issue", %{"chave" => "qa-1"})
      assert {"/rest/api/3/issue/QA-1", _} = Process.get(:jira_falso_chamada)
      assert i.chave == "QA-1"
      assert i.relator == "David QA"
      assert i.componentes == ["Autenticação"]
      assert i.pai == "QA-100"
      assert i.descricao =~ "Passos: abrir o login. token=***"
      refute i.descricao =~ "abc"
      assert String.length(i.descricao) == 3001
    end

    test "issue inexistente" do
      assert {:erro, m} = chamar("jira_issue", %{"chave" => "QA-999"})
      assert m =~ "Não encontrei a issue QA-999"
    end

    test "recusa chaves fora do formato" do
      Process.delete(:jira_falso_chamada)

      for chave <- ["QA", "QA-0", "../QA-1", "QA-1/comment", "1QA-1", "QA-1?x=1", 123] do
        assert {:erro, _} = chamar("jira_issue", %{"chave" => chave}), inspect(chave)
      end

      assert Process.get(:jira_falso_chamada) == nil
      assert {:invalido, _} = chamar("jira_issue", %{})
    end
  end

  describe "jira_comentarios" do
    test "mais recentes primeiro, em texto, com segredo mascarado" do
      assert {:ok, r} = chamar("jira_comentarios", %{"chave" => "QA-1"})
      assert {"/rest/api/3/issue/QA-1/comment", params} = Process.get(:jira_falso_chamada)
      assert params[:orderBy] == "-created"
      assert r.total == 2
      assert [%{autor: "Ana Dev", texto: "Corrigido no build 42."}, segundo] = r.comentarios
      assert segundo.texto == "Reaberto: ainda falha. senha=***"
    end

    test "quantidade" do
      assert {:ok, %{mostrados: 1}} =
               chamar("jira_comentarios", %{"chave" => "QA-1", "quantidade" => 1})

      assert {:erro, _} = chamar("jira_comentarios", %{"chave" => "QA-1", "quantidade" => 51})
    end
  end

  describe "jira_criar_issue" do
    @pedido %{
      "projeto" => "kan",
      "tipo" => "bug",
      "resumo" => "Token JWT expõe a senha",
      "descricao" => "Passos:\n1) login\n2) decodificar\n\nAuthorization: Bearer abc",
      "impressao_digital" => "mcp-0123456789"
    }

    test "sem confirmar: só prévia, NADA é enviado ao Jira" do
      assert {:ok, r} = chamar("jira_criar_issue", @pedido)
      assert r.previa == true
      assert r.criaria.projeto == "KAN"
      assert r.criaria.tipo == "Bug"
      assert r.criaria.rotulos == ["clientes-mcp", "mcp-0123456789"]
      assert r.criaria.descricao =~ "Authorization: ***"
      assert r.aviso =~ "NADA foi criado"
      assert Process.get(:jira_falso_posts) == nil
    end

    test "confirmar: true cria uma vez, com o tipo resolvido e a descrição em ADF" do
      assert {:ok, r} = chamar("jira_criar_issue", Map.put(@pedido, "confirmar", true))
      assert r.criada == true
      assert r.chave == "KAN-50"
      assert r.link == "https://exemplo.atlassian.net/browse/KAN-50"

      assert [%{"fields" => campos}] = Process.get(:jira_falso_posts)
      assert campos["project"] == %{"key" => "KAN"}
      assert campos["issuetype"] == %{"id" => "1002"}
      assert campos["labels"] == ["clientes-mcp", "mcp-0123456789"]
      assert %{"type" => "doc", "content" => [_, _]} = campos["description"]
    end

    test "tarefa usa o tipo Task quando o projeto está em inglês" do
      Process.put(:jira_falso_tipos, ["Task", "Epic"])

      assert {:ok, %{criaria: %{tipo: "Task"}}} =
               chamar("jira_criar_issue", %{@pedido | "tipo" => "tarefa"})

      assert {:erro, m} = chamar("jira_criar_issue", @pedido)
      assert m =~ "Tipos disponíveis: Task, Epic"
    end

    test "não duplica: com issue aberta da mesma causa, devolve a existente" do
      Process.put(:jira_falso_duplicata, "mcp-0123456789")

      for confirmar <- [false, true] do
        assert {:ok, r} = chamar("jira_criar_issue", Map.put(@pedido, "confirmar", confirmar))
        assert r.ja_existe == true
        assert r.chave == "KAN-7"
      end

      assert Process.get(:jira_falso_posts) == nil
    end

    test "só o booleano true confirma" do
      for valor <- ["true", 1, "sim"] do
        assert {:erro, m} = chamar("jira_criar_issue", Map.put(@pedido, "confirmar", valor))
        assert m =~ "booleano"
      end

      assert Process.get(:jira_falso_posts) == nil
    end

    test "falha no POST: erro com orientação, e a trilha registra" do
      dir = Path.join(System.tmp_dir!(), "jira_auditoria_#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      Process.put(:jira_falso, :post_falha)

      ctx = %{@ctx | data_dir: dir}
      assert {:erro, m} = chamar("jira_criar_issue", Map.put(@pedido, "confirmar", true), ctx)
      assert m =~ "Repetir é seguro"

      assert [%{"operacao" => "jira_criar_issue", "resultado" => "erro"}] =
               ClientesMcp.Auditoria.ler(dir)
    end

    test "criação bem-sucedida vai para a trilha sem o texto da issue" do
      dir = Path.join(System.tmp_dir!(), "jira_auditoria_#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      ctx = %{@ctx | data_dir: dir}
      assert {:ok, _} = chamar("jira_criar_issue", Map.put(@pedido, "confirmar", true), ctx)

      assert [%{"detalhes" => %{"chave" => "KAN-50", "projeto" => "KAN", "tipo" => "bug"}} = e] =
               ClientesMcp.Auditoria.ler(dir)

      refute inspect(e) =~ "Token JWT"
    end

    test "recusa entradas inválidas antes de chamar o Jira" do
      Process.delete(:jira_falso_chamada)

      for {campo, valor} <- [
            {"projeto", "kan-1"},
            {"projeto", "K"},
            {"tipo", "epico"},
            {"resumo", "   "},
            {"resumo", String.duplicate("a", 256)},
            {"descricao", String.duplicate("a", 10_001)},
            {"impressao_digital", "abc"},
            {"rotulos", ["com espaço"]},
            {"rotulos", Enum.map(1..11, &"r#{&1}")}
          ] do
        assert {:erro, _} = chamar("jira_criar_issue", Map.put(@pedido, campo, valor)),
               inspect({campo, valor})
      end

      assert Process.get(:jira_falso_chamada) == nil
      assert {:invalido, _} = chamar("jira_criar_issue", %{"projeto" => "KAN"})
    end

    test "projeto inexistente" do
      assert {:erro, m} = chamar("jira_criar_issue", %{@pedido | "projeto" => "XYZ"})
      assert m =~ "Projeto XYZ não encontrado"
    end
  end
end
