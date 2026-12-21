import Config

# Lido na hora em que o programa SOBE (inclusive dentro de uma release),
# ao contrário do config.exs, que é lido na compilação.
# Os valores vêm de variáveis de ambiente; veja infra/.env.example.

# --- Nível de log ---
niveis = ~w(debug info notice warning error)

case System.get_env("CLIENTES_MCP_LOG_LEVEL") do
  nil ->
    :ok

  nivel ->
    nivel = nivel |> String.trim() |> String.downcase()

    if nivel in niveis do
      config :logger, level: String.to_atom(nivel)
    else
      raise "CLIENTES_MCP_LOG_LEVEL inválido: #{inspect(nivel)}. Use um destes: #{Enum.join(niveis, ", ")}"
    end
end

# --- Dados (fora dos testes) ---
# Padrão: pasta de dados do usuário no sistema operacional
#   Windows: %LOCALAPPDATA%\clientes_mcp
#   Linux:   ~/.local/share/clientes_mcp
#   macOS:   ~/Library/Application Support/clientes_mcp
if config_env() != :test do
  data_dir =
    case System.get_env("CLIENTES_MCP_DATA_DIR") do
      dir when is_binary(dir) and dir != "" -> Path.expand(dir)
      _ -> :filename.basedir(:user_data, ~c"clientes_mcp") |> List.to_string()
    end

  config :clientes_mcp, data_dir: data_dir
end

case System.get_env("CLIENTES_MCP_DADOS_EXEMPLO") do
  nil ->
    :ok

  valor ->
    config :clientes_mcp, dados_exemplo: String.downcase(String.trim(valor)) in ~w(true 1 sim)
end

# --- Massa de dados (DataSeed) ---
case System.get_env("CLIENTES_MCP_DATASEED_URL") do
  url when is_binary(url) and url != "" ->
    url = String.trim(url)

    unless String.starts_with?(url, ["http://", "https://"]) do
      raise "CLIENTES_MCP_DATASEED_URL deve começar com http:// ou https://"
    end

    config :clientes_mcp, dataseed_url: String.trim_trailing(url, "/")

  _ ->
    :ok
end

# --- Jenkins (só leitura) ---
case System.get_env("CLIENTES_MCP_JENKINS_URL") do
  url when is_binary(url) and url != "" ->
    url = String.trim(url)

    unless String.starts_with?(url, ["http://", "https://"]) do
      raise "CLIENTES_MCP_JENKINS_URL deve começar com http:// ou https://"
    end

    config :clientes_mcp, jenkins_url: String.trim_trailing(url, "/")

  _ ->
    :ok
end

# --- Jira Cloud (só leitura) ---
case System.get_env("CLIENTES_MCP_JIRA_URL") do
  url when is_binary(url) and url != "" ->
    url = String.trim(url)

    unless String.starts_with?(url, ["http://", "https://"]) do
      raise "CLIENTES_MCP_JIRA_URL deve começar com https:// (ex.: https://seu-site.atlassian.net)"
    end

    config :clientes_mcp, jira_url: String.trim_trailing(url, "/")

  _ ->
    :ok
end

# Usuário e API token: crie o token no Jenkins em
# (seu usuário) > Security > API Token. Nunca coloque a senha aqui.
for {variavel, chave} <- [
      {"CLIENTES_MCP_JENKINS_USUARIO", :jenkins_usuario},
      {"CLIENTES_MCP_JENKINS_TOKEN", :jenkins_token},
      # Jira Cloud: e-mail da conta Atlassian + API token criado em
      # https://id.atlassian.com/manage-profile/security/api-tokens
      {"CLIENTES_MCP_JIRA_EMAIL", :jira_email},
      {"CLIENTES_MCP_JIRA_TOKEN", :jira_token}
    ] do
  case System.get_env(variavel) do
    valor when is_binary(valor) and valor != "" ->
      config :clientes_mcp, [{chave, String.trim(valor)}]

    _ ->
      :ok
  end
end

for {variavel, chave, minimo} <- [
      {"CLIENTES_MCP_JENKINS_TIMEOUT_MS", :jenkins_timeout_ms, 1_000},
      {"CLIENTES_MCP_JIRA_TIMEOUT_MS", :jira_timeout_ms, 1_000},
      {"CLIENTES_MCP_DATASEED_TIMEOUT_MS", :dataseed_timeout_ms, 1_000},
      {"CLIENTES_MCP_MAX_REGISTROS", :max_registros, 1}
    ] do
  case System.get_env(variavel) do
    valor when is_binary(valor) and valor != "" ->
      case Integer.parse(String.trim(valor)) do
        {n, ""} when n >= minimo -> config :clientes_mcp, [{chave, n}]
        _ -> raise "#{variavel} inválido: #{inspect(valor)}. Use um número inteiro >= #{minimo}."
      end

    _ ->
      :ok
  end
end

case System.get_env("CLIENTES_MCP_CONTROLADOR") do
  nome when is_binary(nome) and nome != "" -> config :clientes_mcp, controlador: nome
  _ -> :ok
end
