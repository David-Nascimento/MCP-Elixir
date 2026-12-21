defmodule ClientesMcp.Segredos do
  @moduledoc """
  Mascara valores que parecem segredo em textos que vão para a IA
  (logs do Jenkins, descrições e comentários do Jira).

  É uma rede de segurança, não uma garantia: pega os formatos comuns
  (`token=...`, `password: ...`, `Authorization: ...`, tokens JWT e senhas
  de massa de teste como `Senha@abc123`).
  """

  @doc """
  Mascara valores que parecem segredo.

      iex> ClientesMcp.Segredos.mascarar("export API_TOKEN=abc123 && rodar")
      "export API_TOKEN=*** && rodar"
      iex> ClientesMcp.Segredos.mascarar("Authorization: Bearer xyz")
      "Authorization: ***"
      iex> ClientesMcp.Segredos.mascarar("12 scenarios (12 passed)")
      "12 scenarios (12 passed)"
      iex> ClientesMcp.Segredos.mascarar("token: eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc-_x")
      "token: ***jwt***"
      iex> ClientesMcp.Segredos.mascarar("veio <eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc>")
      "veio <***jwt***>"
      iex> ClientesMcp.Segredos.mascarar("  'Senha@dbe868'")
      "  '***'"
  """
  @spec mascarar(String.t()) :: String.t()
  def mascarar(texto) do
    texto
    # Tokens JWT (três partes em Base64 separadas por ponto, começando com eyJ).
    |> then(&Regex.replace(~r/eyJ[\w-]{5,}\.[\w-]{5,}\.[\w-]*/, &1, "***jwt***"))
    # Valores que começam com "Senha@"/"Password!"... (formato comum em massas de teste).
    |> then(&Regex.replace(~r/\b(?:senha|password|passwd)[@#!$%&*][^\s'"]*/i, &1, "***"))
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
