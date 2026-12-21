defmodule ClientesMcp.Triagem do
  @moduledoc """
  Triagem de testes que falharam: agrupa as falhas pela **causa** e diz se a
  causa é de **ambiente** (serviço fora do ar, DNS, timeout) ou de **produto**
  (uma asserção que falhou de verdade).

  Por que existe: um serviço parado derruba dezenas de testes de uma vez.
  Sem triagem, isso viraria dezenas de bugs falsos. Com triagem, vira uma
  causa só, classificada como ambiente.

  Tudo aqui são funções puras: recebem os casos de teste (como o JUnit do
  Jenkins devolve) e devolvem os grupos. Nenhuma chamada de rede.

  Cada grupo tem uma **impressão digital** (`mcp-` + 10 caracteres de um
  SHA-256 da causa). Ela vira rótulo no Jira e evita abrir a mesma issue
  duas vezes.
  """

  alias ClientesMcp.Segredos

  @max_exemplos 5
  @max_erro 500

  @typedoc "Um caso de teste como vem do relatório JUnit do Jenkins."
  @type caso :: %{optional(String.t()) => term()}

  @typedoc "Uma causa, com os testes que ela derrubou."
  @type grupo :: %{
          tipo: :ambiente | :produto,
          causa: String.t(),
          impressao_digital: String.t(),
          testes: pos_integer(),
          exemplos: [String.t()],
          local: String.t() | nil,
          erro_exemplo: String.t() | nil
        }

  @doc """
  Agrupa os casos que falharam. Devolve `{grupos, descartados}`:
  `descartados` conta as falhas "agregadoras" do runner, que só repetem as
  outras (ex.: `expected: <0> but was: <1>`).

  Os grupos vêm do maior para o menor.

      iex> casos = [
      ...>   %{"className" => "login", "name" => "a", "status" => "FAILED",
      ...>     "errorDetails" => "http call failed after 12 milliseconds for url: http://api:3000/login\\njava.net.UnknownHostException: api"},
      ...>   %{"className" => "login", "name" => "b", "status" => "FAILED",
      ...>     "errorDetails" => "http call failed after 3 milliseconds for url: http://api:3000/usuarios\\njava.net.UnknownHostException: api"},
      ...>   %{"className" => "login", "name" => "c", "status" => "PASSED"}
      ...> ]
      iex> {[grupo], 0} = ClientesMcp.Triagem.agrupar(casos)
      iex> {grupo.tipo, grupo.causa, grupo.testes}
      {:ambiente, "Host 'api' não encontrado (DNS): o serviço está parado ou fora da rede", 2}
  """
  @spec agrupar([caso()]) :: {[grupo()], non_neg_integer()}
  def agrupar(casos) do
    falhas = Enum.filter(casos, &(&1["status"] in ~w(FAILED REGRESSION)))
    {agregadoras, reais} = Enum.split_with(falhas, &agregadora?/1)

    # Se SÓ houver falha agregadora, ela é a única pista: fica.
    {reais, descartados} =
      if reais == [], do: {agregadoras, 0}, else: {reais, length(agregadoras)}

    grupos =
      reais
      |> Enum.group_by(&classificar(&1["errorDetails"]))
      |> Enum.map(fn {{tipo, causa, local}, casos_do_grupo} ->
        primeiro = hd(casos_do_grupo)

        %{
          tipo: tipo,
          causa: causa,
          impressao_digital: impressao_digital(tipo, causa, local),
          testes: length(casos_do_grupo),
          exemplos: casos_do_grupo |> Enum.map(&nome_do_teste/1) |> Enum.take(@max_exemplos),
          local: local,
          erro_exemplo: cortar(primeiro["errorDetails"])
        }
      end)
      |> Enum.sort_by(&{-&1.testes, &1.causa})

    {grupos, descartados}
  end

  @doc """
  Classifica uma mensagem de erro: `{tipo, causa_legivel, local}`.

      iex> ClientesMcp.Triagem.classificar("java.net.ConnectException: Connection refused to http://db:5432/x")
      {:ambiente, "Conexão recusada em 'db': o serviço não está aceitando conexões", nil}
      iex> ClientesMcp.Triagem.classificar("match failed: EQUALS\\n  $ | not equal\\n\\nclasspath:features/a.feature:94")
      {:produto, "match failed: EQUALS", "features/a.feature:94"}
      iex> ClientesMcp.Triagem.classificar("status code was: 503, expected: 200, response time: 120")
      {:ambiente, "Serviço indisponível (HTTP 503)", nil}
  """
  @spec classificar(String.t() | nil) :: {:ambiente | :produto, String.t(), String.t() | nil}
  def classificar(nil), do: {:produto, "Falha sem mensagem de erro", nil}

  def classificar(erro) do
    host = host(erro)

    cond do
      m = Regex.run(~r/UnknownHostException: ([\w.-]+)/, erro) ->
        {:ambiente,
         "Host '#{Enum.at(m, 1)}' não encontrado (DNS): o serviço está parado ou fora da rede",
         nil}

      Regex.match?(~r/ConnectException|Connection refused|ECONNREFUSED|econnrefused/, erro) ->
        {:ambiente, "Conexão recusada em '#{host || "?"}': o serviço não está aceitando conexões",
         nil}

      Regex.match?(~r/SocketTimeoutException|timed out|ETIMEDOUT|Read timeout/i, erro) ->
        {:ambiente, "Tempo esgotado falando com '#{host || "?"}'", nil}

      m = Regex.run(~r/status code was: (502|503|504)\b/, erro) ->
        {:ambiente, "Serviço indisponível (HTTP #{Enum.at(m, 1)})", nil}

      true ->
        {:produto, primeira_linha(erro), local(erro)}
    end
  end

  @doc """
  Monta a sugestão de issue para um grupo: tipo, resumo e descrição.

  `origem` traz o job, o número e o link do build.
  """
  @spec sugestao(grupo(), %{job: String.t(), build: term(), url: String.t() | nil}) :: map()
  def sugestao(%{tipo: :ambiente} = g, origem) do
    %{
      tipo_issue: "tarefa",
      resumo: cortar_resumo("#{origem.job} ##{origem.build}: #{g.causa}"),
      descricao:
        Enum.join(
          [
            "Falha de AMBIENTE detectada pela triagem do ClientesMcp (não é bug do produto).",
            "#{g.testes} teste(s) falharam pela mesma causa: #{g.causa}.",
            "Exemplos:\n" <> Enum.map_join(g.exemplos, "\n", &"- #{&1}"),
            "Erro:\n#{g.erro_exemplo}",
            "Build: #{origem.url || "#{origem.job} ##{origem.build}"}"
          ],
          "\n\n"
        ),
      impressao_digital: g.impressao_digital
    }
  end

  def sugestao(%{tipo: :produto} = g, origem) do
    teste = hd(g.exemplos)
    extra = if g.testes > 1, do: " (+#{g.testes - 1})", else: ""

    %{
      tipo_issue: "bug",
      resumo: cortar_resumo("#{origem.job}: falha em \"#{teste}\"#{extra}"),
      descricao:
        Enum.join(
          [
            "Falha de PRODUTO detectada pela triagem do ClientesMcp.",
            "Teste(s) afetado(s) (#{g.testes}):\n" <> Enum.map_join(g.exemplos, "\n", &"- #{&1}"),
            "Erro:\n#{g.erro_exemplo}",
            if(g.local, do: "Local: #{g.local}"),
            "Build: #{origem.url || "#{origem.job} ##{origem.build}"}"
          ]
          |> Enum.reject(&is_nil/1),
          "\n\n"
        ),
      impressao_digital: g.impressao_digital
    }
  end

  # --- Auxiliares ---

  # O runner JUnit do Karate falha "por tabela" quando qualquer cenário falha.
  defp agregadora?(caso),
    do: Regex.match?(~r/expected: <0> but was: <\d+>/, caso["errorDetails"] || "")

  defp nome_do_teste(%{"className" => classe, "name" => nome}) when is_binary(classe),
    do: "#{classe} › #{nome}"

  defp nome_do_teste(caso), do: caso["name"] || "?"

  defp host(erro) do
    case Regex.run(~r{https?://([\w.-]+)}, erro) do
      [_, host] -> host
      _ -> nil
    end
  end

  # Primeira linha com texto, sem números que mudam a cada execução.
  defp primeira_linha(erro) do
    erro
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.find("Falha sem mensagem de erro", &(&1 != ""))
    |> String.replace(~r/\d+(\.\d+)?\s*(ms|milliseconds|s|seconds)\b/, "N \\2")
    |> String.slice(0, 160)
  end

  defp local(erro) do
    case Regex.run(~r/classpath:([\w\/.-]+\.feature:\d+)/, erro) do
      [_, local] ->
        local

      _ ->
        case Regex.run(~r/\(([\w.-]+\.\w+:\d+)\)/, erro) do
          [_, local] -> local
          _ -> nil
        end
    end
  end

  defp impressao_digital(tipo, causa, local) do
    hash =
      :crypto.hash(:sha256, "#{tipo}|#{causa}|#{local}")
      |> Base.encode16(case: :lower)
      |> binary_part(0, 10)

    "mcp-" <> hash
  end

  defp cortar(nil), do: nil

  defp cortar(texto) do
    texto = Segredos.mascarar(texto)
    if String.length(texto) > @max_erro, do: String.slice(texto, 0, @max_erro) <> "…", else: texto
  end

  defp cortar_resumo(texto),
    do: if(String.length(texto) > 250, do: String.slice(texto, 0, 250) <> "…", else: texto)
end
