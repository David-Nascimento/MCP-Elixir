defmodule ClientesMcp.DataSeed do
  @moduledoc """
  Contrato (behaviour) do cliente da API do DataSeed.

  A implementação real é `ClientesMcp.DataSeed.HTTP`. Os testes usam um cliente
  falso (`test/support/data_seed_falso.ex`), então rodam sem rede.
  Qual usar vem da configuração `:dataseed_cliente`.

  Endpoints do DataSeed:

    * `GET /health`   → `{"status": "ok", "time": ...}`
    * `GET /api`      → segmentos, parâmetros e limite de registros
    * `GET /generate` → `{"count": n, "segment": s, "data": [...]}` (JSON)
      ou texto CSV; erros vêm como `{"error": mensagem}` com HTTP 400
  """

  @typedoc "URL base e tempo máximo de cada chamada."
  @type config :: %{url: String.t(), timeout_ms: pos_integer()}

  @typedoc "Corpo da resposta: mapa (JSON) ou texto (CSV)."
  @type corpo :: map() | String.t()

  @callback saude(config()) :: {:ok, map()} | {:error, String.t()}
  @callback metadados(config()) :: {:ok, map()} | {:error, String.t()}
  @callback gerar(config(), params :: keyword()) :: {:ok, corpo()} | {:error, String.t()}

  @doc "Segmentos que o DataSeed oferece (usados no inputSchema e na validação)."
  @spec segmentos() :: [String.t()]
  def segmentos,
    do: ~w(pf pj endereco contato produto cliente pedido transacao cartao endereco_internacional)

  @doc "Cliente configurado (real ou falso)."
  @spec cliente() :: module()
  def cliente,
    do: Application.get_env(:clientes_mcp, :dataseed_cliente, ClientesMcp.DataSeed.HTTP)

  @doc "Configuração atual (URL e timeout)."
  @spec config() :: config()
  def config do
    %{
      url: Application.get_env(:clientes_mcp, :dataseed_url),
      timeout_ms: Application.get_env(:clientes_mcp, :dataseed_timeout_ms)
    }
  end
end
