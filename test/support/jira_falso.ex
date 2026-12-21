defmodule ClientesMcp.Jira.Falso do
  @moduledoc """
  Jira Cloud de mentira para os testes: responde como a API REST v3, sem rede.

  Controle pelo dicionário do processo do teste:

      Process.put(:jira_falso, :login_recusado)
      Process.put(:jira_falso, :post_falha)             # o POST de criação falha
      Process.put(:jira_falso_duplicata, "mcp-...")     # já existe issue com o rótulo
      Process.put(:jira_falso_tipos, ["Task", "Epic"])  # tipos do projeto

  A última chamada fica em `Process.get(:jira_falso_chamada)` e os POSTs em
  `Process.get(:jira_falso_posts)`.

  Issues: `QA-1` (bug com descrição em ADF e 2 comentários) e `QA-2`.
  """

  @behaviour ClientesMcp.Jira.Cliente

  @impl true
  def get(_config, caminho, params) do
    Process.put(:jira_falso_chamada, {caminho, params})

    case Process.get(:jira_falso) do
      :login_recusado -> {:error, "O Jira recusou o login (HTTP 401)."}
      _ -> responder(caminho, params)
    end
  end

  @impl true
  def post(_config, caminho, corpo) do
    Process.put(:jira_falso_chamada, {caminho, corpo})
    Process.put(:jira_falso_posts, [corpo | Process.get(:jira_falso_posts, [])])

    case Process.get(:jira_falso) do
      :post_falha ->
        {:error, "O Jira não respondeu em 15 s."}

      _ ->
        {:ok, %{"id" => "10050", "key" => "KAN-50", "self" => "https://x/rest/api/3/issue/10050"}}
    end
  end

  defp responder("/rest/api/3/myself", _),
    do: {:ok, %{"displayName" => "David QA", "accountId" => "123:abc", "emailAddress" => "x@y.z"}}

  defp responder("/rest/api/3/issue/createmeta/" <> resto, _params) do
    case resto do
      "KAN/issuetypes" ->
        nomes = Process.get(:jira_falso_tipos, ["Tarefa", "Bug", "Epic", "Subtarefa"])

        tipos =
          nomes
          |> Enum.with_index(1)
          |> Enum.map(fn {nome, i} ->
            %{"id" => "100#{i}", "name" => nome, "subtask" => nome == "Subtarefa"}
          end)

        {:ok, %{"issueTypes" => tipos, "total" => length(tipos)}}

      _ ->
        {:error, :nao_encontrado}
    end
  end

  defp responder("/rest/api/3/search/jql", params) do
    cond do
      is_binary(Process.get(:jira_falso_duplicata)) and
          params[:jql] =~ Process.get(:jira_falso_duplicata) ->
        {:ok,
         %{
           "issues" => [
             %{
               "key" => "KAN-7",
               "fields" => %{"summary" => "x", "status" => %{"name" => "Tarefas pendentes"}}
             }
           ]
         }}

      params[:jql] =~ "labels =" ->
        {:ok, %{"issues" => [], "isLast" => true}}

      params[:jql] =~ "INVALIDA" ->
        {:error, "O Jira recusou o pedido: Erro na consulta JQL: campo 'xpto' não existe."}

      params[:nextPageToken] == "pagina2" ->
        {:ok, %{"issues" => [issue("QA-2")], "isLast" => true}}

      true ->
        {:ok, %{"issues" => [issue("QA-1")], "nextPageToken" => "pagina2", "isLast" => false}}
    end
  end

  defp responder("/rest/api/3/issue/QA-1", _), do: {:ok, issue("QA-1")}

  defp responder("/rest/api/3/issue/QA-1/comment", params) do
    comentarios = [
      comentario("Ana Dev", "Corrigido no build 42."),
      comentario("David QA", "Reaberto: ainda falha. senha=123456")
    ]

    {:ok,
     %{
       "total" => 2,
       "comments" => Enum.take(comentarios, params[:maxResults] || 50)
     }}
  end

  defp responder(_, _), do: {:error, :nao_encontrado}

  defp issue(chave) do
    %{
      "key" => chave,
      "id" => "10001",
      "fields" => %{
        "summary" => "Login falha com senha errada",
        "issuetype" => %{"name" => "Bug"},
        "status" => %{"name" => "Em andamento"},
        "priority" => %{"name" => "High"},
        "assignee" => %{"displayName" => "Ana Dev", "accountId" => "999:zzz"},
        "reporter" => %{"displayName" => "David QA", "accountId" => "123:abc"},
        "labels" => ["regressao", "login"],
        "created" => "2026-12-20T10:00:00.000-0300",
        "updated" => "2026-12-21T09:00:00.000-0300",
        "components" => [%{"name" => "Autenticação"}],
        "fixVersions" => [],
        "parent" => %{"key" => "QA-100"},
        "description" => %{
          "type" => "doc",
          "version" => 1,
          "content" => [
            %{
              "type" => "paragraph",
              "content" => [%{"type" => "text", "text" => "Passos: abrir o login. token=abc"}]
            },
            %{
              "type" => "paragraph",
              "content" => [%{"type" => "text", "text" => String.duplicate("y", 4000)}]
            }
          ]
        }
      }
    }
  end

  defp comentario(autor, texto) do
    %{
      "author" => %{"displayName" => autor, "accountId" => "1:a"},
      "created" => "2026-12-21T08:00:00.000-0300",
      "body" => %{
        "type" => "doc",
        "content" => [
          %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => texto}]}
        ]
      }
    }
  end
end
