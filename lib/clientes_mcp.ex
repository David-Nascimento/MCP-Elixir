defmodule ClientesMcp do
  @moduledoc """
  Servidor MCP (Model Context Protocol) de exemplo, em Elixir, via stdio,
  com proteção de dados pessoais segundo a LGPD.

  Organização em camadas:

    * `ClientesMcp.Stdio` — ponto de entrada: liga o servidor ao stdin/stdout
      e o coloca sob o `ClientesMcp.Supervisor`.
    * `ClientesMcp.Server` — handler MCP: tools, resources e prompts.
    * `ClientesMcp.Clientes` — regras de negócio (funções puras, sem MCP).
    * `ClientesMcp.Privacidade` — máscaras, CPF e a visão pública dos dados.
    * `ClientesMcp.Armazenamento`, `ClientesMcp.Auditoria` e
      `ClientesMcp.Exportacao` — persistência local, trilha de auditoria e
      exportação para o titular.

  Para subir o servidor:

      mix clientes_mcp.server

  Veja `docs/LGPD.md` para o mapa entre a LGPD e o código.
  """
end
