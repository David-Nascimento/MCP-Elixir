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
  @ctx %{cliente: Falso, config: @config}

  defp chamar(nome, args \\ %{}, ctx \\ @ctx), do: Jira.chamar(nome, args, ctx)

  test "as 4 tools têm nome, descrição e inputSchema" do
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
end
