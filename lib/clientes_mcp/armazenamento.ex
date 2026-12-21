defmodule ClientesMcp.Armazenamento do
  @moduledoc """
  Persistência local dos clientes em um arquivo JSON (`clientes.json`) dentro
  da pasta de dados (`CLIENTES_MCP_DATA_DIR`).

    * A gravação é **atômica**: escreve num arquivo temporário e depois o
      renomeia. Se o programa cair no meio, o arquivo antigo continua inteiro.
    * Os dados ficam **só no seu computador**. Para proteção em repouso
      (LGPD, Art. 46), use uma pasta em disco criptografado (BitLocker no
      Windows, FileVault no macOS, LUKS no Linux).
  """

  @arquivo "clientes.json"
  @versao 1

  @type dados :: %{clientes: [map()], proximo_id: pos_integer()}

  @doc "Carrega os dados. Devolve `{:ok, dados}`, `:vazio` (sem arquivo) ou `{:error, motivo}`."
  @spec carregar(Path.t()) :: {:ok, dados()} | :vazio | {:error, String.t()}
  def carregar(dir) do
    caminho = Path.join(dir, @arquivo)

    with {:ok, conteudo} <- File.read(caminho),
         {:ok, %{"versao" => @versao, "clientes" => lista} = json} <- Jason.decode(conteudo) do
      clientes = Enum.map(lista, &de_json/1)
      {:ok, %{clientes: clientes, proximo_id: json["proximo_id"] || 1}}
    else
      {:error, :enoent} -> :vazio
      {:error, motivo} -> {:error, "Não foi possível ler #{caminho}: #{inspect(motivo)}"}
      {:ok, _outro} -> {:error, "Formato desconhecido em #{caminho}."}
    end
  end

  @doc "Grava os dados de forma atômica."
  @spec salvar(Path.t(), dados()) :: :ok | {:error, String.t()}
  def salvar(dir, %{clientes: clientes, proximo_id: proximo_id}) do
    caminho = Path.join(dir, @arquivo)
    temporario = caminho <> ".tmp"

    json =
      Jason.encode_to_iodata!(
        %{versao: @versao, proximo_id: proximo_id, clientes: clientes},
        pretty: true
      )

    with :ok <- File.mkdir_p(dir),
         :ok <- File.write(temporario, json),
         :ok <- File.rename(temporario, caminho) do
      :ok
    else
      {:error, motivo} -> {:error, "Não foi possível gravar #{caminho}: #{inspect(motivo)}"}
    end
  end

  # Converte as chaves do JSON (texto) para os átomos que o código usa.
  # A lista de chaves é fixa: nunca criamos átomos a partir de dados externos.
  defp de_json(c) do
    %{
      id: c["id"],
      name: c["name"],
      email: c["email"],
      cpf: c["cpf"],
      anonimizado: c["anonimizado"] == true,
      consentimento: %{
        base_legal: get_in(c, ["consentimento", "base_legal"]),
        finalidade: get_in(c, ["consentimento", "finalidade"]),
        em: get_in(c, ["consentimento", "em"])
      },
      criado_em: c["criado_em"],
      atualizado_em: c["atualizado_em"]
    }
  end
end
