defmodule ClientesMcp.PrivacidadeTest do
  use ExUnit.Case, async: true

  alias ClientesMcp.{Clientes, Privacidade}

  doctest ClientesMcp.Privacidade

  describe "validar_cpf/1" do
    test "aceita CPF válido com ou sem pontuação" do
      assert {:ok, "52998224725"} = Privacidade.validar_cpf("52998224725")
      assert {:ok, "52998224725"} = Privacidade.validar_cpf(" 529.982.247-25 ")
    end

    test "recusa dígito verificador errado, tamanho errado, repetidos e não-texto" do
      for cpf <- ["52998224724", "5299822472", "000.000.000-00", "abc", 52_998_224_725, nil] do
        assert {:error, "CPF inválido."} = Privacidade.validar_cpf(cpf)
      end
    end
  end

  describe "publico/1" do
    setup do
      %{joao: hd(Clientes.iniciais())}
    end

    test "mascara e-mail e CPF", %{joao: joao} do
      publico = Privacidade.publico(joao)
      assert publico.email == "jo***@***"
      assert publico.cpf == "***.982.247-**"
    end

    test "nunca contém o e-mail, o domínio nem o CPF completos", %{joao: joao} do
      texto = joao |> Privacidade.publico() |> Jason.encode!()
      refute texto =~ "joao@email.com"
      refute texto =~ "email.com"
      refute texto =~ "52998224725"
    end

    test "não expõe datas internas, só base legal e finalidade", %{joao: joao} do
      publico = Privacidade.publico(joao)
      assert Map.keys(publico.consentimento) |> Enum.sort() == [:base_legal, :finalidade]
      refute Map.has_key?(publico, :criado_em)
    end
  end
end
