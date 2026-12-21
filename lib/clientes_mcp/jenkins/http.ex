defmodule ClientesMcp.Jenkins.HTTP do
  @moduledoc """
  Cliente HTTP real do Jenkins, feito com `Req`.

    * Login por **usuário + API token** (HTTP Basic). O Jenkins aceita o token
      no lugar da senha, e ele pode ser revogado sem trocar a senha.
    * O token só é usado no cabeçalho da requisição: nunca aparece em
      mensagens de erro, logs ou respostas para a IA.
    * Erros viram mensagens em português, prontas para a IA mostrar.
  """

  @behaviour ClientesMcp.Jenkins.Cliente

  @impl true
  def get_json(config, caminho, params), do: get(config, caminho, params)

  @impl true
  def get_texto(config, caminho) do
    case get(config, caminho, []) do
      {:ok, texto} when is_binary(texto) -> {:ok, texto}
      {:ok, _outro} -> {:error, "O Jenkins devolveu o log num formato inesperado."}
      erro -> erro
    end
  end

  defp get(config, caminho, params) do
    requisicao =
      Req.new(
        base_url: config.url,
        auth: {:basic, "#{config.usuario}:#{config.token}"},
        receive_timeout: config.timeout_ms,
        retry: :transient,
        max_retries: 1,
        headers: [{"user-agent", "clientes_mcp/0.1"}]
      )

    case Req.get(requisicao, url: caminho, params: params) do
      {:ok, %Req.Response{status: 200, body: corpo}} ->
        {:ok, corpo}

      {:ok, %Req.Response{status: status}} when status in [401, 403] ->
        {:error,
         "O Jenkins recusou o login (HTTP #{status}). Confira CLIENTES_MCP_JENKINS_USUARIO " <>
           "e CLIENTES_MCP_JENKINS_TOKEN no infra/.env."}

      {:ok, %Req.Response{status: 404}} ->
        {:error, :nao_encontrado}

      {:ok, %Req.Response{status: status}} ->
        {:error, "O Jenkins respondeu com HTTP #{status}."}

      {:error, %Req.TransportError{reason: :econnrefused}} ->
        {:error,
         "Nada respondendo em #{config.url}. O Jenkins está rodando? " <>
           "(no devops-observability-stack: docker compose up -d jenkins)"}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, "O Jenkins não respondeu em #{div(config.timeout_ms, 1000)} s."}

      {:error, erro} ->
        {:error,
         "Não foi possível falar com o Jenkins (#{config.url}): #{Exception.message(erro)}"}
    end
  end
end
