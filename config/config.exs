import Config

# IMPORTANTE para servidores MCP via stdio:
# o stdout é o "fio" por onde passam as mensagens JSON-RPC.
# Qualquer outra coisa escrita no stdout (por exemplo, logs) se mistura
# com o JSON e confunde o cliente. Por isso mandamos os logs para o stderr.
config :logger, :default_handler, config: [type: :standard_error]

# Nível padrão de log. Pode ser trocado sem recompilar pela variável
# CLIENTES_MCP_LOG_LEVEL (veja config/runtime.exs e infra/.env.example).
config :logger, level: :info

# Padrões da aplicação. Os valores reais vêm das variáveis de ambiente,
# lidas em config/runtime.exs.
#   data_dir:      pasta dos dados, da trilha de auditoria e das exportações
#                  (nil = só em memória, usado nos testes)
#   dados_exemplo: cria os 3 clientes fictícios quando a pasta está vazia
#   controlador:   nome do controlador (LGPD), impresso nas exportações
config :clientes_mcp, data_dir: nil, dados_exemplo: true, controlador: nil

# Massa de dados (API do DataSeed).
#   dataseed_url:        endereço da API
#   dataseed_timeout_ms: tempo máximo por chamada; serviços gratuitos podem
#                        "dormir" e levar perto de 1 minuto na primeira chamada
#   max_registros:       limite por massa (o mesmo do DataSeed no ar)
#   dataseed_cliente:    quem faz as chamadas (os testes usam um falso)
config :clientes_mcp,
  dataseed_url: "https://dataseed.onrender.com",
  dataseed_timeout_ms: 90_000,
  max_registros: 200,
  dataseed_cliente: ClientesMcp.DataSeed.HTTP

# Jenkins (só leitura). Sem URL, usuário e token, as tools do Jenkins
# respondem "não configurado". Os valores vêm do infra/.env (runtime.exs);
# o token NUNCA deve ser escrito aqui.
#   jenkins_timeout_ms: tempo máximo por chamada
#   jenkins_cliente:    quem faz as chamadas (os testes usam um falso)
config :clientes_mcp,
  jenkins_url: nil,
  jenkins_usuario: nil,
  jenkins_token: nil,
  jenkins_timeout_ms: 15_000,
  jenkins_cliente: ClientesMcp.Jenkins.HTTP

# Jira Cloud (só leitura). Mesma ideia do Jenkins: sem URL, e-mail e token,
# as tools respondem "não configurado". O token NUNCA deve ser escrito aqui.
config :clientes_mcp,
  jira_url: nil,
  jira_email: nil,
  jira_token: nil,
  jira_timeout_ms: 15_000,
  jira_cliente: ClientesMcp.Jira.HTTP

if config_env() == :test do
  config :clientes_mcp,
    dataseed_cliente: ClientesMcp.DataSeed.Falso,
    jenkins_cliente: ClientesMcp.Jenkins.Falso,
    jira_cliente: ClientesMcp.Jira.Falso
end
