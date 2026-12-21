defmodule ClientesMcp.MassaTest do
  # Testa as tools de massa de dados pelo handler MCP, com o DataSeed falso
  # (test/support/data_seed_falso.ex): rápido e sem internet.
  use ExUnit.Case, async: true

  alias ClientesMcp.{Auditoria, Server}

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    {:ok, state} = Server.init(data_dir: dir)
    %{state: state, dir: dir}
  end

  defp chamar(state, tool, args \\ %{}), do: Server.handle_call_tool(tool, args, state)
  defp decodificar([%{"text" => texto} | _]), do: Jason.decode!(texto)

  describe "tools/list" do
    test "anuncia as 4 tools de massa, com o limite no schema", %{state: state} do
      {:ok, tools, nil, _} = Server.handle_list_tools(nil, state)
      nomes = Enum.map(tools, & &1["name"])

      for nome <- ~w(status_dataseed listar_segmentos gerar_massa listar_massas),
          do: assert(nome in nomes)

      gerar = Enum.find(tools, &(&1["name"] == "gerar_massa"))
      assert gerar["inputSchema"]["properties"]["quantidade"]["maximum"] == 100
      assert "cliente" in gerar["inputSchema"]["properties"]["segmento"]["enum"]
    end
  end

  describe "status_dataseed" do
    test "no ar", %{state: state} do
      assert {:ok, conteudo, ^state} = chamar(state, "status_dataseed")

      assert %{"status" => "no ar", "url" => "https://dataseed.nascimento-dev.workers.dev"} =
               decodificar(conteudo)
    end

    test "fora do ar vira erro de execução", %{state: state} do
      Process.put(:dataseed_falso, :fora_do_ar)

      assert {:ok, [%{"text" => msg}], true, ^state} = chamar(state, "status_dataseed")
      assert msg =~ "Não foi possível falar com o DataSeed"
    end
  end

  test "listar_segmentos traz segmentos e os dois limites", %{state: state} do
    assert {:ok, conteudo, ^state} = chamar(state, "listar_segmentos")
    resultado = decodificar(conteudo)
    assert "cartao" in resultado["segmentos"]
    assert resultado["max_registros_api"] == 100
    assert resultado["max_registros_servidor"] == 100
    refute Map.has_key?(resultado["parametros_da_api"], "mode")
  end

  describe "gerar_massa" do
    test "grava o arquivo completo e devolve só resumo e amostra", %{state: state} do
      args = %{"segmento" => "cliente", "quantidade" => 5, "seed" => 42}
      assert {:ok, conteudo, ^state} = chamar(state, "gerar_massa", args)
      resumo = decodificar(conteudo)

      assert %{"segmento" => "cliente", "registros" => 5, "seed" => 42, "formato" => "json"} =
               resumo

      assert length(resumo["amostra"]) == 2
      assert resumo["campos"] == ~w(cpf endereco id nome)
      assert resumo["reproduzir"] =~ "seed 42"

      arquivo = resumo["arquivo"] |> File.read!() |> Jason.decode!()
      assert length(arquivo["dados"]) == 5
      assert arquivo["seed"] == 42
      assert Path.basename(resumo["arquivo"]) =~ ~r/^cliente_5_seed42_\d+\.json$/
    end

    test "envia ao DataSeed só os parâmetros informados", %{state: state} do
      args = %{"segmento" => "PF ", "quantidade" => "2", "seed" => "7", "campos" => "nome, cpf"}
      assert {:ok, _, _} = chamar(state, "gerar_massa", args)

      assert Process.get(:dataseed_falso_params) ==
               [segment: "pf", count: 2, format: "json", seed: 7, include: "nome,cpf"]
    end

    test "sem seed, sorteia uma e informa (massa reproduzível)", %{state: state} do
      assert {:ok, conteudo, _} = chamar(state, "gerar_massa", %{"segmento" => "pf"})
      seed = decodificar(conteudo)["seed"]
      assert is_integer(seed)
      assert Process.get(:dataseed_falso_params)[:seed] == seed
    end

    test "a mesma seed gera os mesmos dados", %{state: state} do
      args = %{"segmento" => "pedido", "quantidade" => 3, "seed" => 99}
      {:ok, c1, _} = chamar(state, "gerar_massa", args)
      {:ok, c2, _} = chamar(state, "gerar_massa", args)

      ler = fn c ->
        c |> decodificar() |> Map.fetch!("arquivo") |> File.read!() |> Jason.decode!()
      end

      assert ler.(c1)["dados"] == ler.(c2)["dados"]
      refute decodificar(c1)["arquivo"] == decodificar(c2)["arquivo"]
    end

    test "formato csv grava o texto e mostra o cabeçalho na amostra", %{state: state} do
      args = %{"segmento" => "pf", "quantidade" => 3, "formato" => "csv", "seed" => 1}
      assert {:ok, conteudo, _} = chamar(state, "gerar_massa", args)
      resumo = decodificar(conteudo)

      assert resumo["registros"] == 3
      assert hd(resumo["amostra"]) == "id,nome,cpf"
      assert String.ends_with?(resumo["arquivo"], ".csv")
      assert resumo["arquivo"] |> File.read!() |> String.starts_with?("id,nome,cpf")
    end

    test "acima do limite é recusado ANTES de chamar o DataSeed", %{state: state} do
      args = %{"segmento" => "pf", "quantidade" => 500}

      assert {:ok, [%{"text" => msg}], true, ^state} = chamar(state, "gerar_massa", args)
      assert msg =~ "acima do limite"
      assert Process.get(:dataseed_falso_params) == nil
    end

    test "recusa entradas inválidas", %{state: state} do
      invalidos = [
        %{"segmento" => "boleto"},
        %{"segmento" => "pf", "quantidade" => 0},
        %{"segmento" => "pf", "quantidade" => "dez"},
        %{"segmento" => "pf", "formato" => "xml"},
        %{"segmento" => "pf", "seed" => "abc"},
        %{"segmento" => "pf", "campos" => "nome;DROP TABLE"},
        %{"segmento" => "pf", "excluir" => "a&b=c"},
        %{"segmento" => "pf", "locale" => "pt_BR!!"},
        %{"segmento" => <<0xFF>>}
      ]

      for args <- invalidos do
        assert {:ok, _, true, ^state} = chamar(state, "gerar_massa", args), inspect(args)
      end

      assert Process.get(:dataseed_falso_params) == nil
    end

    test "sem segmento é erro de protocolo", %{state: state} do
      assert {:error, -32_602, _msg, ^state} = chamar(state, "gerar_massa", %{})
    end

    test "repassa a recusa do DataSeed", %{state: state} do
      Process.put(:dataseed_falso, :recusa)
      args = %{"segmento" => "pf", "locale" => "xx"}

      assert {:ok, [%{"text" => msg}], true, ^state} = chamar(state, "gerar_massa", args)
      assert msg =~ "HTTP 400"
    end

    test "sem pasta de dados é erro de execução" do
      {:ok, sem_pasta} = Server.init([])

      assert {:ok, [%{"text" => "Gerar massa exige" <> _}], true, _} =
               Server.handle_call_tool("gerar_massa", %{"segmento" => "pf"}, sem_pasta)
    end

    test "audita só parâmetros técnicos, nunca o conteúdo", %{state: state, dir: dir} do
      {:ok, _, _} =
        chamar(state, "gerar_massa", %{"segmento" => "cliente", "quantidade" => 2, "seed" => 5})

      {:ok, _, true, _} = chamar(state, "gerar_massa", %{"segmento" => "boleto"})

      assert [
               %{
                 "operacao" => "gerar_massa",
                 "resultado" => "ok",
                 "detalhes" => %{"segmento" => "cliente", "registros" => 2, "seed" => 5}
               },
               %{
                 "operacao" => "gerar_massa",
                 "resultado" => "erro",
                 "detalhes" => %{"segmento" => "invalido"}
               }
             ] = Auditoria.ler(dir)

      refute File.read!(Path.join(dir, "auditoria.jsonl")) =~ "Fictícia"
    end
  end

  describe "listar_massas" do
    test "lista as massas geradas, mais recentes primeiro", %{state: state} do
      {:ok, _, _} = chamar(state, "gerar_massa", %{"segmento" => "pf", "seed" => 1})
      {:ok, _, _} = chamar(state, "gerar_massa", %{"segmento" => "pj", "seed" => 2})

      assert {:ok, conteudo, ^state} = chamar(state, "listar_massas")
      %{"massas" => massas} = decodificar(conteudo)
      assert length(massas) == 2
      assert Enum.all?(massas, &(&1["tamanho_bytes"] > 0))
    end

    test "sem pasta de dados devolve lista vazia" do
      {:ok, sem_pasta} = Server.init([])

      assert {:ok, conteudo, _} = Server.handle_call_tool("listar_massas", %{}, sem_pasta)
      assert decodificar(conteudo) == %{"massas" => []}
    end
  end

  test "massas geradas no mesmo instante nunca se sobrescrevem", %{state: state} do
    arquivos =
      for _ <- 1..20 do
        {:ok, conteudo, _} = chamar(state, "gerar_massa", %{"segmento" => "pf", "seed" => 1})
        decodificar(conteudo)["arquivo"]
      end

    assert length(Enum.uniq(arquivos)) == 20
    assert Enum.all?(arquivos, &File.exists?/1)
  end

  test "se o DataSeed devolver menos do que o pedido, a resposta avisa", %{state: state} do
    Process.put(:dataseed_falso, :corta)

    {:ok, conteudo, _} =
      chamar(state, "gerar_massa", %{"segmento" => "pf", "quantidade" => 5, "seed" => 1})

    r = decodificar(conteudo)
    assert r["registros"] == 2
    assert r["incompleta"] =~ "Pedido de 5, mas o DataSeed devolveu 2"
  end
end
