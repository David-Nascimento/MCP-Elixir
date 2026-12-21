defmodule ClientesMcp.DataSeed.HTTP do
  @moduledoc """
  Cliente HTTP real do DataSeed, feito com `Req`.

    * Timeout longo (`CLIENTES_MCP_DATASEED_TIMEOUT_MS`): serviços gratuitos podem
      estar "dormindo" e levar perto de 1 minuto para responder a primeira
      chamada.
    * O `Req` repete sozinho erros transitórios (503, timeout de conexão...).
    * Erros viram mensagens em português, prontas para a IA mostrar.
  """

  @behaviour ClientesMcp.DataSeed

  @impl true
  def saude(config), do: get(config, "/health", [])

  @impl true
  def metadados(config), do: get(config, "/api", [])

  @impl true
  def gerar(config, params), do: get(config, "/generate", params)

  defp get(config, caminho, params) do
    requisicao =
      Req.new(
        base_url: config.url,
        receive_timeout: config.timeout_ms,
        retry: :transient,
        max_retries: 2,
        headers: [{"user-agent", "clientes_mcp/0.1"}]
      )

    case Req.get(requisicao, url: caminho, params: params) do
      {:ok, %Req.Response{status: 200, body: corpo}} ->
        {:ok, corpo}

      {:ok, %Req.Response{status: status, body: %{"error" => mensagem}}} ->
        {:error, "O DataSeed recusou o pedido (HTTP #{status}): #{mensagem}"}

      {:ok, %Req.Response{status: status}} ->
        {:error, "O DataSeed respondeu com HTTP #{status}."}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error,
         "O DataSeed não respondeu em #{div(config.timeout_ms, 1000)} s. " <>
           "Se ele estava hibernando, tente de novo em instantes."}

      {:error, erro} ->
        {:error,
         "Não foi possível falar com o DataSeed (#{config.url}): #{Exception.message(erro)}"}
    end
  end
end
