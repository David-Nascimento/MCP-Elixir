defmodule ClientesMcp.Jira.Cliente do
  @moduledoc """
  Contrato (behaviour) de quem conversa com a API REST v3 do Jira Cloud.

  A implementação real é `ClientesMcp.Jira.HTTP`. Os testes usam um Jira de
  mentira (`test/support/jira_falso.ex`). Qual usar vem da configuração
  `:jira_cliente`.

  Rotas de leitura (`GET`):

    * `/rest/api/3/myself` — quem está logado (serve para testar o login)
    * `/rest/api/3/search/jql` — busca por JQL, paginada por `nextPageToken`
    * `/rest/api/3/issue/<CHAVE>` — uma issue
    * `/rest/api/3/issue/<CHAVE>/comment` — comentários da issue
    * `/rest/api/3/issue/createmeta/<PROJETO>/issuetypes` — tipos de issue do projeto

  Rota de escrita (`POST`), usada só por `jira_criar_issue` com `confirmar: true`:

    * `/rest/api/3/issue` — cria uma issue

  A rota antiga `/rest/api/3/search` foi removida do Jira Cloud; por isso a
  busca usa `/search/jql`, que não devolve o total, só a próxima página.
  """

  @typedoc "Configuração da conexão (o token nunca sai daqui)."
  @type config :: %{
          url: String.t() | nil,
          email: String.t() | nil,
          token: String.t() | nil,
          timeout_ms: pos_integer()
        }

  @typedoc "`:nao_encontrado` = HTTP 404; texto = mensagem pronta para a IA."
  @type erro :: :nao_encontrado | String.t()

  @callback get(config(), caminho :: String.t(), params :: keyword()) ::
              {:ok, map()} | {:error, erro()}

  @callback post(config(), caminho :: String.t(), corpo :: map()) ::
              {:ok, map()} | {:error, erro()}

  @doc "Módulo que faz as chamadas (o real ou o falso dos testes)."
  @spec modulo() :: module()
  def modulo, do: Application.get_env(:clientes_mcp, :jira_cliente, ClientesMcp.Jira.HTTP)

  @doc "Configuração atual, lida da aplicação (veja config/runtime.exs)."
  @spec config() :: config()
  def config do
    %{
      url: Application.get_env(:clientes_mcp, :jira_url),
      email: Application.get_env(:clientes_mcp, :jira_email),
      token: Application.get_env(:clientes_mcp, :jira_token),
      timeout_ms: Application.get_env(:clientes_mcp, :jira_timeout_ms, 15_000)
    }
  end

  @doc """
  A conexão está completa? (URL, e-mail e token preenchidos)

      iex> ClientesMcp.Jira.Cliente.configurado?(%{url: "https://x.atlassian.net", email: "a@b.c", token: "t", timeout_ms: 1000})
      true
      iex> ClientesMcp.Jira.Cliente.configurado?(%{url: "https://x.atlassian.net", email: nil, token: "t", timeout_ms: 1000})
      false
  """
  @spec configurado?(config()) :: boolean()
  def configurado?(%{url: url, email: email, token: token}),
    do: Enum.all?([url, email, token], &(is_binary(&1) and &1 != ""))
end
