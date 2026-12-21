defmodule ClientesMcp.Jira do
  @moduledoc """
  Tools de leitura do Jira Cloud: a IA consegue buscar issues, ler uma issue
  e os comentários, mas **não** consegue criar, editar, comentar nem mudar o
  status de nada.

  Tools:

    * `jira_status` — o Jira responde e o login funciona?
    * `jira_buscar` — busca por JQL (paginada)
    * `jira_issue` — uma issue, com a descrição em texto simples
    * `jira_comentarios` — os comentários mais recentes de uma issue

  Decisões:

    * **Só leitura.** Criar bug a partir de um teste que falhou fica para
      depois, com `confirmar: true`.
    * **Texto simples.** Descrições e comentários chegam em ADF (JSON) e são
      convertidos em texto por `ClientesMcp.Jira.ADF`, com limite de tamanho.
    * **Segredos mascarados.** Descrições e comentários passam por
      `ClientesMcp.Segredos`, caso alguém tenha colado um token num bug.
    * **Pessoas só pelo nome de exibição.** O Jira Cloud já esconde e-mails;
      aqui também não repassamos `accountId` nem avatar (LGPD: o mínimo
      necessário).
    * **Chave validada.** Só o formato `PROJ-123` vira URL.
  """

  alias ClientesMcp.Jira.{ADF, Cliente}
  alias ClientesMcp.Segredos

  @nomes ~w(jira_status jira_buscar jira_issue jira_comentarios)
  @padrao_chave ~r/^[A-Z][A-Z0-9_]{0,19}-[1-9][0-9]{0,9}$/
  @padrao_pagina ~r/^[A-Za-z0-9_\-=+\/.]{1,500}$/
  @max_jql 1_000
  @busca_padrao 20
  @max_busca 50
  @comentarios_padrao 10
  @max_comentarios 50
  @max_descricao 3_000
  @max_comentario 1_000
  @campos_busca "summary,status,issuetype,priority,assignee,updated,labels"
  @campos_issue "summary,status,issuetype,priority,assignee,reporter,created,updated," <>
                  "labels,components,fixVersions,description,parent"

  @typedoc "O que as tools precisam para rodar."
  @type contexto :: %{cliente: module(), config: Cliente.config()}

  @doc "Nomes das tools deste módulo."
  @spec nomes() :: [String.t()]
  def nomes, do: @nomes

  @doc "Contexto padrão, a partir da configuração da aplicação."
  @spec contexto() :: contexto()
  def contexto, do: %{cliente: Cliente.modulo(), config: Cliente.config()}

  @doc "Definições das tools (nome, descrição e inputSchema)."
  @spec tools() :: [map()]
  def tools do
    chave = %{
      "type" => "string",
      "pattern" => Regex.source(@padrao_chave),
      "description" => "Chave da issue (ex.: QA-123)"
    }

    [
      tool("jira_status", "Verifica se o Jira Cloud responde e se o login funciona.", %{}, []),
      tool(
        "jira_buscar",
        "Busca issues no Jira com JQL. A JQL precisa de um filtro (ex.: project = QA, " <>
          "updated >= -7d); o Jira recusa buscas sem limite.",
        %{
          "jql" => %{
            "type" => "string",
            "minLength" => 1,
            "maxLength" => @max_jql,
            "description" =>
              "Consulta JQL (ex.: project = QA AND status != Done ORDER BY updated DESC)"
          },
          "quantidade" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => @max_busca,
            "description" => "Quantas issues (padrão: #{@busca_padrao})"
          },
          "pagina" => %{
            "type" => "string",
            "description" => "Valor de proxima_pagina de uma busca anterior, para continuar"
          }
        },
        ["jql"]
      ),
      tool(
        "jira_issue",
        "Mostra uma issue do Jira: resumo, status, responsável, rótulos e descrição em texto.",
        %{"chave" => chave},
        ["chave"]
      ),
      tool(
        "jira_comentarios",
        "Comentários mais recentes de uma issue do Jira, em texto.",
        %{
          "chave" => chave,
          "quantidade" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => @max_comentarios,
            "description" => "Quantos comentários (padrão: #{@comentarios_padrao})"
          }
        },
        ["chave"]
      )
    ]
  end

  defp tool(nome, descricao, propriedades, obrigatorios) do
    schema = %{"type" => "object", "properties" => propriedades, "additionalProperties" => false}
    schema = if obrigatorios == [], do: schema, else: Map.put(schema, "required", obrigatorios)
    %{"name" => nome, "description" => descricao, "inputSchema" => schema}
  end

  @doc """
  Executa uma tool. Devolve `{:ok, resultado}`, `{:erro, mensagem}` (erro de
  execução, `isError: true`) ou `{:invalido, mensagem}` (erro de protocolo).
  """
  @spec chamar(String.t(), map(), contexto()) ::
          {:ok, term()} | {:erro, String.t()} | {:invalido, String.t()}
  def chamar(nome, args, ctx) do
    cond do
      nome == "jira_buscar" and not Map.has_key?(args, "jql") ->
        {:invalido, "Informe a jql (ex.: project = QA ORDER BY updated DESC)."}

      nome in ~w(jira_issue jira_comentarios) and not Map.has_key?(args, "chave") ->
        {:invalido, "Informe a chave da issue (ex.: QA-123)."}

      not Cliente.configurado?(ctx.config) ->
        {:erro,
         "Jira não configurado. Defina CLIENTES_MCP_JIRA_URL, CLIENTES_MCP_JIRA_EMAIL " <>
           "e CLIENTES_MCP_JIRA_TOKEN no infra/.env."}

      true ->
        executar(nome, args, ctx)
    end
  end

  defp executar("jira_status", _args, ctx) do
    inicio = System.monotonic_time(:millisecond)

    case ctx.cliente.get(ctx.config, "/rest/api/3/myself", []) do
      {:ok, %{} = eu} ->
        {:ok,
         %{
           status: "no ar",
           url: ctx.config.url,
           logado_como: eu["displayName"],
           tempo_ms: System.monotonic_time(:millisecond) - inicio
         }}

      outro ->
        traduzir_erro(outro, "o Jira")
    end
  end

  defp executar("jira_buscar", args, ctx) do
    with {:ok, jql} <- validar_jql(args["jql"]),
         {:ok, quantidade} <-
           validar_inteiro(Map.get(args, "quantidade", @busca_padrao), @max_busca, "quantidade"),
         {:ok, pagina} <- validar_pagina(args["pagina"]),
         params =
           [jql: jql, maxResults: quantidade, fields: @campos_busca] ++
             if(pagina, do: [nextPageToken: pagina], else: []),
         {:ok, %{} = corpo} <- ctx.cliente.get(ctx.config, "/rest/api/3/search/jql", params) do
      issues = Enum.map(corpo["issues"] || [], &resumo_issue(&1, ctx.config.url))
      proxima = if corpo["isLast"] == true, do: nil, else: corpo["nextPageToken"]

      {:ok, %{quantidade: length(issues), issues: issues, proxima_pagina: proxima}}
    else
      outro -> traduzir_erro(outro, "o resultado da busca")
    end
  end

  defp executar("jira_issue", args, ctx) do
    with {:ok, chave} <- validar_chave(args["chave"]),
         {:ok, %{} = issue} <-
           ctx.cliente.get(ctx.config, "/rest/api/3/issue/#{chave}", fields: @campos_issue) do
      f = issue["fields"] || %{}

      {:ok,
       resumo_issue(issue, ctx.config.url)
       |> Map.merge(%{
         relator: nome(f["reporter"]),
         criada_em: f["created"],
         componentes: nomes_de(f["components"]),
         versoes: nomes_de(f["fixVersions"]),
         pai: get_in(f, ["parent", "key"]),
         descricao: texto_limpo(f["description"], @max_descricao)
       })}
    else
      outro -> traduzir_erro(outro, "a issue #{args["chave"]}")
    end
  end

  defp executar("jira_comentarios", args, ctx) do
    with {:ok, chave} <- validar_chave(args["chave"]),
         {:ok, quantidade} <-
           validar_inteiro(
             Map.get(args, "quantidade", @comentarios_padrao),
             @max_comentarios,
             "quantidade"
           ),
         {:ok, %{} = corpo} <-
           ctx.cliente.get(ctx.config, "/rest/api/3/issue/#{chave}/comment",
             orderBy: "-created",
             maxResults: quantidade
           ) do
      comentarios =
        for c <- corpo["comments"] || [] do
          %{
            autor: nome(c["author"]),
            criado_em: c["created"],
            texto: texto_limpo(c["body"], @max_comentario)
          }
        end

      {:ok,
       %{
         chave: chave,
         total: corpo["total"],
         mostrados: length(comentarios),
         comentarios: comentarios
       }}
    else
      outro -> traduzir_erro(outro, "a issue #{args["chave"]}")
    end
  end

  # --- Validação ---

  defp validar_chave(chave) when is_binary(chave) do
    chave = chave |> String.trim() |> String.upcase()

    if Regex.match?(@padrao_chave, chave),
      do: {:ok, chave},
      else: {:erro, "Chave inválida: use o formato PROJETO-NÚMERO (ex.: QA-123)."}
  end

  defp validar_chave(_), do: {:erro, "A chave deve ser um texto (ex.: QA-123)."}

  defp validar_jql(jql) when is_binary(jql) do
    jql = String.trim(jql)

    cond do
      jql == "" -> {:erro, "A jql está vazia."}
      String.length(jql) > @max_jql -> {:erro, "A jql passa de #{@max_jql} caracteres."}
      true -> {:ok, jql}
    end
  end

  defp validar_jql(_), do: {:erro, "A jql deve ser um texto."}

  defp validar_inteiro(n, max, _campo) when is_integer(n) and n >= 1 and n <= max, do: {:ok, n}

  defp validar_inteiro(_, max, campo),
    do: {:erro, "#{campo} deve ser um número entre 1 e #{max}."}

  defp validar_pagina(nil), do: {:ok, nil}

  defp validar_pagina(pagina) when is_binary(pagina) do
    if Regex.match?(@padrao_pagina, pagina),
      do: {:ok, pagina},
      else: {:erro, "pagina inválida: use o valor de proxima_pagina da busca anterior."}
  end

  defp validar_pagina(_), do: {:erro, "pagina deve ser um texto."}

  # --- Tradução das respostas do Jira ---

  defp traduzir_erro({:erro, mensagem}, _alvo), do: {:erro, mensagem}

  defp traduzir_erro({:error, :nao_encontrado}, alvo),
    do: {:erro, "Não encontrei #{alvo} (ou seu usuário não tem acesso)."}

  defp traduzir_erro({:error, mensagem}, _alvo) when is_binary(mensagem), do: {:erro, mensagem}
  defp traduzir_erro(_outro, _alvo), do: {:erro, "O Jira respondeu em um formato inesperado."}

  defp resumo_issue(issue, url) do
    f = issue["fields"] || %{}

    %{
      chave: issue["key"],
      resumo: f["summary"],
      tipo: get_in(f, ["issuetype", "name"]),
      status: get_in(f, ["status", "name"]),
      prioridade: get_in(f, ["priority", "name"]),
      responsavel: nome(f["assignee"]),
      rotulos: f["labels"] || [],
      atualizada_em: f["updated"],
      link: if(issue["key"], do: "#{url}/browse/#{issue["key"]}")
    }
  end

  defp nome(%{"displayName" => nome}), do: nome
  defp nome(_), do: nil

  defp nomes_de(lista) when is_list(lista), do: Enum.map(lista, & &1["name"])
  defp nomes_de(_), do: []

  defp texto_limpo(adf, limite) do
    case ADF.para_texto(adf) do
      nil ->
        nil

      texto ->
        texto = Segredos.mascarar(texto)
        if String.length(texto) > limite, do: String.slice(texto, 0, limite) <> "…", else: texto
    end
  end
end
