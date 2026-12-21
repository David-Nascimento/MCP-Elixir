defmodule ClientesMcp.Jira.HTTP do
  @moduledoc """
  Cliente HTTP real do Jira Cloud, feito com `Req`.

    * Login por **e-mail + API token** (HTTP Basic), o jeito do Jira Cloud
      para scripts. O token é criado em
      https://id.atlassian.com/manage-profile/security/api-tokens
    * O token só vai no cabeçalho da requisição: nunca aparece em mensagens
      de erro, logs ou respostas para a IA.
    * Quando o Jira recusa uma JQL (HTTP 400), a mensagem dele é repassada,
      para a IA conseguir corrigir a consulta.
  """

  @behaviour ClientesMcp.Jira.Cliente

  @impl true
  def get(config, caminho, params) do
    config
    |> requisicao(retry: :transient, max_retries: 1)
    |> Req.get(url: caminho, params: params)
    |> traduzir(config)
  end

  # POST NUNCA é repetido automaticamente (retry: false): se a resposta se
  # perder no caminho, repetir poderia criar a mesma issue duas vezes.
  @impl true
  def post(config, caminho, corpo) do
    config
    |> requisicao(retry: false)
    |> Req.post(url: caminho, json: corpo)
    |> traduzir(config)
  end

  defp requisicao(config, opcoes) do
    Req.new(
      [
        base_url: config.url,
        auth: {:basic, "#{config.email}:#{config.token}"},
        receive_timeout: config.timeout_ms,
        headers: [{"accept", "application/json"}, {"user-agent", "clientes_mcp/0.1"}]
      ] ++ opcoes
    )
  end

  defp traduzir(resposta, config) do
    case resposta do
      {:ok, %Req.Response{status: status, body: %{} = corpo}} when status in [200, 201] ->
        {:ok, corpo}

      {:ok, %Req.Response{status: status}} when status in [200, 201] ->
        {:error, "O Jira respondeu em um formato inesperado (não é JSON)."}

      {:ok, %Req.Response{status: 400, body: corpo}} ->
        {:error, "O Jira recusou o pedido: #{mensagens(corpo)}"}

      {:ok, %Req.Response{status: 401}} ->
        {:error,
         "O Jira recusou o login (HTTP 401). Confira CLIENTES_MCP_JIRA_EMAIL " <>
           "e CLIENTES_MCP_JIRA_TOKEN no infra/.env."}

      {:ok, %Req.Response{status: 403}} ->
        {:error,
         "O Jira recusou o pedido (HTTP 403): seu usuário não tem permissão para isso " <>
           "neste projeto (para criar issue, é preciso a permissão \"Create issues\")."}

      {:ok, %Req.Response{status: 404}} ->
        {:error, :nao_encontrado}

      {:ok, %Req.Response{status: 429}} ->
        {:error, "O Jira limitou as chamadas (HTTP 429). Espere um pouco e tente de novo."}

      {:ok, %Req.Response{status: status}} ->
        {:error, "O Jira respondeu com HTTP #{status}."}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, "O Jira não respondeu em #{div(config.timeout_ms, 1000)} s."}

      {:error, erro} ->
        {:error, "Não foi possível falar com o Jira (#{config.url}): #{Exception.message(erro)}"}
    end
  end

  # O Jira explica erros em "errorMessages" (lista) e "errors" (mapa campo => texto).
  defp mensagens(%{} = corpo) do
    lista = List.wrap(corpo["errorMessages"]) ++ Map.values(corpo["errors"] || %{})

    case lista do
      [] -> "HTTP 400."
      _ -> Enum.join(lista, " ")
    end
  end

  defp mensagens(_), do: "HTTP 400."
end
