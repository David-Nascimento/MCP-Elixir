defmodule ClientesMcp.Exportacao do
  @moduledoc """
  Acesso e portabilidade dos dados do titular (LGPD, Art. 18, II e V).

  Gera um arquivo JSON **local**, na subpasta `exportacoes/` da pasta de
  dados, com TODOS os dados do cliente, sem máscara. A tool que usa este
  módulo devolve à IA apenas o caminho do arquivo: os dados completos não
  passam pelo modelo. Quem entrega o arquivo ao titular é uma pessoa, por um
  canal seguro.
  """

  @doc "Gera o arquivo de exportação e devolve `{:ok, caminho}`."
  @spec exportar(Path.t() | nil, map(), String.t()) :: {:ok, Path.t()} | {:error, String.t()}
  def exportar(nil, _cliente, _agora),
    do: {:error, "A exportação exige uma pasta de dados (CLIENTES_MCP_DATA_DIR)."}

  def exportar(dir, cliente, agora) do
    pasta = Path.join(dir, "exportacoes")
    carimbo = String.replace(agora, ~r/[^0-9]/, "")
    caminho = Path.join(pasta, "cliente_#{cliente.id}_#{carimbo}.json")

    documento = %{
      formato: "clientes_mcp/exportacao-titular/v1",
      gerado_em: agora,
      fundamento: "LGPD, Art. 18, II (acesso) e V (portabilidade)",
      controlador: Application.get_env(:clientes_mcp, :controlador) || "Não informado",
      titular: cliente
    }

    with :ok <- File.mkdir_p(pasta),
         :ok <- File.write(caminho, Jason.encode_to_iodata!(documento, pretty: true)) do
      {:ok, Path.expand(caminho)}
    else
      {:error, motivo} -> {:error, "Não foi possível gerar a exportação: #{inspect(motivo)}"}
    end
  end
end
