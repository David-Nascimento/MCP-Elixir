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

case System.get_env("CLIENTES_MCP_CONTROLADOR") do
  nome when is_binary(nome) and nome != "" -> config :clientes_mcp, controlador: nome
  _ -> :ok
end
