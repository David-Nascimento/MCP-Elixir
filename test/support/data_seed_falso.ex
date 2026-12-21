defmodule ClientesMcp.DataSeed.Falso do
  @moduledoc """
  DataSeed falso para os testes: responde na hora, sem internet.

  Cada teste controla o comportamento pelo dicionário do processo:

      Process.put(:dataseed_falso, :fora_do_ar)  # toda chamada falha
      Process.put(:dataseed_falso, :recusa)      # /generate devolve erro 400

  Os parâmetros da última chamada a /generate ficam em
  `Process.get(:dataseed_falso_params)`, para o teste conferir o que foi enviado.

  Como o DataSeed real, a mesma seed gera exatamente os mesmos registros.
  """

  @behaviour ClientesMcp.DataSeed

  @impl true
  def saude(_config) do
    responder(fn -> {:ok, %{"status" => "ok", "time" => "2026-12-21T12:00:00Z"}} end)
  end

  @impl true
  def metadados(_config) do
    responder(fn ->
      {:ok,
       %{
         "nome" => "DataSeed",
         "status" => "ok",
         "segments" => ClientesMcp.DataSeed.segmentos(),
         "max_count" => 100,
         "params" => %{
           "segment" => Enum.join(ClientesMcp.DataSeed.segmentos(), "|"),
           "count" => "1..100",
           "format" => "json|csv",
           "mode" => "simple|advanced",
           "seed" => "opcional (reprodutibilidade)"
         }
       }}
    end)
  end

  @impl true
  def gerar(_config, params) do
    Process.put(:dataseed_falso_params, params)

    responder(fn ->
      if Process.get(:dataseed_falso) == :recusa do
        {:error, "O DataSeed recusou o pedido (HTTP 400): Locale \"xx\" não é suportado."}
      else
        # :corta imita o DataSeed real, que corta em silêncio acima do limite.
        quantidade =
          if Process.get(:dataseed_falso) == :corta,
            do: min(Keyword.fetch!(params, :count), 2),
            else: Keyword.fetch!(params, :count)

        seed = Keyword.fetch!(params, :seed)
        registros = for i <- 1..quantidade, do: registro(params[:segment], seed, i)

        case params[:format] do
          "csv" -> {:ok, csv(registros)}
          _ -> {:ok, %{"count" => quantidade, "segment" => params[:segment], "data" => registros}}
        end
      end
    end)
  end

  defp responder(fun) do
    case Process.get(:dataseed_falso) do
      :fora_do_ar -> {:error, "Não foi possível falar com o DataSeed (falso): econnrefused"}
      _ -> fun.()
    end
  end

  defp registro(segmento, seed, i) do
    %{
      "id" => "#{segmento}-#{seed}-#{i}",
      "nome" => "Pessoa Fictícia #{seed}-#{i}",
      "cpf" => "529.982.247-25",
      "endereco" => %{"cidade" => "Pacatuba", "uf" => "CE", "cep" => "61800-000"}
    }
  end

  defp csv(registros) do
    linhas = Enum.map(registros, fn r -> Enum.join([r["id"], r["nome"], r["cpf"]], ",") end)
    Enum.join(["id,nome,cpf" | linhas], "\n") <> "\n"
  end
end
