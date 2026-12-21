defmodule ClientesMcp.Segredos do
  @moduledoc """
  Mascara valores que parecem segredo em textos que vão para a IA
  (logs do Jenkins, descrições e comentários do Jira).

  É uma rede de segurança, não uma garantia: pega os formatos comuns
  (`token=...`, `password: ...`, `Authorization: ...`).
  """

  @doc """
  Mascara valores que parecem segredo.

      iex> ClientesMcp.Segredos.mascarar("export API_TOKEN=abc123 && rodar")
      "export API_TOKEN=*** && rodar"
      iex> ClientesMcp.Segredos.mascarar("Authorization: Bearer xyz")
      "Authorization: ***"
      iex> ClientesMcp.Segredos.mascarar("12 scenarios (12 passed)")
      "12 scenarios (12 passed)"
  """
  @spec mascarar(String.t()) :: String.t()
  def mascarar(texto) do
    texto
    |> then(&Regex.replace(~r/(authorization\s*[:=]\s*)(bearer\s+|basic\s+)?\S+/i, &1, "\\1***"))
    |> then(
      &Regex.replace(
        ~r/([A-Za-z_]*(?:password|passwd|senha|token|secret|api[_-]?key)[A-Za-z_]*\s*[:=]\s*)(?!\*\*\*)\S+/i,
        &1,
        "\\1***"
      )
    )
  end
end
