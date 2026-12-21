defmodule ClientesMcp.Jenkins.Cliente do
  @moduledoc """
  Contrato (behaviour) de quem conversa com a API REST do Jenkins.

  A implementação real é `ClientesMcp.Jenkins.HTTP`. Os testes usam um
  Jenkins de mentira (`test/support/jenkins_falso.ex`), então rodam sem
  Jenkins e sem internet. Qual usar vem da configuração `:jenkins_cliente`.

  Rotas usadas (todas só de leitura, `GET`):

    * `/api/json` — o Jenkins e seus jobs
    * `/job/<job>/<build>/api/json` — um build
    * `/job/<job>/<build>/testReport/api/json` — o relatório JUnit do build
    * `/job/<job>/<build>/consoleText` — o log do build, em texto puro

  `<build>` é um número ou um apelido do Jenkins: `lastBuild`,
  `lastFailedBuild`, `lastSuccessfulBuild`.
  """

  @typedoc "Configuração da conexão (o token nunca sai daqui)."
  @type config :: %{
          url: String.t() | nil,
          usuario: String.t() | nil,
          token: String.t() | nil,
          timeout_ms: pos_integer()
        }

  @typedoc "`:nao_encontrado` = HTTP 404; texto = mensagem pronta para a IA."
  @type erro :: :nao_encontrado | String.t()

  @callback get_json(config(), caminho :: String.t(), params :: keyword()) ::
              {:ok, map()} | {:error, erro()}

  @callback get_texto(config(), caminho :: String.t()) ::
              {:ok, String.t()} | {:error, erro()}

  @doc "Módulo que faz as chamadas (o real ou o falso dos testes)."
  @spec modulo() :: module()
  def modulo, do: Application.get_env(:clientes_mcp, :jenkins_cliente, ClientesMcp.Jenkins.HTTP)

  @doc "Configuração atual, lida da aplicação (veja config/runtime.exs)."
  @spec config() :: config()
  def config do
    %{
      url: Application.get_env(:clientes_mcp, :jenkins_url),
      usuario: Application.get_env(:clientes_mcp, :jenkins_usuario),
      token: Application.get_env(:clientes_mcp, :jenkins_token),
      timeout_ms: Application.get_env(:clientes_mcp, :jenkins_timeout_ms, 15_000)
    }
  end

  @doc """
  A conexão está completa? (URL, usuário e token preenchidos)

      iex> ClientesMcp.Jenkins.Cliente.configurado?(%{url: "http://localhost:8080", usuario: "admin", token: "x", timeout_ms: 1000})
      true
      iex> ClientesMcp.Jenkins.Cliente.configurado?(%{url: "http://localhost:8080", usuario: "admin", token: nil, timeout_ms: 1000})
      false
  """
  @spec configurado?(config()) :: boolean()
  def configurado?(%{url: url, usuario: usuario, token: token}),
    do: Enum.all?([url, usuario, token], &(is_binary(&1) and &1 != ""))
end
