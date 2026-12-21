defmodule ClientesMcp.JenkinsTest do
  use ExUnit.Case, async: true

  alias ClientesMcp.Jenkins
  alias ClientesMcp.Jenkins.Falso

  doctest ClientesMcp.Segredos
  doctest ClientesMcp.Jenkins.Cliente

  @config %{
    url: "http://localhost:8080",
    usuario: "admin",
    token: "token-de-teste",
    timeout_ms: 1_000
  }
  @ctx %{cliente: Falso, config: @config}

  defp chamar(nome, args \\ %{}, ctx \\ @ctx), do: Jenkins.chamar(nome, args, ctx)

  test "as 6 tools têm nome, descrição e inputSchema" do
    tools = Jenkins.tools()
    assert Enum.map(tools, & &1["name"]) == Jenkins.nomes()
    assert length(tools) == 6

    for t <- tools do
      assert is_binary(t["description"])
      assert t["inputSchema"]["type"] == "object"
      assert t["inputSchema"]["additionalProperties"] == false
    end
  end

  test "sem URL, usuário ou token: responde que não está configurado" do
    ctx = %{@ctx | config: %{@config | token: nil}}

    for nome <- ["jenkins_status", "jenkins_listar_jobs"] do
      assert {:erro, mensagem} = chamar(nome, %{}, ctx)
      assert mensagem =~ "não configurado"
      assert mensagem =~ "CLIENTES_MCP_JENKINS_TOKEN"
    end
  end

  describe "jenkins_status" do
    test "no ar: conta os jobs e não devolve o token" do
      assert {:ok, r} = chamar("jenkins_status")
      assert r.status == "no ar"
      assert r.jobs == 3
      refute inspect(r) =~ "token-de-teste"
    end

    test "fora do ar e login recusado viram erro de execução" do
      Process.put(:jenkins_falso, :fora_do_ar)
      assert {:erro, m} = chamar("jenkins_status")
      assert m =~ "Nada respondendo"

      Process.put(:jenkins_falso, :login_recusado)
      assert {:erro, m} = chamar("jenkins_status")
      assert m =~ "401"
    end
  end

  test "jenkins_listar_jobs traduz a situação e o último build" do
    assert {:ok, %{total: 3, jobs: [karate, ruby, esteira]}} = chamar("jenkins_listar_jobs")

    assert karate.situacao == "sucesso"
    assert karate.ultimo_build.numero == 12
    assert karate.ultimo_build.duracao_s == 83.4
    assert ruby.situacao == "instável (testes falharam) (rodando agora)"
    assert esteira.situacao == "nunca rodou"
    assert esteira.ultimo_build == nil
  end

  describe "jenkins_build" do
    test "último build por padrão, com causa e totais de testes" do
      assert {:ok, b} = chamar("jenkins_build", %{"job" => "ruby-e2e-tests"})
      assert {"/job/ruby-e2e-tests/lastBuild/api/json", _} = Process.get(:jenkins_falso_chamada)
      assert b.numero == 7
      assert b.resultado == "instável (testes falharam)"
      assert b.causa == "Started by user admin"
      assert b.testes == %{total: 30, falharam: 2, pulados: 1}
      assert b.iniciado_em =~ ~r/^\d{4}-\d{2}-\d{2}T/
    end

    test "aceita número (inteiro ou texto) e apelidos" do
      assert {:ok, _} = chamar("jenkins_build", %{"job" => "ruby-e2e-tests", "build" => 7})
      assert {"/job/ruby-e2e-tests/7/api/json", _} = Process.get(:jenkins_falso_chamada)

      assert {:ok, _} = chamar("jenkins_build", %{"job" => "ruby-e2e-tests", "build" => "7"})

      assert {:ok, _} =
               chamar("jenkins_build", %{"job" => "ruby-e2e-tests", "build" => "ultimo_falho"})

      assert {"/job/ruby-e2e-tests/lastFailedBuild/api/json", _} =
               Process.get(:jenkins_falso_chamada)
    end

    test "job ou build inexistente" do
      assert {:erro, m} = chamar("jenkins_build", %{"job" => "nao-existe"})
      assert m =~ "Não encontrei"
    end

    test "recusa nomes e builds perigosos ANTES de chamar o Jenkins" do
      Process.delete(:jenkins_falso_chamada)

      for job <- ["..", "../script", "a/b", "job?x=1", "", String.duplicate("a", 101), 42] do
        assert {:erro, _} = chamar("jenkins_build", %{"job" => job}), inspect(job)
      end

      for build <- [0, -1, "abc", "lastBuild/../..", 1.5] do
        assert {:erro, _} = chamar("jenkins_build", %{"job" => "ok", "build" => build}),
               inspect(build)
      end

      assert Process.get(:jenkins_falso_chamada) == nil
    end

    test "sem job é erro de protocolo" do
      assert {:invalido, _} = chamar("jenkins_build", %{})
    end
  end

  describe "jenkins_testes" do
    test "só as falhas, com erro cortado e segredo mascarado" do
      assert {:ok, r} = chamar("jenkins_testes", %{"job" => "ruby-e2e-tests"})
      assert {r.passaram, r.falharam, r.pulados} == {27, 2, 1}
      assert [login, carrinho] = r.falhas
      assert login.teste == "login com senha errada"
      assert login.status == "falhou"
      assert login.erro =~ "token=***"
      refute login.erro =~ "abc123"
      assert carrinho.status == "regressão"
      assert String.length(carrinho.erro) == 501
      assert r.falhas_nao_mostradas == 0
    end

    test "build sem JUnit" do
      assert {:erro, m} = chamar("jenkins_testes", %{"job" => "karate-api-tests"})
      assert m =~ "não publicou JUnit"
    end
  end

  describe "jenkins_log" do
    test "só as últimas linhas, com segredos mascarados" do
      log = Enum.map_join(1..300, "\n", &"linha #{&1}") <> "\nexport SENHA=123\n"
      Process.put(:jenkins_falso_log, log)

      assert {:ok, r} = chamar("jenkins_log", %{"job" => "ruby-e2e-tests", "linhas" => 3})
      assert r.total_linhas == 301
      assert r.linhas_mostradas == 3
      assert r.log == "linha 299\nlinha 300\nexport SENHA=***"
    end

    test "padrão de 100 linhas e limite de 500" do
      Process.put(:jenkins_falso_log, Enum.map_join(1..1000, "\n", &"l#{&1}"))
      assert {:ok, %{linhas_mostradas: 100}} = chamar("jenkins_log", %{"job" => "ruby-e2e-tests"})

      assert {:erro, _} = chamar("jenkins_log", %{"job" => "ruby-e2e-tests", "linhas" => 501})
      assert {:erro, _} = chamar("jenkins_log", %{"job" => "ruby-e2e-tests", "linhas" => 0})
    end

    test "log de build inexistente" do
      assert {:erro, m} = chamar("jenkins_log", %{"job" => "karate-api-tests"})
      assert m =~ "Não encontrei"
    end
  end

  test "Segredos.mascarar cobre os formatos comuns" do
    for {entrada, esperado} <- [
          {"password: hunter2", "password: ***"},
          {"DB_PASSWORD=abc", "DB_PASSWORD=***"},
          {"api-key=XYZ resto", "api-key=*** resto"},
          {"curl -H Authorization: Basic YWRtaW4=", "curl -H Authorization: ***"},
          {"client_secret: s3", "client_secret: ***"}
        ] do
      assert ClientesMcp.Segredos.mascarar(entrada) == esperado
    end
  end

  describe "jenkins_triagem" do
    test "agrupa, classifica e sugere a issue, usando o NÚMERO do build" do
      Process.put(:jenkins_falso_casos, [
        %{
          "className" => "login",
          "name" => "a",
          "status" => "FAILED",
          "errorDetails" => "java.net.UnknownHostException: serverest"
        },
        %{
          "className" => "login",
          "name" => "b",
          "status" => "FAILED",
          "errorDetails" => "java.net.UnknownHostException: serverest"
        },
        %{"className" => "login", "name" => "c", "status" => "PASSED"}
      ])

      assert {:ok, r} = chamar("jenkins_triagem", %{"job" => "ruby-e2e-tests"})

      assert {"/job/ruby-e2e-tests/7/testReport/api/json", _} =
               Process.get(:jenkins_falso_chamada)

      assert r.build == 7
      assert r.causas == 1
      assert r.falhas_reais == 2
      assert [grupo] = r.grupos
      assert grupo.tipo == "ambiente"
      assert grupo.sugestao.tipo_issue == "tarefa"
      assert grupo.sugestao.impressao_digital == grupo.impressao_digital
      assert r.proximo_passo =~ "SEM confirmar"
    end

    test "build sem relatório JUnit" do
      assert {:ok, r} =
               chamar("jenkins_triagem", %{"job" => "ruby-e2e-tests", "build" => "ultimo_falho"})

      assert r.causas == 2

      # karate-api-tests no falso não tem build detalhado: 404 no build
      assert {:erro, _} = chamar("jenkins_triagem", %{"job" => "karate-api-tests"})
    end

    test "sem job é erro de protocolo" do
      assert {:invalido, _} = chamar("jenkins_triagem", %{})
    end
  end
end
