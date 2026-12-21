defmodule ClientesMcp.Auditoria do
  @moduledoc """
  Trilha de auditoria das operações de tratamento (LGPD, Art. 37: o
  controlador deve manter registro das operações).

  Cada operação vira uma linha JSON em `auditoria.jsonl`, na pasta de dados:

      {"em":"2026-12-20T14:00:00Z","operacao":"add_client","cliente_id":4,"resultado":"ok"}

  **Nenhum dado pessoal vai para a trilha**: só a data, a operação, o id do
  cliente e se deu certo. Assim o próprio registro não vira um novo risco.

  O registro nunca derruba o servidor: se não conseguir gravar, avisa no
  log (stderr) e segue.
  """

  require Logger

  @arquivo "auditoria.jsonl"

  @doc "Registra uma operação. Sem pasta de dados (`nil`), não faz nada."
  @spec registrar(Path.t() | nil, String.t(), integer() | nil, :ok | :erro, String.t()) :: :ok
  def registrar(dir, operacao, cliente_id, resultado, agora)

  def registrar(nil, _operacao, _cliente_id, _resultado, _agora), do: :ok

  def registrar(dir, operacao, cliente_id, resultado, agora) do
    linha =
      Jason.encode!(%{
        em: agora,
        operacao: operacao,
        cliente_id: cliente_id,
        resultado: Atom.to_string(resultado)
      })

    with :ok <- File.mkdir_p(dir),
         :ok <- File.write(Path.join(dir, @arquivo), [linha, "\n"], [:append]) do
      :ok
    else
      {:error, motivo} ->
        Logger.warning("Auditoria: não foi possível gravar (#{inspect(motivo)})")
        :ok
    end
  end

  @doc "Lê a trilha inteira (útil em testes e para atender a ANPD)."
  @spec ler(Path.t()) :: [map()]
  def ler(dir) do
    case File.read(Path.join(dir, @arquivo)) do
      {:ok, conteudo} -> conteudo |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)
      {:error, _} -> []
    end
  end
end
