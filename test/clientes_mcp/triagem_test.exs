defmodule ClientesMcp.TriagemTest do
  use ExUnit.Case, async: true

  alias ClientesMcp.Triagem

  doctest ClientesMcp.Triagem

  defp falha(nome, erro, classe \\ "features.api"),
    do: %{"className" => classe, "name" => nome, "status" => "FAILED", "errorDetails" => erro}

  test "72 falhas pelo mesmo host fora do ar viram 1 causa de ambiente (build #13)" do
    casos =
      for i <- 1..72 do
        rota = Enum.at(["usuarios", "login", "produtos"], rem(i, 3))

        falha(
          "cenário #{i}",
          "http call failed after #{i} milliseconds for url: http://serverest:3000/#{rota}\n" <>
            "java.net.UnknownHostException: serverest" <>
            if(rem(i, 2) == 0, do: ": Name or service not known", else: "")
        )
      end

    passou = %{"className" => "x", "name" => "ok", "status" => "PASSED"}

    assert {[grupo], 0} = Triagem.agrupar([passou | casos])
    assert grupo.tipo == :ambiente
    assert grupo.testes == 72
    assert grupo.causa =~ "serverest"
    assert length(grupo.exemplos) == 5
    assert grupo.impressao_digital =~ ~r/^mcp-[0-9a-f]{10}$/

    sugestao = Triagem.sugestao(grupo, %{job: "karate-api-tests", build: 13, url: "http://j/13/"})
    assert sugestao.tipo_issue == "tarefa"
    assert sugestao.resumo =~ "karate-api-tests #13"
    assert sugestao.descricao =~ "AMBIENTE"
    assert sugestao.descricao =~ "72 teste(s)"
  end

  test "falha real + runner agregador viram 1 causa de produto (build #14)" do
    erro =
      "match failed: EQUALS\n  $ | present (STRING:STRING)\n  'Senha@dbe868'\n  '#notpresent'\n\n" <>
        "classpath:features/seguranca/seguranca.feature:94"

    casos = [
      falha("Token JWT não expõe a senha do usuário", erro, "features.seguranca.seguranca"),
      falha("executarSuite", erro <> " ==> expected: <0> but was: <1>", "runners.ApiTest")
    ]

    assert {[grupo], 1} = Triagem.agrupar(casos)
    assert grupo.tipo == :produto
    assert grupo.testes == 1
    assert grupo.local == "features/seguranca/seguranca.feature:94"
    assert grupo.erro_exemplo =~ "'***'"
    refute grupo.erro_exemplo =~ "dbe868"

    sugestao = Triagem.sugestao(grupo, %{job: "karate-api-tests", build: 14, url: nil})
    assert sugestao.tipo_issue == "bug"

    assert sugestao.resumo ==
             "karate-api-tests: falha em \"features.seguranca.seguranca › Token JWT não expõe a senha do usuário\""

    assert sugestao.descricao =~ "Local: features/seguranca/seguranca.feature:94"
  end

  test "só a falha agregadora: ela é mantida (é a única pista)" do
    assert {[grupo], 0} = Triagem.agrupar([falha("executarSuite", "expected: <0> but was: <3>")])
    assert grupo.testes == 1
  end

  test "causas diferentes ficam em grupos diferentes, maior primeiro" do
    casos = [
      falha("a", "match failed\n\nclasspath:features/a.feature:10"),
      falha("b", "match failed\n\nclasspath:features/b.feature:20"),
      falha("c", "match failed\n\nclasspath:features/b.feature:20"),
      falha("d", "java.net.ConnectException: Connection refused: http://db:5432")
    ]

    assert {[g1, g2, g3], 0} = Triagem.agrupar(casos)
    assert {g1.testes, g1.local} == {2, "features/b.feature:20"}
    assert Enum.map([g2, g3], & &1.tipo) |> Enum.sort() == [:ambiente, :produto]
  end

  test "a impressão digital é estável e não depende de tempo nem de quais testes" do
    a = falha("x", "status code was: 503, expected: 200, response time: 10")
    b = falha("y", "status code was: 503, expected: 200, response time: 99")
    assert {[ga], _} = Triagem.agrupar([a])
    assert {[gb], _} = Triagem.agrupar([b])
    assert ga.impressao_digital == gb.impressao_digital
  end

  test "sem falhas: nenhum grupo" do
    assert {[], 0} = Triagem.agrupar([%{"name" => "ok", "status" => "PASSED"}])
    assert {[], 0} = Triagem.agrupar([])
  end
end
