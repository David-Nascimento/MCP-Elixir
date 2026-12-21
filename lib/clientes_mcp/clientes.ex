defmodule ClientesMcp.Clientes do
  @moduledoc """
  Regras de negócio dos clientes: funções puras, sem nada de MCP.

  Todas as funções recebem a lista de clientes e devolvem um resultado novo
  (Elixir não altera dados no lugar: dados são imutáveis). Quem guarda a lista
  "atual" é o estado do `ClientesMcp.Server`.

  ## Modelo de um cliente

      %{
        id: 1,
        name: "João Silva",
        email: "joao@email.com",
        cpf: "52998224725" | nil,          # opcional
        anonimizado: false,
        consentimento: %{base_legal: "consentimento", finalidade: "...", em: "2026-..."},
        criado_em: "2026-...", atualizado_em: "2026-..."
      }

  ## Sanitização

  Tudo o que chega de fora passa por `sanitizar/1`: UTF-8 válido, sem
  caracteres de controle e invisíveis, espaços normalizados e limites de
  tamanho (veja `limites/0`). Há também um teto de quantidade de clientes.

  ## LGPD

  Cadastro só com consentimento (Art. 7º, I), com base legal e finalidade
  registradas (Art. 6º, I e Art. 8º). Correção, anonimização e eliminação
  atendem aos direitos do titular (Art. 18, III, IV e VI).
  """

  alias ClientesMcp.Privacidade

  @type cliente :: map()

  @max_nome 100
  @max_email 254
  @max_busca 100
  @max_clientes 1_000

  @finalidade "Gestão do cadastro de clientes e atendimento."
  @email_regex ~r/^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$/

  @doc "Limites aplicados às entradas."
  @spec limites() :: map()
  def limites,
    do: %{nome: @max_nome, email: @max_email, busca: @max_busca, clientes: @max_clientes}

  @doc "Finalidade declarada do tratamento (Art. 6º, I)."
  @spec finalidade() :: String.t()
  def finalidade, do: @finalidade

  @doc "Clientes iniciais de exemplo (dados fictícios; o CPF é um número de teste válido)."
  @spec iniciais() :: [cliente()]
  def iniciais do
    agora = "2026-01-01T00:00:00Z"

    [
      {1, "João Silva", "joao@email.com", "52998224725"},
      {2, "Maria Sousa", "maria@email.com", nil},
      {3, "Pedro Santos", "pedro@email.com", nil}
    ]
    |> Enum.map(fn {id, nome, email, cpf} ->
      %{
        id: id,
        name: nome,
        email: email,
        cpf: cpf,
        anonimizado: false,
        consentimento: %{base_legal: "consentimento", finalidade: @finalidade, em: agora},
        criado_em: agora,
        atualizado_em: agora
      }
    end)
  end

  @doc """
  Limpa um texto vindo de fora. Devolve `{:ok, texto_limpo}` ou `{:error, motivo}`.

      iex> ClientesMcp.Clientes.sanitizar("  Ana \\t\\n  Lima\\u0000 ")
      {:ok, "Ana Lima"}

      iex> ClientesMcp.Clientes.sanitizar(<<0xFF>>)
      {:error, "Texto com codificação inválida (esperado UTF-8)."}
  """
  @spec sanitizar(term()) :: {:ok, String.t()} | {:error, String.t()}
  def sanitizar(texto) when is_binary(texto) do
    if String.valid?(texto) do
      limpo =
        texto
        # \p{Cc}: controle (\n, \t, \0...); \p{Cf}: formatação invisível (\u200B...)
        |> String.replace(~r/[\p{Cc}\p{Cf}]+/u, " ")
        |> String.split()
        |> Enum.join(" ")

      {:ok, limpo}
    else
      {:error, "Texto com codificação inválida (esperado UTF-8)."}
    end
  end

  def sanitizar(_), do: {:error, "Era esperado um texto."}

  @doc """
  Busca um cliente pelo id.

      iex> ClientesMcp.Clientes.buscar(ClientesMcp.Clientes.iniciais(), 2).name
      "Maria Sousa"
  """
  @spec buscar([cliente()], integer()) :: cliente() | nil
  def buscar(clientes, id) when is_integer(id), do: Enum.find(clientes, &(&1.id == id))
  def buscar(_clientes, _id), do: nil

  @doc """
  Pesquisa por parte do nome, sem diferenciar maiúsculas/minúsculas.

  A busca **não** olha o e-mail de propósito: como o resultado vai para a IA,
  buscar por e-mail permitiria descobrir domínios e endereços por tentativa
  ("gmail", "empresa"...), mesmo com o e-mail mascarado na resposta.

      iex> {:ok, achados} = ClientesMcp.Clientes.pesquisar(ClientesMcp.Clientes.iniciais(), "SOUSA")
      iex> length(achados)
      1
  """
  @spec pesquisar([cliente()], term()) :: {:ok, [cliente()]} | {:error, String.t()}
  def pesquisar(clientes, termo) do
    with {:ok, termo} <- sanitizar(termo),
         :ok <- validar_tamanho(termo, "O texto de busca", 1, @max_busca) do
      termo = String.downcase(termo)

      {:ok, Enum.filter(clientes, &contem?(&1.name, termo))}
    end
  end

  defp contem?(nil, _termo), do: false
  defp contem?(texto, termo), do: String.contains?(String.downcase(texto), termo)

  @doc """
  Cadastra um cliente. Exige consentimento explícito (`consentimento: true`).

  `dados` aceita as chaves (texto): `"name"`, `"email"`, `"cpf"` (opcional)
  e `"consentimento"`. `agora` é a data/hora ISO 8601 do registro.

  `id` é o id a usar. Quem guarda a lista passa um contador que nunca
  volta atrás, para que o id de um titular eliminado nunca seja reutilizado
  (a trilha de auditoria continua inequívoca). Sem `id`, usa o maior + 1.

  Devolve `{:ok, cliente_novo, lista_atualizada}` ou `{:error, motivo}`.
  """
  @spec adicionar([cliente()], map(), String.t(), pos_integer() | nil) ::
          {:ok, cliente(), [cliente()]} | {:error, String.t()}
  def adicionar(clientes, dados, agora, id \\ nil) do
    with :ok <- validar_capacidade(clientes),
         :ok <- validar_consentimento(dados["consentimento"]),
         {:ok, nome} <- validar_nome(dados["name"]),
         {:ok, email} <- validar_email(dados["email"]),
         :ok <- validar_unico(clientes, email, nil),
         {:ok, cpf} <- validar_cpf_opcional(dados["cpf"]),
         :ok <- validar_cpf_unico(clientes, cpf) do
      cliente = %{
        id: id || proximo_id(clientes),
        name: nome,
        email: email,
        cpf: cpf,
        anonimizado: false,
        consentimento: %{base_legal: "consentimento", finalidade: @finalidade, em: agora},
        criado_em: agora,
        atualizado_em: agora
      }

      {:ok, cliente, clientes ++ [cliente]}
    end
  end

  @doc """
  Corrige nome e/ou e-mail de um cliente (Art. 18, III).
  `campos` aceita `"name"` e `"email"`; ao menos um deve vir.
  """
  @spec atualizar([cliente()], integer(), map(), String.t()) ::
          {:ok, cliente(), [cliente()]} | {:error, String.t()}
  def atualizar(clientes, id, campos, agora) do
    with {:ok, cliente} <- encontrar_ativo(clientes, id),
         :ok <- exigir_algum(campos, ["name", "email"]),
         {:ok, nome} <- opcional(campos, "name", cliente.name, &validar_nome/1),
         {:ok, email} <- opcional(campos, "email", cliente.email, &validar_email/1),
         :ok <- validar_unico(clientes, email, id) do
      novo = %{cliente | name: nome, email: email, atualizado_em: agora}
      {:ok, novo, substituir(clientes, novo)}
    end
  end

  @doc """
  Anonimiza um cliente (Art. 18, IV): remove nome, e-mail e CPF de forma
  irreversível, mantendo só o id e as datas (útil para estatísticas).
  """
  @spec anonimizar([cliente()], integer(), String.t()) ::
          {:ok, cliente(), [cliente()]} | {:error, String.t()}
  def anonimizar(clientes, id, agora) do
    with {:ok, cliente} <- encontrar_ativo(clientes, id) do
      novo = %{
        cliente
        | name: "Titular anonimizado ##{id}",
          email: nil,
          cpf: nil,
          anonimizado: true,
          atualizado_em: agora
      }

      {:ok, novo, substituir(clientes, novo)}
    end
  end

  @doc "Elimina um cliente (Art. 18, VI; também usado na revogação do consentimento, Art. 18, IX)."
  @spec remover([cliente()], integer()) :: {:ok, [cliente()]} | {:error, String.t()}
  def remover(clientes, id) do
    case buscar(clientes, id) do
      nil -> {:error, nao_encontrado(id)}
      _ -> {:ok, Enum.reject(clientes, &(&1.id == id))}
    end
  end

  # --- Validações ---

  defp validar_capacidade(clientes) when length(clientes) >= @max_clientes,
    do: {:error, "Limite de #{@max_clientes} clientes atingido."}

  defp validar_capacidade(_clientes), do: :ok

  defp validar_consentimento(true), do: :ok

  defp validar_consentimento(_),
    do:
      {:error,
       "Cadastro exige consentimento explícito do titular (consentimento: true). LGPD, Art. 7º, I e Art. 8º."}

  defp validar_nome(nome) do
    with {:ok, nome} <- sanitizar(nome),
         :ok <- validar_tamanho(nome, "O nome", 1, @max_nome),
         do: {:ok, nome}
  end

  defp validar_email(email) do
    with {:ok, email} <- sanitizar(email),
         email = String.downcase(email),
         :ok <- validar_tamanho(email, "O e-mail", 3, @max_email) do
      if Regex.match?(@email_regex, email),
        do: {:ok, email},
        else: {:error, "E-mail inválido: #{Privacidade.mascarar_email(email)}"}
    end
  end

  defp validar_cpf_opcional(nil), do: {:ok, nil}
  defp validar_cpf_opcional(""), do: {:ok, nil}
  defp validar_cpf_opcional(cpf), do: Privacidade.validar_cpf(cpf)

  defp validar_cpf_unico(_clientes, nil), do: :ok

  defp validar_cpf_unico(clientes, cpf) do
    if Enum.any?(clientes, &(&1.cpf == cpf)),
      do: {:error, "Já existe um cliente com este CPF."},
      else: :ok
  end

  defp validar_tamanho("", campo, _min, _max), do: {:error, "#{campo} não pode ser vazio."}

  defp validar_tamanho(texto, campo, min, max) do
    tamanho = String.length(texto)

    cond do
      tamanho < min -> {:error, "#{campo} deve ter pelo menos #{min} caracteres."}
      tamanho > max -> {:error, "#{campo} deve ter no máximo #{max} caracteres."}
      true -> :ok
    end
  end

  # Mensagens de erro não repetem o e-mail completo (ele poderia ir para a IA).
  defp validar_unico(clientes, email, id_ignorado) do
    if Enum.any?(clientes, &(&1.email == email and &1.id != id_ignorado)),
      do: {:error, "Já existe um cliente com este e-mail."},
      else: :ok
  end

  defp encontrar_ativo(clientes, id) do
    case buscar(clientes, id) do
      nil -> {:error, nao_encontrado(id)}
      %{anonimizado: true} -> {:error, "O cliente #{id} foi anonimizado e não pode ser alterado."}
      cliente -> {:ok, cliente}
    end
  end

  defp exigir_algum(campos, chaves) do
    if Enum.any?(chaves, &Map.has_key?(campos, &1)),
      do: :ok,
      else: {:error, "Informe ao menos um destes campos: #{Enum.join(chaves, ", ")}."}
  end

  defp opcional(campos, chave, atual, validar) do
    case Map.fetch(campos, chave) do
      {:ok, valor} -> validar.(valor)
      :error -> {:ok, atual}
    end
  end

  defp substituir(clientes, novo),
    do: Enum.map(clientes, fn c -> if c.id == novo.id, do: novo, else: c end)

  defp nao_encontrado(id), do: "Cliente com id #{id} não encontrado."

  @doc "Maior id + 1 (ou 1 para lista vazia)."
  @spec proximo_id([cliente()]) :: pos_integer()
  def proximo_id([]), do: 1
  def proximo_id(clientes), do: clientes |> Enum.map(& &1.id) |> Enum.max() |> Kernel.+(1)
end
