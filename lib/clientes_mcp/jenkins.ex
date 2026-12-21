defmodule ClientesMcp.Jenkins do
  @moduledoc """
  Tools de leitura do Jenkins: a IA consegue ver jobs, builds, testes que
  falharam e o fim do log, mas **não** consegue disparar, parar nem apagar nada.

  Tools:

    * `jenkins_status` — o Jenkins está no ar e o login funciona?
    * `jenkins_listar_jobs` — jobs e o resultado do último build de cada um
    * `jenkins_build` — detalhes de um build (número, último ou último que falhou)
    * `jenkins_testes` — totais do JUnit e **só os testes que falharam**
    * `jenkins_triagem` — agrupa as falhas por causa, separa ambiente de
      produto e sugere a issue a abrir (veja `ClientesMcp.Triagem`)
    * `jenkins_log` — as últimas linhas do log do build

  Decisões:

    * **Só leitura.** Disparar build fica para depois, com `confirmar: true`,
      como as tools destrutivas de clientes.
    * **Pouco texto para a IA.** Logs e relatórios podem ter milhares de
      linhas; as respostas são cortadas em limites fixos para não lotar o
      contexto da conversa.
    * **Segredos mascarados no log.** O Jenkins já esconde as credenciais que
      ele mesmo injeta; aqui ainda mascaramos linhas como `token=...` e
      `password: ...`, caso algum script imprima por conta própria.
    * **Nome de job validado.** Só letras, números, `.`, `_` e `-`, começando
      por letra ou número. Assim o nome não consegue "escapar" da URL do job.
  """

  alias ClientesMcp.Jenkins.Cliente
  alias ClientesMcp.{Segredos, Triagem}

  @nomes ~w(jenkins_status jenkins_listar_jobs jenkins_build jenkins_testes jenkins_triagem jenkins_log)
  @padrao_job ~r/^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$/
  @apelidos %{
    "ultimo" => "lastBuild",
    "ultimo_falho" => "lastFailedBuild",
    "ultimo_sucesso" => "lastSuccessfulBuild"
  }
  @max_falhas 20
  @max_erro 500
  @linhas_padrao 100
  @max_linhas 500
  @max_caracteres_log 20_000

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
    job = %{
      "type" => "string",
      "pattern" => Regex.source(@padrao_job),
      "description" => "Nome do job (ex.: karate-api-tests)"
    }

    build = %{
      "type" => ["integer", "string"],
      "description" => "Número do build, ou: ultimo (padrão), ultimo_falho, ultimo_sucesso"
    }

    [
      tool("jenkins_status", "Verifica se o Jenkins está no ar e se o login funciona.", %{}, []),
      tool(
        "jenkins_listar_jobs",
        "Lista os jobs do Jenkins com a situação e o último build de cada um.",
        %{},
        []
      ),
      tool(
        "jenkins_build",
        "Mostra um build: resultado, duração, causa e totais de testes.",
        %{"job" => job, "build" => build},
        ["job"]
      ),
      tool(
        "jenkins_testes",
        "Relatório JUnit de um build: totais e só os testes que falharam, com a mensagem de erro.",
        %{"job" => job, "build" => build},
        ["job"]
      ),
      tool(
        "jenkins_triagem",
        "Triagem de um build: agrupa os testes que falharam pela causa, diz se a causa é de " <>
          "AMBIENTE (serviço fora do ar, DNS, timeout) ou de PRODUTO (asserção que falhou) e " <>
          "sugere a issue para o Jira (Tarefa para ambiente, Bug para produto), com impressao_digital.",
        %{"job" => job, "build" => build},
        ["job"]
      ),
      tool(
        "jenkins_log",
        "Últimas linhas do log (console) de um build. Segredos aparentes são mascarados.",
        %{
          "job" => job,
          "build" => build,
          "linhas" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => @max_linhas,
            "description" => "Quantas linhas do fim do log (padrão: #{@linhas_padrao})"
          }
        },
        ["job"]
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
      nome in ~w(jenkins_build jenkins_testes jenkins_triagem jenkins_log) and
          not Map.has_key?(args, "job") ->
        {:invalido, "Informe o job (ex.: karate-api-tests)."}

      not Cliente.configurado?(ctx.config) ->
        {:erro,
         "Jenkins não configurado. Defina CLIENTES_MCP_JENKINS_URL, CLIENTES_MCP_JENKINS_USUARIO " <>
           "e CLIENTES_MCP_JENKINS_TOKEN no infra/.env."}

      true ->
        executar(nome, args, ctx)
    end
  end

  defp executar("jenkins_status", _args, ctx) do
    inicio = System.monotonic_time(:millisecond)

    case ctx.cliente.get_json(ctx.config, "/api/json", tree: "jobs[name]") do
      {:ok, %{} = corpo} ->
        {:ok,
         %{
           status: "no ar",
           url: ctx.config.url,
           usuario: ctx.config.usuario,
           jobs: length(corpo["jobs"] || []),
           tempo_ms: System.monotonic_time(:millisecond) - inicio
         }}

      outro ->
        traduzir_erro(outro, "o Jenkins")
    end
  end

  defp executar("jenkins_listar_jobs", _args, ctx) do
    arvore = "jobs[name,color,lastBuild[number,result,building,timestamp,duration]]"

    case ctx.cliente.get_json(ctx.config, "/api/json", tree: arvore) do
      {:ok, %{} = corpo} ->
        jobs =
          for j <- corpo["jobs"] || [] do
            %{
              nome: j["name"],
              situacao: situacao(j["color"]),
              ultimo_build: resumo_build(j["lastBuild"])
            }
          end

        {:ok, %{total: length(jobs), jobs: jobs}}

      outro ->
        traduzir_erro(outro, "o Jenkins")
    end
  end

  defp executar("jenkins_build", args, ctx) do
    arvore =
      "number,result,building,timestamp,duration,url," <>
        "actions[_class,failCount,skipCount,totalCount,causes[shortDescription]]"

    with {:ok, job, ref} <- alvo(args),
         {:ok, %{} = b} <-
           ctx.cliente.get_json(ctx.config, "/job/#{job}/#{ref}/api/json", tree: arvore) do
      acoes = b["actions"] || []

      {:ok,
       %{
         job: job,
         numero: b["number"],
         resultado: resultado(b["result"], b["building"]),
         iniciado_em: data(b["timestamp"]),
         duracao_s: segundos(b["duration"]),
         causa: causa(acoes),
         testes: testes_do_build(acoes),
         url: b["url"]
       }}
    else
      {:invalido, _} = invalido -> invalido
      outro -> traduzir_erro(outro, "o build #{descrever(args)}")
    end
  end

  defp executar("jenkins_testes", args, ctx) do
    arvore =
      "passCount,failCount,skipCount,suites[name,cases[className,name,status,errorDetails]]"

    with {:ok, job, ref} <- alvo(args),
         {:ok, %{} = r} <-
           ctx.cliente.get_json(ctx.config, "/job/#{job}/#{ref}/testReport/api/json",
             tree: arvore
           ) do
      falhas =
        for suite <- r["suites"] || [],
            caso <- suite["cases"] || [],
            caso["status"] in ~w(FAILED REGRESSION) do
          %{
            classe: caso["className"],
            teste: caso["name"],
            status: if(caso["status"] == "REGRESSION", do: "regressão", else: "falhou"),
            erro: cortar(caso["errorDetails"], @max_erro)
          }
        end

      {:ok,
       %{
         job: job,
         build: Map.get(args, "build", "ultimo"),
         passaram: r["passCount"],
         falharam: r["failCount"],
         pulados: r["skipCount"],
         falhas: Enum.take(falhas, @max_falhas),
         falhas_nao_mostradas: max(length(falhas) - @max_falhas, 0)
       }}
    else
      {:invalido, _} = invalido ->
        invalido

      {:error, :nao_encontrado} ->
        {:erro,
         "Não achei relatório de testes para #{descrever(args)}: o job ou o build não existe, " <>
           "ou o build não publicou JUnit."}

      outro ->
        traduzir_erro(outro, "o build #{descrever(args)}")
    end
  end

  defp executar("jenkins_triagem", args, ctx) do
    with {:ok, job, ref} <- alvo(args),
         {:ok, %{} = b} <-
           ctx.cliente.get_json(ctx.config, "/job/#{job}/#{ref}/api/json",
             tree: "number,result,building,url"
           ) do
      base = %{
        job: job,
        build: b["number"],
        resultado: resultado(b["result"], b["building"]),
        url: b["url"]
      }

      # O relatório é pedido pelo NÚMERO do build (não por "ultimo"), para não
      # misturar dois builds se um novo terminar entre as duas chamadas.
      caminho = "/job/#{job}/#{b["number"]}/testReport/api/json"

      case ctx.cliente.get_json(ctx.config, caminho,
             tree: "suites[cases[className,name,status,errorDetails]]"
           ) do
        {:ok, %{} = relatorio} ->
          {:ok,
           Map.merge(base, triagem(relatorio, %{job: job, build: b["number"], url: b["url"]}))}

        {:error, :nao_encontrado} ->
          {:ok,
           Map.merge(base, %{
             causas: 0,
             grupos: [],
             aviso:
               "Este build não publicou relatório JUnit. Se ele falhou, a causa está no log: use jenkins_log."
           })}

        outro ->
          traduzir_erro(outro, "o relatório do build #{descrever(args)}")
      end
    else
      outro -> traduzir_erro(outro, "o build #{descrever(args)}")
    end
  end

  defp executar("jenkins_log", args, ctx) do
    with {:ok, job, ref} <- alvo(args),
         {:ok, linhas} <- validar_linhas(Map.get(args, "linhas", @linhas_padrao)),
         {:ok, texto} <- ctx.cliente.get_texto(ctx.config, "/job/#{job}/#{ref}/consoleText") do
      todas = String.split(texto, ~r/\r?\n/)
      todas = if List.last(todas) == "", do: Enum.drop(todas, -1), else: todas
      ultimas = Enum.take(todas, -linhas)

      log =
        ultimas
        |> Enum.map_join("\n", &Segredos.mascarar/1)
        |> String.slice(-@max_caracteres_log, @max_caracteres_log)

      {:ok,
       %{
         job: job,
         build: Map.get(args, "build", "ultimo"),
         total_linhas: length(todas),
         linhas_mostradas: length(ultimas),
         log: log
       }}
    else
      {:invalido, _} = invalido -> invalido
      outro -> traduzir_erro(outro, "o build #{descrever(args)}")
    end
  end

  defp triagem(relatorio, origem) do
    casos = for s <- relatorio["suites"] || [], c <- s["cases"] || [], do: c
    {grupos, descartados} = Triagem.agrupar(casos)

    %{
      falhas_reais: Enum.sum_by(grupos, & &1.testes),
      falhas_agregadoras_descartadas: descartados,
      causas: length(grupos),
      grupos:
        Enum.map(grupos, fn g ->
          g
          |> Map.update!(:tipo, &Atom.to_string/1)
          |> Map.put(:sugestao, Triagem.sugestao(g, origem))
        end),
      proximo_passo:
        if(grupos == [],
          do: "Nenhum teste falhou neste build.",
          else:
            "Para abrir no Jira: jira_criar_issue com a sugestao de cada grupo " <>
              "(primeiro SEM confirmar, para mostrar a prévia ao usuário)."
        )
    }
  end

  # --- Validação ---

  defp alvo(args) do
    with {:ok, job} <- validar_job(args["job"]),
         {:ok, ref} <- validar_build(Map.get(args, "build", "ultimo")) do
      {:ok, job, ref}
    end
  end

  defp validar_job(job) when is_binary(job) do
    if Regex.match?(@padrao_job, job),
      do: {:ok, job},
      else:
        {:erro,
         "Nome de job inválido: use letras, números, ponto, _ ou - (ex.: karate-api-tests)."}
  end

  defp validar_job(_), do: {:erro, "O job deve ser um texto (ex.: karate-api-tests)."}

  defp validar_build(n) when is_integer(n) and n > 0, do: {:ok, Integer.to_string(n)}

  defp validar_build(texto) when is_binary(texto) do
    texto = String.trim(texto)

    case Integer.parse(texto) do
      {n, ""} when n > 0 ->
        {:ok, Integer.to_string(n)}

      _ ->
        case Map.fetch(@apelidos, texto) do
          {:ok, apelido} -> {:ok, apelido}
          :error -> erro_build()
        end
    end
  end

  defp validar_build(_), do: erro_build()

  defp erro_build,
    do: {:erro, "Build inválido: use um número ou ultimo, ultimo_falho, ultimo_sucesso."}

  defp validar_linhas(n) when is_integer(n) and n >= 1 and n <= @max_linhas, do: {:ok, n}
  defp validar_linhas(_), do: {:erro, "linhas deve ser um número entre 1 e #{@max_linhas}."}

  # --- Tradução das respostas do Jenkins ---

  defp traduzir_erro({:erro, mensagem}, _alvo), do: {:erro, mensagem}
  defp traduzir_erro({:error, :nao_encontrado}, alvo), do: {:erro, "Não encontrei #{alvo}."}
  defp traduzir_erro({:error, mensagem}, _alvo) when is_binary(mensagem), do: {:erro, mensagem}
  defp traduzir_erro(_outro, _alvo), do: {:erro, "O Jenkins respondeu em um formato inesperado."}

  defp descrever(args), do: "#{args["job"]} ##{Map.get(args, "build", "ultimo")}"

  # A "cor" do job no Jenkins diz a situação; "_anime" = rodando agora.
  @doc false
  def situacao(nil), do: "desconhecida"

  def situacao(cor) do
    rodando = String.ends_with?(cor, "_anime")

    base =
      case String.replace_suffix(cor, "_anime", "") do
        "blue" -> "sucesso"
        "red" -> "falha"
        "yellow" -> "instável (testes falharam)"
        "aborted" -> "abortado"
        "notbuilt" -> "nunca rodou"
        "disabled" -> "desativado"
        outra -> outra
      end

    if rodando, do: base <> " (rodando agora)", else: base
  end

  defp resumo_build(nil), do: nil

  defp resumo_build(b) do
    %{
      numero: b["number"],
      resultado: resultado(b["result"], b["building"]),
      iniciado_em: data(b["timestamp"]),
      duracao_s: segundos(b["duration"])
    }
  end

  defp resultado(_, true), do: "rodando"
  defp resultado("SUCCESS", _), do: "sucesso"
  defp resultado("FAILURE", _), do: "falha"
  defp resultado("UNSTABLE", _), do: "instável (testes falharam)"
  defp resultado("ABORTED", _), do: "abortado"
  defp resultado("NOT_BUILT", _), do: "não executado"
  defp resultado(nil, _), do: "desconhecido"
  defp resultado(outro, _), do: outro

  defp causa(acoes) do
    Enum.find_value(acoes, fn acao ->
      case acao["causes"] do
        [%{"shortDescription" => d} | _] -> d
        _ -> nil
      end
    end)
  end

  defp testes_do_build(acoes) do
    case Enum.find(acoes, &is_integer(&1["totalCount"])) do
      nil -> nil
      a -> %{total: a["totalCount"], falharam: a["failCount"], pulados: a["skipCount"]}
    end
  end

  defp data(ms) when is_integer(ms),
    do:
      ms
      |> DateTime.from_unix!(:millisecond)
      |> DateTime.truncate(:second)
      |> DateTime.to_iso8601()

  defp data(_), do: nil

  defp segundos(ms) when is_integer(ms), do: Float.round(ms / 1000, 1)
  defp segundos(_), do: nil

  defp cortar(nil, _), do: nil

  defp cortar(texto, limite) do
    texto = Segredos.mascarar(texto)
    if String.length(texto) > limite, do: String.slice(texto, 0, limite) <> "…", else: texto
  end
end
