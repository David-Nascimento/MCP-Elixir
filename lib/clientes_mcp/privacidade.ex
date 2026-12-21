defmodule ClientesMcp.Privacidade do
  @moduledoc """
  Proteção de dados pessoais (LGPD): mascaramento, validação de CPF e a
  "visão pública" de um cliente, que é a ÚNICA forma em que os dados saem
  do servidor para o cliente MCP (e, portanto, para o modelo de IA).

  Princípio da necessidade (LGPD, Art. 6º, III): a IA recebe só o mínimo
  para fazer o trabalho. E-mail e CPF completos nunca saem pelas tools; o
  titular pode obter os dados completos pela exportação local
  (`ClientesMcp.Exportacao`), que grava um arquivo no computador e não passa
  pela IA.
  """

  @doc """
  Mascara um e-mail: mostra só o começo do usuário e esconde o domínio.

  O domínio também é escondido porque pode identificar a pessoa (o domínio
  de uma empresa pequena, por exemplo). Pelo princípio da necessidade, a IA
  não precisa dele para nada.

      iex> ClientesMcp.Privacidade.mascarar_email("joao@empresa-pequena.com.br")
      "jo***@***"

      iex> ClientesMcp.Privacidade.mascarar_email("a@x.com")
      "a***@***"

      iex> ClientesMcp.Privacidade.mascarar_email(nil)
      nil
  """
  @spec mascarar_email(String.t() | nil) :: String.t() | nil
  def mascarar_email(nil), do: nil

  def mascarar_email(email) do
    case String.split(email, "@", parts: 2) do
      [usuario, _dominio] ->
        visivel = if String.length(usuario) > 2, do: 2, else: 1
        String.slice(usuario, 0, visivel) <> "***@***"

      _ ->
        "***"
    end
  end

  @doc """
  Mascara um CPF no padrão usado pelo governo (mostra só os dígitos do meio).

      iex> ClientesMcp.Privacidade.mascarar_cpf("52998224725")
      "***.982.247-**"

      iex> ClientesMcp.Privacidade.mascarar_cpf(nil)
      nil
  """
  @spec mascarar_cpf(String.t() | nil) :: String.t() | nil
  def mascarar_cpf(nil), do: nil

  def mascarar_cpf(
        <<_::binary-size(3), meio1::binary-size(3), meio2::binary-size(3), _::binary-size(2)>>
      ),
      do: "***.#{meio1}.#{meio2}-**"

  def mascarar_cpf(_), do: "***"

  @doc """
  Normaliza e valida um CPF (dígitos verificadores). Aceita com ou sem pontuação.

      iex> ClientesMcp.Privacidade.validar_cpf("529.982.247-25")
      {:ok, "52998224725"}

      iex> ClientesMcp.Privacidade.validar_cpf("111.111.111-11")
      {:error, "CPF inválido."}
  """
  @spec validar_cpf(term()) :: {:ok, String.t()} | {:error, String.t()}
  def validar_cpf(cpf) when is_binary(cpf) do
    digitos = String.replace(cpf, ~r/[.\-\s]/, "")

    with true <- String.match?(digitos, ~r/^\d{11}$/),
         false <- digitos == String.duplicate(String.first(digitos), 11),
         numeros = digitos |> String.graphemes() |> Enum.map(&String.to_integer/1),
         true <- digito_ok?(numeros, 9),
         true <- digito_ok?(numeros, 10) do
      {:ok, digitos}
    else
      _ -> {:error, "CPF inválido."}
    end
  end

  def validar_cpf(_), do: {:error, "CPF inválido."}

  # Confere o dígito verificador na posição `pos` (9 = 1º, 10 = 2º).
  defp digito_ok?(numeros, pos) do
    soma =
      numeros
      |> Enum.take(pos)
      |> Enum.with_index()
      |> Enum.reduce(0, fn {n, i}, acc -> acc + n * (pos + 1 - i) end)

    resto = rem(soma * 10, 11)
    esperado = if resto == 10, do: 0, else: resto
    Enum.at(numeros, pos) == esperado
  end

  @doc """
  Visão pública de um cliente: o que pode ser enviado ao cliente MCP.
  Dados identificadores aparecem mascarados.
  """
  @spec publico(map()) :: map()
  def publico(cliente) do
    %{
      id: cliente.id,
      name: cliente.name,
      email: mascarar_email(cliente.email),
      cpf: mascarar_cpf(cliente.cpf),
      anonimizado: cliente.anonimizado,
      consentimento: Map.take(cliente.consentimento || %{}, [:base_legal, :finalidade])
    }
  end
end
