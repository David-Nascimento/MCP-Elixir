defmodule ClientesMcp.Jenkins.Falso do
  @moduledoc """
  Jenkins de mentira para os testes: responde como a API REST do Jenkins,
  sem rede.

  Controle pelo dicionário do processo do teste:

      Process.put(:jenkins_falso, :fora_do_ar)      # nada respondendo
      Process.put(:jenkins_falso, :login_recusado)  # usuário/token errados
      Process.put(:jenkins_falso_log, "texto")      # log do build
      Process.put(:jenkins_falso_casos, [casos])    # casos do relatório JUnit

  A última chamada fica em `Process.get(:jenkins_falso_chamada)`.

  Jobs: `karate-api-tests` (sucesso, #12), `ruby-e2e-tests` (instável, #7,
  2 testes falharam) e `esteira-qa` (nunca rodou).
  """

  @behaviour ClientesMcp.Jenkins.Cliente

  @inicio 1_766_000_000_000

  @impl true
  def get_json(_config, caminho, params) do
    Process.put(:jenkins_falso_chamada, {caminho, params})

    case Process.get(:jenkins_falso) do
      :fora_do_ar -> {:error, "Nada respondendo em http://localhost:8080."}
      :login_recusado -> {:error, "O Jenkins recusou o login (HTTP 401)."}
      _ -> responder(caminho)
    end
  end

  @impl true
  def get_texto(_config, caminho) do
    Process.put(:jenkins_falso_chamada, {caminho, []})

    case caminho do
      "/job/ruby-e2e-tests/" <> _ -> {:ok, Process.get(:jenkins_falso_log, "linha 1\nlinha 2\n")}
      _ -> {:error, :nao_encontrado}
    end
  end

  defp responder("/api/json") do
    {:ok,
     %{
       "jobs" => [
         %{
           "name" => "karate-api-tests",
           "color" => "blue",
           "lastBuild" => build(12, "SUCCESS")
         },
         %{
           "name" => "ruby-e2e-tests",
           "color" => "yellow_anime",
           "lastBuild" => build(7, "UNSTABLE")
         },
         %{"name" => "esteira-qa", "color" => "notbuilt", "lastBuild" => nil}
       ]
     }}
  end

  defp responder("/job/ruby-e2e-tests/" <> resto) do
    cond do
      resto in ["lastBuild/api/json", "7/api/json", "lastFailedBuild/api/json"] ->
        {:ok,
         build(7, "UNSTABLE")
         |> Map.merge(%{
           "url" => "http://localhost:8080/job/ruby-e2e-tests/7/",
           "actions" => [
             %{"causes" => [%{"shortDescription" => "Started by user admin"}]},
             %{
               "_class" => "hudson.tasks.junit.TestResultAction",
               "failCount" => 2,
               "skipCount" => 1,
               "totalCount" => 30
             }
           ]
         })}

      resto in ["lastBuild/testReport/api/json", "7/testReport/api/json"] and
          is_list(Process.get(:jenkins_falso_casos)) ->
        {:ok, %{"suites" => [%{"name" => "s", "cases" => Process.get(:jenkins_falso_casos)}]}}

      resto in ["lastBuild/testReport/api/json", "7/testReport/api/json"] ->
        {:ok,
         %{
           "passCount" => 27,
           "failCount" => 2,
           "skipCount" => 1,
           "suites" => [
             %{
               "name" => "Login",
               "cases" => [
                 %{"className" => "Login", "name" => "login válido", "status" => "PASSED"},
                 %{
                   "className" => "Login",
                   "name" => "login com senha errada",
                   "status" => "FAILED",
                   "errorDetails" => "esperava 'Senha inválida' token=abc123"
                 },
                 %{
                   "className" => "Carrinho",
                   "name" => "remover item",
                   "status" => "REGRESSION",
                   "errorDetails" => String.duplicate("x", 800)
                 }
               ]
             }
           ]
         }}

      true ->
        {:error, :nao_encontrado}
    end
  end

  defp responder(_), do: {:error, :nao_encontrado}

  defp build(numero, resultado) do
    %{
      "number" => numero,
      "result" => resultado,
      "building" => false,
      "timestamp" => @inicio,
      "duration" => 83_400
    }
  end
end
