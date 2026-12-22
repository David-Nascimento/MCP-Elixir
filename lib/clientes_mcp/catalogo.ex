defmodule ClientesMcp.Catalogo do
  @moduledoc """
  A "vitrine" do servidor MCP: o que o cliente (Claude, Codex, Inspector)
  fica sabendo sobre o servidor antes de chamar qualquer tool.

    * **Identidade** (`server_info/0`): nome, título, versão, descrição e site,
      enviados no `initialize`.
    * **Instruções** (`instrucoes/0`): texto que o cliente entrega ao modelo
      de IA, dizendo quando e como usar este servidor.
    * **Anotações das tools** (`com_anotacoes/1`): título legível e dicas de
      comportamento (`readOnlyHint`, `destructiveHint`, `idempotentHint`,
      `openWorldHint`). Com elas, o cliente pode aprovar leituras sozinho e
      pedir confirmação antes de uma tool destrutiva.
    * **Autocompletar** (`completar/3`): valores sugeridos para o id do
      template `clientes://{id}` e para o argumento `foco` do prompt.

  As anotações são **dicas**, não garantias de segurança: quem protege de
  verdade as operações irreversíveis continua sendo o `confirmar: true`
  validado no servidor.
  """

  alias MCP.Protocol.Types.Implementation

  @site "https://github.com/David-Nascimento/MCP-Elixir"
  @max_sugestoes 100

  # Atalhos para as combinações de dicas que se repetem.
  # openWorldHint: false = só mexe nos dados locais; true = fala com um serviço externo.
  @leitura_local %{"readOnlyHint" => true, "idempotentHint" => true, "openWorldHint" => false}
  @leitura_externa %{"readOnlyHint" => true, "idempotentHint" => true, "openWorldHint" => true}

  @anotacoes %{
    "list_clients" => {"Listar clientes", @leitura_local},
    "get_client" => {"Ver cliente", @leitura_local},
    "search_clients" => {"Pesquisar clientes por nome", @leitura_local},
    "add_client" =>
      {"Cadastrar cliente",
       %{
         "readOnlyHint" => false,
         "destructiveHint" => false,
         "idempotentHint" => false,
         "openWorldHint" => false
       }},
    "update_client" =>
      {"Corrigir cliente",
       %{
         "readOnlyHint" => false,
         "destructiveHint" => true,
         "idempotentHint" => true,
         "openWorldHint" => false
       }},
    "anonymize_client" =>
      {"Anonimizar cliente (irreversível)",
       %{
         "readOnlyHint" => false,
         "destructiveHint" => true,
         "idempotentHint" => true,
         "openWorldHint" => false
       }},
    "delete_client" =>
      {"Eliminar cliente (irreversível)",
       %{
         "readOnlyHint" => false,
         "destructiveHint" => true,
         "idempotentHint" => true,
         "openWorldHint" => false
       }},
    "export_client_data" =>
      {"Exportar dados do titular",
       %{
         "readOnlyHint" => false,
         "destructiveHint" => false,
         "idempotentHint" => false,
         "openWorldHint" => false
       }},
    "status_dataseed" => {"Status do DataSeed", @leitura_externa},
    "listar_segmentos" => {"Segmentos de massa disponíveis", @leitura_externa},
    "gerar_massa" =>
      {"Gerar massa de dados fictícia",
       %{
         "readOnlyHint" => false,
         "destructiveHint" => false,
         "idempotentHint" => false,
         "openWorldHint" => true
       }},
    "listar_massas" => {"Massas já geradas", @leitura_local}
  }

  @focos [
    "visão geral da carteira",
    "clientes cadastrados no mês",
    "clientes sem CPF",
    "clientes anonimizados",
    "consentimentos registrados"
  ]

  @instrucoes """
  Servidor ClientesMcp: carteira de clientes com regras da LGPD e geração de massa de dados FICTÍCIA para testes.

  - E-mail e CPF sempre vêm mascarados. Não tente reconstruí-los nem pedir o dado completo.
  - search_clients pesquisa só por nome; não use e-mail para procurar alguém.
  - add_client exige consentimento: true. Só envie isso se o titular realmente consentiu.
  - anonymize_client e delete_client são IRREVERSÍVEIS: descreva o que vai acontecer e peça a confirmação da pessoa ANTES de chamar com confirmar: true.
  - export_client_data grava um arquivo local para entregar ao titular e devolve só o caminho.
  - Para dados de teste, use gerar_massa (dados fictícios); nunca use clientes reais como massa. Informe a seed devolvida para a massa poder ser recriada.
  - Erros com isError: true são da execução (ex.: cliente não existe): leia a mensagem e ajuste; não repita a mesma chamada.
  """

  @doc "Identidade do servidor, enviada no `initialize`."
  @spec server_info() :: Implementation.t()
  def server_info do
    %Implementation{
      name: "clientes-mcp",
      title: "ClientesMcp",
      version: versao(),
      description: "Clientes com LGPD e massa de dados fictícia para testes",
      website_url: @site
    }
  end

  @doc "Instruções para o modelo de IA, enviadas no `initialize`."
  @spec instrucoes() :: String.t()
  def instrucoes, do: @instrucoes

  @doc """
  Acrescenta `title` e `annotations` a cada tool. Tool sem entrada no
  catálogo levanta erro: assim, uma tool nova não sobe sem as dicas.
  """
  @spec com_anotacoes([map()]) :: [map()]
  def com_anotacoes(tools) do
    Enum.map(tools, fn %{"name" => nome} = tool ->
      case Map.fetch(@anotacoes, nome) do
        {:ok, {titulo, dicas}} ->
          tool
          |> Map.put("title", titulo)
          |> Map.put("annotations", Map.put(dicas, "title", titulo))

        :error ->
          raise ArgumentError, "a tool #{inspect(nome)} não tem anotações em ClientesMcp.Catalogo"
      end
    end)
  end

  @doc """
  Sugestões para `completion/complete`. Recebe a referência (`ref`), o
  argumento que a pessoa está digitando e os ids existentes.

  Só devolve **ids**, nunca nomes: o autocompletar não pode vazar dado pessoal.

      iex> ClientesMcp.Catalogo.completar(%{"type" => "ref/resource", "uri" => "clientes://{id}"}, %{"name" => "id", "value" => "1"}, [1, 2, 10, 11])
      %{"values" => ["1", "10", "11"], "total" => 3, "hasMore" => false}

      iex> ClientesMcp.Catalogo.completar(%{"type" => "ref/prompt", "name" => "resumo_clientes"}, %{"name" => "foco", "value" => "cpf"}, [])
      %{"values" => ["clientes sem CPF"], "total" => 1, "hasMore" => false}

      iex> ClientesMcp.Catalogo.completar(%{"type" => "ref/prompt", "name" => "outro"}, %{"name" => "x", "value" => ""}, [1])
      %{"values" => [], "total" => 0, "hasMore" => false}
  """
  @spec completar(map(), map(), [integer()]) :: map()
  def completar(
        %{"type" => "ref/resource", "uri" => "clientes://{id}"},
        %{"name" => "id"} = arg,
        ids
      ) do
    prefixo = String.trim(to_string(arg["value"] || ""))

    ids
    |> Enum.sort()
    |> Enum.map(&Integer.to_string/1)
    |> Enum.filter(&String.starts_with?(&1, prefixo))
    |> resposta()
  end

  def completar(
        %{"type" => "ref/prompt", "name" => "resumo_clientes"},
        %{"name" => "foco"} = arg,
        _ids
      ) do
    termo = arg["value"] |> to_string() |> normalizar()

    @focos
    |> Enum.filter(&String.contains?(normalizar(&1), termo))
    |> resposta()
  end

  def completar(_ref, _arg, _ids), do: resposta([])

  # O protocolo aceita no máximo 100 valores por resposta.
  defp resposta(valores) do
    %{
      "values" => Enum.take(valores, @max_sugestoes),
      "total" => length(valores),
      "hasMore" => length(valores) > @max_sugestoes
    }
  end

  defp normalizar(texto) do
    texto
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
    |> String.trim()
  end

  defp versao do
    case Application.spec(:clientes_mcp, :vsn) do
      nil -> "0.0.0"
      vsn -> to_string(vsn)
    end
  end
end
