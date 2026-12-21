defmodule ClientesMcp.ClientesTest do
  use ExUnit.Case, async: true

  alias ClientesMcp.Clientes

  # Roda os exemplos "iex>" da documentação como testes.
  doctest ClientesMcp.Clientes

  @agora "2026-12-20T12:00:00Z"
  @ana %{"name" => "Ana Lima", "email" => "ana@email.com", "consentimento" => true}

  setup do
    %{clientes: Clientes.iniciais()}
  end

  describe "sanitizar/1" do
    test "remove controle e invisíveis e junta espaços" do
      assert {:ok, "Ana Lima"} = Clientes.sanitizar("\tAna\u200B \n\n Lima\u0007 ")
    end

    test "mantém acentos" do
      assert {:ok, "João Ñandú"} = Clientes.sanitizar("João Ñandú")
    end

    test "recusa binário que não é UTF-8" do
      assert {:error, "Texto com codificação inválida" <> _} = Clientes.sanitizar(<<0xC3, 0x28>>)
    end

    test "recusa o que não é texto" do
      assert {:error, "Era esperado um texto."} = Clientes.sanitizar(123)
    end
  end

  describe "buscar/2" do
    test "encontra pelo id", %{clientes: clientes} do
      assert %{name: "João Silva"} = Clientes.buscar(clientes, 1)
    end

    test "devolve nil para id inexistente ou inválido", %{clientes: clientes} do
      assert Clientes.buscar(clientes, 99) == nil
      assert Clientes.buscar(clientes, "1") == nil
    end
  end

  describe "pesquisar/2" do
    test "acha por nome, sem diferenciar maiúsculas e com acento", %{clientes: clientes} do
      assert {:ok, [%{id: 3}]} = Clientes.pesquisar(clientes, "  pedro ")
      assert {:ok, [%{id: 1}]} = Clientes.pesquisar(clientes, "JOÃO")
    end

    test "NÃO pesquisa por e-mail (evita descobrir endereços por tentativa)", %{
      clientes: clientes
    } do
      assert {:ok, []} = Clientes.pesquisar(clientes, "maria@")
      assert {:ok, []} = Clientes.pesquisar(clientes, "email.com")
    end

    test "ignora clientes anonimizados (sem e-mail)", %{clientes: clientes} do
      {:ok, _, lista} = Clientes.anonimizar(clientes, 2, @agora)
      assert {:ok, []} = Clientes.pesquisar(lista, "maria")
    end

    test "recusa busca vazia ou longa demais", %{clientes: clientes} do
      assert {:error, "O texto de busca não pode ser vazio."} =
               Clientes.pesquisar(clientes, " \n ")

      assert {:error, "O texto de busca deve ter no máximo 100" <> _} =
               Clientes.pesquisar(clientes, String.duplicate("a", 101))
    end
  end

  describe "adicionar/4" do
    test "cria com consentimento, base legal, finalidade e datas", %{clientes: clientes} do
      assert {:ok, novo, lista} = Clientes.adicionar(clientes, @ana, @agora)

      assert %{id: 4, name: "Ana Lima", email: "ana@email.com", cpf: nil, anonimizado: false} =
               novo

      assert novo.consentimento.base_legal == "consentimento"
      assert novo.consentimento.finalidade == Clientes.finalidade()
      assert novo.consentimento.em == @agora
      assert length(lista) == 4
    end

    test "usa o id informado (contador que não volta atrás)", %{clientes: clientes} do
      assert {:ok, %{id: 10}, _} = Clientes.adicionar(clientes, @ana, @agora, 10)
    end

    test "SEM consentimento não cadastra (LGPD Art. 7º, I)", %{clientes: clientes} do
      for valor <- [nil, false, "true", "sim"] do
        dados = Map.put(@ana, "consentimento", valor)

        assert {:error, "Cadastro exige consentimento" <> _} =
                 Clientes.adicionar(clientes, dados, @agora)
      end
    end

    test "normaliza e valida CPF opcional", %{clientes: clientes} do
      dados = Map.put(@ana, "cpf", "111.444.777-35")
      assert {:ok, %{cpf: "11144477735"}, _} = Clientes.adicionar(clientes, dados, @agora)

      assert {:error, "CPF inválido."} =
               Clientes.adicionar(clientes, Map.put(@ana, "cpf", "123"), @agora)
    end

    test "recusa CPF repetido", %{clientes: clientes} do
      dados = Map.put(@ana, "cpf", "529.982.247-25")

      assert {:error, "Já existe um cliente com este CPF."} =
               Clientes.adicionar(clientes, dados, @agora)
    end

    test "sanitiza o nome e normaliza o e-mail", %{clientes: clientes} do
      dados = %{@ana | "name" => "Ana\u0000\n   Lima", "email" => " ANA@Email.com "}

      assert {:ok, %{name: "Ana Lima", email: "ana@email.com"}, _} =
               Clientes.adicionar(clientes, dados, @agora)
    end

    test "mensagens de erro não repetem o e-mail completo", %{clientes: clientes} do
      assert {:error, msg} =
               Clientes.adicionar(clientes, %{@ana | "email" => "ana.lima@invalido"}, @agora)

      refute msg =~ "ana.lima@invalido"

      assert {:error, "Já existe um cliente com este e-mail."} =
               Clientes.adicionar(clientes, %{@ana | "email" => "joao@email.com"}, @agora)
    end

    test "recusa entradas inválidas", %{clientes: clientes} do
      casos = [
        %{@ana | "name" => "  "},
        %{@ana | "name" => String.duplicate("a", 101)},
        %{@ana | "name" => 123},
        %{@ana | "email" => "ana lima@email.com"},
        %{@ana | "email" => "<script>@x.com"},
        %{@ana | "email" => "ana@@email.com"}
      ]

      for dados <- casos, do: assert({:error, _} = Clientes.adicionar(clientes, dados, @agora))
    end

    test "respeita o limite de clientes" do
      cheia = for i <- 1..1_000, do: %{id: i, name: "C#{i}", email: "c#{i}@email.com", cpf: nil}

      assert {:error, "Limite de 1000 clientes atingido."} =
               Clientes.adicionar(cheia, @ana, @agora)
    end
  end

  describe "atualizar/4 (correção, Art. 18, III)" do
    test "corrige nome e e-mail e marca atualizado_em", %{clientes: clientes} do
      campos = %{"name" => "Maria S. Sousa", "email" => "maria.nova@email.com"}
      assert {:ok, c, lista} = Clientes.atualizar(clientes, 2, campos, @agora)
      assert %{name: "Maria S. Sousa", email: "maria.nova@email.com", atualizado_em: @agora} = c
      assert Clientes.buscar(lista, 2) == c
    end

    test "corrige só um campo", %{clientes: clientes} do
      assert {:ok, %{name: "Maria Sousa", email: "m@email.com"}, _} =
               Clientes.atualizar(clientes, 2, %{"email" => "m@email.com"}, @agora)
    end

    test "exige ao menos um campo e valida o que vier", %{clientes: clientes} do
      assert {:error, "Informe ao menos" <> _} = Clientes.atualizar(clientes, 2, %{}, @agora)
      assert {:error, _} = Clientes.atualizar(clientes, 2, %{"email" => "ruim"}, @agora)
    end

    test "não deixa duplicar e-mail de outro cliente, mas aceita o próprio", %{clientes: clientes} do
      assert {:error, "Já existe" <> _} =
               Clientes.atualizar(clientes, 2, %{"email" => "joao@email.com"}, @agora)

      assert {:ok, _, _} =
               Clientes.atualizar(clientes, 2, %{"email" => "maria@email.com"}, @agora)
    end

    test "cliente inexistente ou anonimizado", %{clientes: clientes} do
      assert {:error, "Cliente com id 99" <> _} =
               Clientes.atualizar(clientes, 99, %{"name" => "X"}, @agora)

      {:ok, _, lista} = Clientes.anonimizar(clientes, 1, @agora)

      assert {:error, "O cliente 1 foi anonimizado" <> _} =
               Clientes.atualizar(lista, 1, %{"name" => "X"}, @agora)
    end
  end

  describe "anonimizar/3 (Art. 18, IV)" do
    test "remove nome, e-mail e CPF e mantém o id", %{clientes: clientes} do
      assert {:ok, c, lista} = Clientes.anonimizar(clientes, 1, @agora)
      assert %{id: 1, email: nil, cpf: nil, anonimizado: true, atualizado_em: @agora} = c
      assert c.name == "Titular anonimizado #1"
      refute Jason.encode!(lista) =~ "joao@email.com"
      refute Jason.encode!(lista) =~ "João"
    end

    test "não anonimiza duas vezes", %{clientes: clientes} do
      {:ok, _, lista} = Clientes.anonimizar(clientes, 1, @agora)
      assert {:error, _} = Clientes.anonimizar(lista, 1, @agora)
    end
  end

  describe "remover/2 (Art. 18, VI e IX)" do
    test "elimina o cliente", %{clientes: clientes} do
      assert {:ok, lista} = Clientes.remover(clientes, 2)
      assert Clientes.buscar(lista, 2) == nil
      assert length(lista) == 2
    end

    test "cliente inexistente", %{clientes: clientes} do
      assert {:error, "Cliente com id 99 não encontrado."} = Clientes.remover(clientes, 99)
    end
  end
end
