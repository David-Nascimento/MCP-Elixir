defmodule ClientesMcp.Server do
  @moduledoc """
  Handler MCP: traduz as requisições do protocolo em chamadas para
  `ClientesMcp.Clientes`.

  Oferece:

    * **Tools de clientes**: `list_clients`, `get_client`, `search_clients`, `add_client`,
      `update_client`, `anonymize_client`, `delete_client`, `export_client_data`
    * **Tools de massa de dados** (via DataSeed, em `ClientesMcp.Massa`):
      `status_dataseed`, `listar_segmentos`, `gerar_massa`, `listar_massas`
    * **Tools do Jenkins**, só leitura (em `ClientesMcp.Jenkins`):
      `jenkins_status`, `jenkins_listar_jobs`, `jenkins_build`, `jenkins_testes`,
      `jenkins_triagem`, `jenkins_log`
    * **Tools do Jira Cloud** (em `ClientesMcp.Jira`): `jira_status`,
      `jira_buscar`, `jira_issue`, `jira_comentarios` e `jira_criar_issue`
      (prévia + `confirmar: true`)
    * **Resources**: `clientes://{id}` e `privacidade://aviso`
    * **Prompts**: `resumo_clientes`

  ## Proteção de dados (LGPD)

    * Tudo o que sai para o cliente MCP passa por `ClientesMcp.Privacidade.publico/1`:
      e-mail e CPF vão **mascarados** (princípio da necessidade).
    * Cadastro só com `consentimento: true`.
    * Operações destrutivas (anonimizar, eliminar) exigem `confirmar: true`.
    * A exportação grava um arquivo local e devolve só o caminho.
    * Toda alteração é persistida (se houver pasta de dados) e registrada na
      trilha de auditoria, sem dados pessoais.

  Toda entrada externa é sanitizada em `ClientesMcp.Clientes` (UTF-8 válido,
  sem caracteres de controle, com limites de tamanho) antes de ser usada.
  Os mesmos limites aparecem no `inputSchema`, para o cliente já saber deles.

  Dois tipos de erro:

    * **Erro de protocolo** (`{:error, codigo, mensagem, state}`): o pedido em
      si é inválido, como uma tool que não existe.
    * **Erro de execução** (`{:ok, conteudo, true, state}`, ou seja,
      `isError: true`): a tool rodou, mas não deu certo, como um cliente não
      encontrado. A IA recebe a mensagem e pode reagir (tentar outro id etc.).
  """

  @behaviour MCP.Server.Handler

  require Logger

  alias ClientesMcp.{
    Armazenamento,
    Auditoria,
    Clientes,
    Exportacao,
    Jenkins,
    Jira,
    Massa,
    Privacidade
  }

  # Códigos de erro JSON-RPC usados pelo MCP.
  @invalid_params -32_602
  @resource_not_found -32_002

  # Tamanho máximo do argumento "foco" do prompt.
  @max_foco 200

  @id %{"type" => "integer", "description" => "Id do cliente", "minimum" => 1}
  @confirmar %{
    "type" => "boolean",
    "const" => true,
    "description" => "Precisa ser true: confirma uma operação irreversível."
  }
  @nome %{
    "type" => "string",
    "description" => "Nome completo",
    "minLength" => 1,
    "maxLength" => 100
  }
  @email %{"type" => "string", "description" => "E-mail", "format" => "email", "maxLength" => 254}

  @tools [
    %{
      "name" => "list_clients",
      "description" => "Lista os clientes. E-mail e CPF vêm mascarados (LGPD).",
      "inputSchema" => %{"type" => "object", "properties" => %{}, "additionalProperties" => false}
    },
    %{
      "name" => "get_client",
      "description" => "Busca um cliente pelo id. E-mail e CPF vêm mascarados (LGPD).",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"id" => @id},
        "required" => ["id"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "search_clients",
      "description" =>
        "Pesquisa clientes por parte do nome (não diferencia maiúsculas). Não pesquisa por e-mail, por privacidade.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{
          "query" => %{
            "type" => "string",
            "description" => "Texto a procurar",
            "minLength" => 1,
            "maxLength" => 100
          }
        },
        "required" => ["query"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "add_client",
      "description" =>
        "Cadastra um cliente. Exige consentimento explícito do titular (consentimento: true). CPF é opcional.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{
          "name" => @nome,
          "email" => @email,
          "cpf" => %{"type" => "string", "description" => "CPF (opcional), com ou sem pontuação"},
          "consentimento" => %{
            "type" => "boolean",
            "const" => true,
            "description" => "O titular consentiu com o tratamento para a finalidade declarada."
          }
        },
        "required" => ["name", "email", "consentimento"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "update_client",
      "description" =>
        "Corrige nome e/ou e-mail de um cliente (direito de correção, LGPD Art. 18, III).",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"id" => @id, "name" => @nome, "email" => @email},
        "required" => ["id"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "anonymize_client",
      "description" =>
        "Anonimiza um cliente de forma IRREVERSÍVEL: apaga nome, e-mail e CPF e mantém só o id (LGPD Art. 18, IV).",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"id" => @id, "confirmar" => @confirmar},
        "required" => ["id", "confirmar"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "delete_client",
      "description" =>
        "Elimina um cliente de forma IRREVERSÍVEL (LGPD Art. 18, VI; também atende à revogação do consentimento, Art. 18, IX).",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"id" => @id, "confirmar" => @confirmar},
        "required" => ["id", "confirmar"],
        "additionalProperties" => false
      }
    },
    %{
      "name" => "export_client_data",
      "description" =>
        "Gera um arquivo local com TODOS os dados do cliente, para entregar ao titular (acesso e portabilidade, LGPD Art. 18, II e V). Devolve só o caminho do arquivo.",
      "inputSchema" => %{
        "type" => "object",
        "properties" => %{"id" => @id},
        "required" => ["id"],
        "additionalProperties" => false
      }
    }
  ]

  @nomes Enum.map(@tools, & &1["name"])
  @massa Massa.nomes()
  @jenkins Jenkins.nomes()
  @jira Jira.nomes()

  @aviso """
  # Aviso de privacidade — ClientesMcp

  **Finalidade:** #{Clientes.finalidade()}
  **Base legal:** consentimento do titular (LGPD, Art. 7º, I).
  **Dados tratados:** nome, e-mail e, opcionalmente, CPF.

  **Como os dados são protegidos**

  - Ficam armazenados só no computador onde o servidor roda.
  - O assistente de IA recebe e-mail e CPF **mascarados**; os dados completos
    nunca são enviados a ele.
  - Toda operação é registrada numa trilha de auditoria sem dados pessoais.

  **Direitos do titular (LGPD, Art. 18)**

  - Acesso e portabilidade: `export_client_data`
  - Correção: `update_client`
  - Anonimização: `anonymize_client`
  - Eliminação e revogação do consentimento: `delete_client`

  Pedidos do titular devem ser feitos ao controlador, pelo canal do encarregado (DPO).
  """

  # --- Inicialização ---

  @impl true
  def init(opts) do
    dir = Keyword.get(opts, :data_dir)
    exemplo = Keyword.get(opts, :dados_exemplo, true)

    case carregar_inicial(dir, exemplo) do
      {:ok, %{clientes: clientes, proximo_id: proximo_id}} ->
        {:ok, %{clients: clientes, proximo_id: proximo_id, data_dir: dir}}

      {:error, motivo} ->
        {:error, motivo}
    end
  end

  defp carregar_inicial(nil, exemplo), do: {:ok, dados_iniciais(exemplo)}

  defp carregar_inicial(dir, exemplo) do
    case Armazenamento.carregar(dir) do
      {:ok, dados} ->
        {:ok, dados}

      :vazio ->
        dados = dados_iniciais(exemplo)
        with :ok <- Armazenamento.salvar(dir, dados), do: {:ok, dados}

      {:error, motivo} ->
        {:error, motivo}
    end
  end

  defp dados_iniciais(true) do
    clientes = Clientes.iniciais()
    %{clientes: clientes, proximo_id: Clientes.proximo_id(clientes)}
  end

  defp dados_iniciais(false), do: %{clientes: [], proximo_id: 1}

  # --- Tools ---

  @impl true
  def handle_list_tools(_cursor, state) do
    max = Application.get_env(:clientes_mcp, :max_registros, 200)
    {:ok, @tools ++ Massa.tools(max) ++ Jenkins.tools() ++ Jira.tools(), nil, state}
  end

  # Tools de massa de dados: delegadas ao módulo ClientesMcp.Massa.
  @impl true
  def handle_call_tool(nome, args, state) when nome in @massa do
    responder(Massa.chamar(nome, args || %{}, Massa.contexto(state.data_dir)), state)
  end

  # Tools do Jenkins (só leitura): delegadas ao módulo ClientesMcp.Jenkins.
  def handle_call_tool(nome, args, state) when nome in @jenkins do
    responder(Jenkins.chamar(nome, args || %{}, Jenkins.contexto()), state)
  end

  # Tools do Jira Cloud: delegadas ao módulo ClientesMcp.Jira.
  def handle_call_tool(nome, args, state) when nome in @jira do
    responder(Jira.chamar(nome, args || %{}, Jira.contexto(state.data_dir)), state)
  end

  def handle_call_tool(nome, %{"id" => id} = args, state) when is_binary(id) do
    case Integer.parse(id) do
      {numero, ""} -> handle_call_tool(nome, %{args | "id" => numero}, state)
      _ -> {:error, @invalid_params, "O id deve ser um número inteiro: #{inspect(id)}", state}
    end
  end

  def handle_call_tool("list_clients", _args, state) do
    {:ok, [json(Enum.map(state.clients, &Privacidade.publico/1))], state}
  end

  def handle_call_tool("get_client", %{"id" => id}, state) when is_integer(id) do
    case Clientes.buscar(state.clients, id) do
      nil -> erro_execucao("Cliente com id #{id} não encontrado.", state)
      cliente -> {:ok, [json(Privacidade.publico(cliente))], state}
    end
  end

  def handle_call_tool("search_clients", %{"query" => query}, state) when is_binary(query) do
    case Clientes.pesquisar(state.clients, query) do
      {:ok, achados} -> {:ok, [json(Enum.map(achados, &Privacidade.publico/1))], state}
      {:error, motivo} -> erro_execucao(motivo, state)
    end
  end

  def handle_call_tool("add_client", %{"name" => _, "email" => _} = args, state) do
    agora = agora()

    case Clientes.adicionar(state.clients, args, agora, state.proximo_id) do
      {:ok, cliente, clientes} ->
        novo = %{state | clients: clientes, proximo_id: cliente.id + 1}

        confirmar_alteracao(
          "add_client",
          cliente.id,
          novo,
          state,
          agora,
          Privacidade.publico(cliente)
        )

      {:error, motivo} ->
        auditar(state, "add_client", nil, :erro, agora)
        erro_execucao(motivo, state)
    end
  end

  def handle_call_tool("update_client", %{"id" => id} = args, state) when is_integer(id) do
    agora = agora()
    campos = Map.take(args, ["name", "email"])

    case Clientes.atualizar(state.clients, id, campos, agora) do
      {:ok, cliente, clientes} ->
        novo = %{state | clients: clientes}
        confirmar_alteracao("update_client", id, novo, state, agora, Privacidade.publico(cliente))

      {:error, motivo} ->
        auditar(state, "update_client", id, :erro, agora)
        erro_execucao(motivo, state)
    end
  end

  def handle_call_tool(nome, %{"id" => id} = args, state)
      when nome in ["anonymize_client", "delete_client"] and is_integer(id) do
    agora = agora()

    if args["confirmar"] == true do
      resultado =
        case nome do
          "anonymize_client" ->
            with {:ok, c, lista} <- Clientes.anonimizar(state.clients, id, agora),
                 do: {:ok, lista, Privacidade.publico(c)}

          "delete_client" ->
            with {:ok, lista} <- Clientes.remover(state.clients, id),
                 do: {:ok, lista, %{id: id, eliminado: true}}
        end

      case resultado do
        {:ok, lista, resposta} ->
          confirmar_alteracao(nome, id, %{state | clients: lista}, state, agora, resposta)

        {:error, motivo} ->
          auditar(state, nome, id, :erro, agora)
          erro_execucao(motivo, state)
      end
    else
      erro_execucao("Operação irreversível: envie confirmar: true para prosseguir.", state)
    end
  end

  def handle_call_tool("export_client_data", %{"id" => id}, state) when is_integer(id) do
    agora = agora()

    with %{} = cliente <- Clientes.buscar(state.clients, id),
         {:ok, caminho} <- Exportacao.exportar(state.data_dir, cliente, agora) do
      auditar(state, "export_client_data", id, :ok, agora)

      texto =
        "Exportação gerada no computador do servidor: #{caminho}\n" <>
          "Os dados completos NÃO foram enviados a esta conversa. " <>
          "Entregue o arquivo ao titular por um canal seguro."

      {:ok, [%{"type" => "text", "text" => texto}], state}
    else
      nil ->
        erro_execucao("Cliente com id #{id} não encontrado.", state)

      {:error, motivo} ->
        auditar(state, "export_client_data", id, :erro, agora)
        erro_execucao(motivo, state)
    end
  end

  # Tool conhecida, mas com argumentos errados ou faltando.
  def handle_call_tool(nome, args, state) when nome in @nomes do
    {:error, @invalid_params, "Argumentos inválidos para #{nome}: #{inspect(Map.keys(args))}",
     state}
  end

  def handle_call_tool(nome, _args, state) do
    {:error, @invalid_params, "Ferramenta não encontrada: #{nome}", state}
  end

  # Persiste o novo estado; só então confirma a operação e audita.
  # Se não conseguir gravar, nada muda e a IA recebe um erro de execução.
  defp confirmar_alteracao(operacao, id, novo, antigo, agora, resposta) do
    case persistir(novo) do
      :ok ->
        auditar(novo, operacao, id, :ok, agora)
        {:ok, [json(resposta)], novo}

      {:error, motivo} ->
        Logger.error("Falha ao persistir #{operacao}: #{motivo}")
        auditar(antigo, operacao, id, :erro, agora)
        erro_execucao("Não foi possível gravar a alteração. Nada foi modificado.", antigo)
    end
  end

  defp persistir(%{data_dir: nil}), do: :ok

  defp persistir(state),
    do:
      Armazenamento.salvar(state.data_dir, %{
        clientes: state.clients,
        proximo_id: state.proximo_id
      })

  defp auditar(state, operacao, id, resultado, agora),
    do: Auditoria.registrar(state.data_dir, operacao, id, resultado, agora)

  # --- Resources ---

  @impl true
  def handle_list_resources(_cursor, state) do
    clientes =
      Enum.map(state.clients, fn c ->
        %{
          "uri" => "clientes://#{c.id}",
          "name" => c.name,
          "description" => "Ficha do cliente (dados identificadores mascarados)",
          "mimeType" => "application/json"
        }
      end)

    aviso = %{
      "uri" => "privacidade://aviso",
      "name" => "Aviso de privacidade",
      "description" => "Finalidade, base legal e direitos do titular (LGPD)",
      "mimeType" => "text/markdown"
    }

    {:ok, [aviso | clientes], nil, state}
  end

  @impl true
  def handle_list_resource_templates(_cursor, state) do
    templates = [
      %{
        "uriTemplate" => "clientes://{id}",
        "name" => "Cliente por id",
        "mimeType" => "application/json"
      }
    ]

    {:ok, templates, nil, state}
  end

  @impl true
  def handle_read_resource("privacidade://aviso" = uri, state) do
    {:ok, [%{"uri" => uri, "mimeType" => "text/markdown", "text" => @aviso}], state}
  end

  def handle_read_resource("clientes://" <> id_texto = uri, state) do
    with {id, ""} <- Integer.parse(id_texto),
         %{} = cliente <- Clientes.buscar(state.clients, id) do
      texto = Jason.encode!(Privacidade.publico(cliente))
      {:ok, [%{"uri" => uri, "mimeType" => "application/json", "text" => texto}], state}
    else
      _ -> {:error, @resource_not_found, "Recurso não encontrado: #{uri}", state}
    end
  end

  def handle_read_resource(uri, state) do
    {:error, @resource_not_found, "Recurso não encontrado: #{uri}", state}
  end

  # --- Prompts ---

  @impl true
  def handle_list_prompts(_cursor, state) do
    prompts = [
      %{
        "name" => "resumo_clientes",
        "description" => "Pede à IA um resumo da carteira de clientes (dados mascarados).",
        "arguments" => [
          %{
            "name" => "foco",
            "description" => "Aspecto a destacar (ex.: clientes cadastrados no mês)",
            "required" => false
          }
        ]
      }
    ]

    {:ok, prompts, nil, state}
  end

  @impl true
  def handle_get_prompt("resumo_clientes", args, state) do
    foco =
      with %{"foco" => foco} <- args || %{},
           {:ok, foco} when foco != "" <- Clientes.sanitizar(foco) do
        " Dê destaque a: #{String.slice(foco, 0, @max_foco)}."
      else
        _ -> ""
      end

    texto =
      "Faça um resumo curto, em português, da carteira de clientes abaixo.#{foco} " <>
        "Os dados identificadores estão mascarados por privacidade; não tente reconstruí-los.\n\n" <>
        Jason.encode!(Enum.map(state.clients, &Privacidade.publico/1))

    result = %{
      "description" => "Resumo da carteira de clientes",
      "messages" => [%{"role" => "user", "content" => %{"type" => "text", "text" => texto}}]
    }

    {:ok, result, state}
  end

  def handle_get_prompt(name, _args, state) do
    {:error, @invalid_params, "Prompt não encontrado: #{name}", state}
  end

  # --- Auxiliares ---

  defp json(dado), do: %{"type" => "text", "text" => Jason.encode!(dado)}

  # Converte a resposta dos módulos de tools (Massa, Jenkins, Jira) no formato do SDK.
  defp responder({:ok, resultado}, state), do: {:ok, [json(resultado)], state}
  defp responder({:erro, mensagem}, state), do: erro_execucao(mensagem, state)
  defp responder({:invalido, mensagem}, state), do: {:error, @invalid_params, mensagem, state}

  defp erro_execucao(mensagem, state) do
    {:ok, [%{"type" => "text", "text" => mensagem}], true, state}
  end

  defp agora, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
