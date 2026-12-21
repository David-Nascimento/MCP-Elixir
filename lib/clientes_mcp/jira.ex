defmodule ClientesMcp.Jira do
  @moduledoc """
  Tools do Jira Cloud: a IA busca issues, lê uma issue e os comentários e
  pode **criar** uma issue, sempre em duas etapas (prévia e depois
  `confirmar: true`). Ela não edita, não comenta e não muda status.

  Tools:

    * `jira_status` — o Jira responde e o login funciona?
    * `jira_buscar` — busca por JQL (paginada)
    * `jira_issue` — uma issue, com a descrição em texto simples
    * `jira_comentarios` — os comentários mais recentes de uma issue
    * `jira_criar_issue` — cria um Bug ou uma Tarefa. Sem `confirmar: true`
      devolve só a prévia; com `impressao_digital`, não duplica uma issue
      aberta da mesma causa (veja `ClientesMcp.Triagem`)

  Decisões:

    * **Escrita em duas etapas.** `jira_criar_issue` sem `confirmar: true`
      não grava nada: devolve a prévia para a pessoa aprovar.
    * **Sem duplicata.** A impressão digital da causa vira rótulo; antes de
      criar, a tool procura uma issue aberta com esse rótulo.
    * **Auditoria.** Toda criação fica na trilha (projeto, chave, tipo), sem
      o texto da issue.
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
  alias ClientesMcp.{Auditoria, Segredos}

  @nomes ~w(jira_status jira_buscar jira_issue jira_criar_issue jira_comentarios)
  @padrao_chave ~r/^[A-Z][A-Z0-9_]{0,19}-[1-9][0-9]{0,9}$/
  @padrao_pagina ~r/^[A-Za-z0-9_\-=+\/.]{1,500}$/
  @max_jql 1_000
  @busca_padrao 20
  @max_busca 50
  @comentarios_padrao 10
  @max_comentarios 50
  @max_descricao 3_000
  @max_comentario 1_000
  @padrao_projeto ~r/^[A-Z][A-Z0-9_]{1,9}$/
  @padrao_rotulo ~r/^[A-Za-z0-9_.-]{1,50}$/
  @padrao_impressao ~r/^mcp-[0-9a-f]{10}$/
  @max_resumo 255
  @max_texto 10_000
  @max_rotulos 10
  @rotulo_origem "clientes-mcp"
  # Nomes aceitos para cada tipo (o nome muda com o idioma e o modelo do projeto).
  @nomes_tipo %{
    "bug" => ["bug", "defeito", "erro"],
    "tarefa" => ["tarefa", "task"]
  }
  @campos_busca "summary,status,issuetype,priority,assignee,updated,labels"
  @campos_issue "summary,status,issuetype,priority,assignee,reporter,created,updated," <>
                  "labels,components,fixVersions,description,parent"

  @typedoc "O que as tools precisam para rodar."
  @type contexto :: %{cliente: module(), config: Cliente.config(), data_dir: Path.t() | nil}

  @doc "Nomes das tools deste módulo."
  @spec nomes() :: [String.t()]
  def nomes, do: @nomes

  @doc "Contexto padrão, a partir da configuração da aplicação."
  @spec contexto(Path.t() | nil) :: contexto()
  def contexto(data_dir \\ nil),
    do: %{cliente: Cliente.modulo(), config: Cliente.config(), data_dir: data_dir}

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
        "jira_criar_issue",
        "Cria um Bug ou uma Tarefa no Jira. SEMPRE chame primeiro SEM confirmar: a resposta é " <>
          "só uma prévia, que você deve mostrar ao usuário. Só chame com confirmar: true depois " <>
          "que ele aprovar explicitamente. Use a impressao_digital da jenkins_triagem para não duplicar.",
        %{
          "projeto" => %{
            "type" => "string",
            "pattern" => Regex.source(@padrao_projeto),
            "description" => "Chave do projeto (ex.: KAN)"
          },
          "tipo" => %{"type" => "string", "enum" => ["bug", "tarefa"]},
          "resumo" => %{"type" => "string", "minLength" => 1, "maxLength" => @max_resumo},
          "descricao" => %{
            "type" => "string",
            "maxLength" => @max_texto,
            "description" => "Texto simples; linhas em branco separam parágrafos"
          },
          "rotulos" => %{
            "type" => "array",
            "items" => %{"type" => "string", "pattern" => Regex.source(@padrao_rotulo)},
            "maxItems" => @max_rotulos
          },
          "impressao_digital" => %{
            "type" => "string",
            "pattern" => Regex.source(@padrao_impressao),
            "description" => "A impressao_digital do grupo da jenkins_triagem (evita duplicata)"
          },
          "confirmar" => %{
            "type" => "boolean",
            "description" => "true SÓ depois que o usuário aprovar a prévia"
          }
        },
        ["projeto", "tipo", "resumo"]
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

      nome == "jira_criar_issue" and
          not Enum.all?(~w(projeto tipo resumo), &Map.has_key?(args, &1)) ->
        {:invalido, "Informe projeto, tipo (bug ou tarefa) e resumo."}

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

  defp executar("jira_criar_issue", args, ctx) do
    with {:ok, pedido} <- validar_criacao(args),
         {:ok, tipo} <- resolver_tipo(ctx, pedido.projeto, pedido.tipo),
         :nao_existe <- procurar_duplicata(ctx, pedido) do
      issue = %{
        projeto: pedido.projeto,
        tipo: tipo["name"],
        resumo: pedido.resumo,
        descricao: pedido.descricao,
        rotulos: pedido.rotulos
      }

      if pedido.confirmar do
        criar(ctx, pedido, tipo, issue)
      else
        {:ok,
         %{
           previa: true,
           criaria: issue,
           aviso:
             "NADA foi criado. Mostre esta prévia ao usuário; para criar, chame de novo " <>
               "com os mesmos dados e confirmar: true."
         }}
      end
    else
      {:existe, existente} ->
        {:ok,
         %{
           ja_existe: true,
           chave: existente["key"],
           status: get_in(existente, ["fields", "status", "name"]),
           link: "#{ctx.config.url}/browse/#{existente["key"]}",
           aviso:
             "Já existe uma issue aberta para esta causa (mesma impressão digital). " <>
               "Nada foi criado; considere comentar nela."
         }}

      outro ->
        traduzir_erro(outro, "o projeto #{args["projeto"]}")
    end
  end

  defp criar(ctx, pedido, tipo, issue) do
    agora = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    campos =
      %{
        "project" => %{"key" => pedido.projeto},
        "issuetype" => %{"id" => tipo["id"]},
        "summary" => pedido.resumo,
        "labels" => pedido.rotulos
      }
      |> then(fn c ->
        if pedido.descricao,
          do: Map.put(c, "description", ADF.de_texto(pedido.descricao)),
          else: c
      end)

    case ctx.cliente.post(ctx.config, "/rest/api/3/issue", %{"fields" => campos}) do
      {:ok, %{"key" => chave}} ->
        auditar(ctx, :ok, agora, %{projeto: pedido.projeto, chave: chave, tipo: pedido.tipo})

        {:ok,
         %{criada: true, chave: chave, link: "#{ctx.config.url}/browse/#{chave}", issue: issue}}

      {:ok, _outro} ->
        auditar(ctx, :erro, agora, %{projeto: pedido.projeto, tipo: pedido.tipo})
        {:erro, "O Jira respondeu sem a chave da issue criada. Confira no Jira antes de repetir."}

      {:error, motivo} ->
        auditar(ctx, :erro, agora, %{projeto: pedido.projeto, tipo: pedido.tipo})

        {:erro,
         mensagem_erro(motivo) <>
           if(pedido.impressao_digital,
             do: " Repetir é seguro: a impressão digital impede duplicata.",
             else: " Se repetir, confira antes no Jira se a issue não foi criada."
           )}
    end
  end

  defp mensagem_erro(:nao_encontrado), do: "O Jira não encontrou o projeto."
  defp mensagem_erro(texto) when is_binary(texto), do: texto

  defp auditar(%{data_dir: nil}, _, _, _), do: :ok

  defp auditar(%{data_dir: dir}, resultado, agora, detalhes),
    do: Auditoria.registrar(dir, "jira_criar_issue", nil, resultado, agora, detalhes)

  # O nome do tipo muda com o idioma ("Bug", "Tarefa", "Task"): lemos os
  # tipos do projeto e escolhemos pelo nome.
  defp resolver_tipo(ctx, projeto, tipo) do
    caminho = "/rest/api/3/issue/createmeta/#{projeto}/issuetypes"

    case ctx.cliente.get(ctx.config, caminho, maxResults: 50) do
      {:ok, %{} = corpo} ->
        tipos = Enum.reject(corpo["issueTypes"] || corpo["values"] || [], & &1["subtask"])
        aceitos = Map.fetch!(@nomes_tipo, tipo)

        case Enum.find(tipos, &(String.downcase(&1["name"] || "") in aceitos)) do
          nil ->
            {:erro,
             "O projeto #{projeto} não tem um tipo de issue para \"#{tipo}\". " <>
               "Tipos disponíveis: #{Enum.map_join(tipos, ", ", & &1["name"])}."}

          encontrado ->
            {:ok, encontrado}
        end

      {:error, :nao_encontrado} ->
        {:erro, "Projeto #{projeto} não encontrado (ou seu usuário não pode criar issues nele)."}

      outro ->
        outro
    end
  end

  defp procurar_duplicata(_ctx, %{impressao_digital: nil}), do: :nao_existe

  defp procurar_duplicata(ctx, pedido) do
    jql =
      "project = #{pedido.projeto} AND labels = \"#{pedido.impressao_digital}\" " <>
        "AND statusCategory != Done ORDER BY created DESC"

    case ctx.cliente.get(ctx.config, "/rest/api/3/search/jql",
           jql: jql,
           maxResults: 1,
           fields: "summary,status"
         ) do
      {:ok, %{"issues" => [existente | _]}} -> {:existe, existente}
      {:ok, %{}} -> :nao_existe
      outro -> outro
    end
  end

  defp validar_criacao(args) do
    with {:ok, projeto} <- validar_projeto(args["projeto"]),
         {:ok, tipo} <- validar_tipo(args["tipo"]),
         {:ok, resumo} <- validar_texto(args["resumo"], "resumo", @max_resumo, true),
         {:ok, descricao} <- validar_texto(args["descricao"], "descricao", @max_texto, false),
         {:ok, impressao} <- validar_impressao(args["impressao_digital"]),
         {:ok, rotulos} <- validar_rotulos(Map.get(args, "rotulos", [])),
         {:ok, confirmar} <- validar_confirmar(Map.get(args, "confirmar", false)) do
      {:ok,
       %{
         projeto: projeto,
         tipo: tipo,
         # Resumo e descrição vão para o Jira: segredos aparentes saem antes.
         resumo: Segredos.mascarar(resumo),
         descricao: descricao && Segredos.mascarar(descricao),
         impressao_digital: impressao,
         rotulos: Enum.uniq([@rotulo_origem] ++ List.wrap(impressao) ++ rotulos),
         confirmar: confirmar
       }}
    end
  end

  defp validar_projeto(p) when is_binary(p) do
    p = p |> String.trim() |> String.upcase()

    if Regex.match?(@padrao_projeto, p),
      do: {:ok, p},
      else: {:erro, "Projeto inválido: use a chave do projeto (ex.: KAN)."}
  end

  defp validar_projeto(_), do: {:erro, "O projeto deve ser um texto (ex.: KAN)."}

  defp validar_tipo(t) when t in ["bug", "tarefa"], do: {:ok, t}
  defp validar_tipo(_), do: {:erro, "tipo deve ser bug ou tarefa."}

  defp validar_texto(nil, _campo, _max, false), do: {:ok, nil}

  defp validar_texto(texto, campo, max, obrigatorio) when is_binary(texto) do
    texto = String.trim(texto)

    cond do
      texto == "" and obrigatorio -> {:erro, "#{campo} está vazio."}
      texto == "" -> {:ok, nil}
      String.length(texto) > max -> {:erro, "#{campo} passa de #{max} caracteres."}
      true -> {:ok, texto}
    end
  end

  defp validar_texto(_, campo, _max, _), do: {:erro, "#{campo} deve ser um texto."}

  defp validar_impressao(nil), do: {:ok, nil}

  defp validar_impressao(i) when is_binary(i) do
    if Regex.match?(@padrao_impressao, i),
      do: {:ok, i},
      else: {:erro, "impressao_digital inválida: use a que a jenkins_triagem devolveu."}
  end

  defp validar_impressao(_), do: {:erro, "impressao_digital deve ser um texto."}

  defp validar_rotulos(lista) when is_list(lista) and length(lista) <= @max_rotulos do
    if Enum.all?(lista, &(is_binary(&1) and Regex.match?(@padrao_rotulo, &1))),
      do: {:ok, lista},
      else: {:erro, "rótulos só podem ter letras, números, ponto, _ e - (sem espaço)."}
  end

  defp validar_rotulos(_),
    do: {:erro, "rotulos deve ser uma lista com até #{@max_rotulos} itens."}

  # Só o booleano true confirma: "true" em texto, 1 ou "sim" NÃO valem.
  defp validar_confirmar(valor) when is_boolean(valor), do: {:ok, valor}
  defp validar_confirmar(_), do: {:erro, "confirmar deve ser true ou false (booleano)."}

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
