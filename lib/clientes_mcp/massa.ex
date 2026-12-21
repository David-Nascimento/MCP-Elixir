defmodule ClientesMcp.Massa do
  @moduledoc """
  Massa de dados de teste, via API do DataSeed.

  Tools:

    * `status_dataseed` — o DataSeed está no ar? Quanto tempo levou?
    * `listar_segmentos` — segmentos disponíveis e limites
    * `gerar_massa` — gera a massa, grava o arquivo completo na pasta de
      dados e devolve à IA só um resumo, uma amostra e a seed usada
    * `listar_massas` — massas já geradas nesta máquina

  Decisões:

    * **Sempre com seed.** Se a seed não vier, o servidor sorteia uma e a
      informa. Assim qualquer massa pode ser recriada exatamente igual.
    * **Arquivo local, resumo para a IA.** A massa inteira fica no disco
      (pronta para Cypress, Playwright, k6...); a conversa recebe só o
      necessário, sem encher o contexto da IA.
    * **Limite validado aqui.** O DataSeed corta em silêncio pedidos acima
      do limite; o servidor recusa antes, para a IA nunca achar que recebeu
      mais registros do que recebeu.
    * **Dados fictícios.** O DataSeed gera dados que não pertencem a pessoas
      reais, então não são dados pessoais (LGPD). Mesmo assim, só uma
      amostra vai para a conversa.
  """

  alias ClientesMcp.{Auditoria, Clientes, DataSeed}

  @nomes ~w(status_dataseed listar_segmentos gerar_massa listar_massas)
  @formatos ~w(json csv)
  @max_campos 300
  @tamanho_amostra 2
  @max_listagem 20

  @typedoc "O que as tools precisam para rodar."
  @type contexto :: %{
          data_dir: Path.t() | nil,
          cliente: module(),
          config: DataSeed.config(),
          max_registros: pos_integer()
        }

  @doc "Nomes das tools deste módulo."
  @spec nomes() :: [String.t()]
  def nomes, do: @nomes

  @doc "Contexto padrão, a partir da configuração da aplicação."
  @spec contexto(Path.t() | nil) :: contexto()
  def contexto(data_dir) do
    %{
      data_dir: data_dir,
      cliente: DataSeed.cliente(),
      config: DataSeed.config(),
      max_registros: Application.get_env(:clientes_mcp, :max_registros, 100)
    }
  end

  @doc "Definições das tools (inputSchema com os limites atuais)."
  @spec tools(pos_integer()) :: [map()]
  def tools(max_registros) do
    [
      %{
        "name" => "status_dataseed",
        "description" =>
          "Verifica se a API de massa de dados (DataSeed) está no ar e quanto tempo levou para responder.",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{},
          "additionalProperties" => false
        }
      },
      %{
        "name" => "listar_segmentos",
        "description" =>
          "Lista os tipos de massa de dados disponíveis (pf, pj, cliente, pedido, cartao...) e os limites.",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{},
          "additionalProperties" => false
        }
      },
      %{
        "name" => "gerar_massa",
        "description" =>
          "Gera massa de dados FICTÍCIA para testes e grava o arquivo completo na máquina local. " <>
            "Devolve o caminho do arquivo, um resumo, uma amostra e a seed usada (reproduzível).",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{
            "segmento" => %{
              "type" => "string",
              "enum" => DataSeed.segmentos(),
              "description" => "Tipo de registro"
            },
            "quantidade" => %{
              "type" => "integer",
              "minimum" => 1,
              "maximum" => max_registros,
              "description" => "Quantos registros (padrão: 1)"
            },
            "formato" => %{
              "type" => "string",
              "enum" => @formatos,
              "description" => "Padrão: json"
            },
            "seed" => %{
              "type" => "integer",
              "description" => "Semente para repetir exatamente a mesma massa (opcional)"
            },
            "campos" => %{
              "type" => "string",
              "maxLength" => @max_campos,
              "description" =>
                "Só estes campos, separados por vírgula; aceita aninhados (ex.: nome,endereco.cep)"
            },
            "excluir" => %{
              "type" => "string",
              "maxLength" => @max_campos,
              "description" => "Remove estes campos, separados por vírgula"
            },
            "locale" => %{
              "type" => "string",
              "description" => "Idioma dos dados (padrão: pt-BR; ex.: en, es)"
            }
          },
          "required" => ["segmento"],
          "additionalProperties" => false
        }
      },
      %{
        "name" => "listar_massas",
        "description" =>
          "Lista as massas de dados já geradas nesta máquina (mais recentes primeiro).",
        "inputSchema" => %{
          "type" => "object",
          "properties" => %{},
          "additionalProperties" => false
        }
      }
    ]
  end

  @doc """
  Executa uma tool. Devolve:

    * `{:ok, resultado}` — sucesso (o resultado vira JSON para a IA)
    * `{:erro, mensagem}` — erro de execução (`isError: true`)
    * `{:invalido, mensagem}` — erro de protocolo (argumento faltando)
  """
  @spec chamar(String.t(), map(), contexto()) ::
          {:ok, term()} | {:erro, String.t()} | {:invalido, String.t()}
  def chamar("status_dataseed", _args, ctx) do
    inicio = System.monotonic_time(:millisecond)

    case ctx.cliente.saude(ctx.config) do
      {:ok, %{"status" => "ok"}} ->
        {:ok,
         %{
           status: "no ar",
           url: ctx.config.url,
           tempo_ms: System.monotonic_time(:millisecond) - inicio
         }}

      {:ok, _outro} ->
        {:erro, "O DataSeed respondeu, mas não com o status esperado."}

      {:error, motivo} ->
        {:erro, motivo}
    end
  end

  def chamar("listar_segmentos", _args, ctx) do
    case ctx.cliente.metadados(ctx.config) do
      {:ok, %{"segments" => segmentos} = meta} ->
        parametros =
          Map.take(meta["params"] || %{}, ~w(segment count format locale seed include exclude))

        {:ok,
         %{
           segmentos: segmentos,
           max_registros_api: meta["max_count"],
           max_registros_servidor: ctx.max_registros,
           parametros_da_api: parametros
         }}

      {:ok, _outro} ->
        {:erro, "O DataSeed respondeu em um formato inesperado."}

      {:error, motivo} ->
        {:erro, motivo}
    end
  end

  def chamar("gerar_massa", %{"segmento" => _} = args, ctx) do
    agora = agora()

    with {:ok, dir} <- exigir_pasta(ctx.data_dir),
         {:ok, pedido} <- validar(args, ctx.max_registros),
         {:ok, corpo} <- ctx.cliente.gerar(ctx.config, parametros(pedido)),
         {:ok, massa} <- interpretar(corpo, pedido),
         {:ok, caminho} <- gravar(dir, massa, pedido, ctx.config.url, agora) do
      auditar(ctx, "gerar_massa", :ok, agora, detalhes(pedido, massa.registros))
      {:ok, resumo(massa, pedido, caminho)}
    else
      {:error, motivo} ->
        # Na trilha, só o segmento quando ele é um dos válidos: nunca texto livre.
        segmento =
          if args["segmento"] in DataSeed.segmentos(), do: args["segmento"], else: "invalido"

        auditar(ctx, "gerar_massa", :erro, agora, %{segmento: segmento})
        {:erro, motivo}
    end
  end

  def chamar("gerar_massa", _args, _ctx),
    do: {:invalido, "Informe o segmento (ex.: cliente, pf, pedido)."}

  def chamar("listar_massas", _args, %{data_dir: nil}), do: {:ok, %{massas: []}}

  def chamar("listar_massas", _args, ctx) do
    pasta = Path.join(ctx.data_dir, "massas")

    massas =
      case File.ls(pasta) do
        {:ok, nomes} ->
          nomes
          |> Enum.map(&Path.join(pasta, &1))
          |> Enum.flat_map(&descrever_arquivo/1)
          |> Enum.sort_by(& &1.modificado_em, :desc)
          |> Enum.take(@max_listagem)

        {:error, _} ->
          []
      end

    {:ok, %{pasta: Path.expand(pasta), massas: massas}}
  end

  # --- Validação ---

  defp exigir_pasta(nil),
    do: {:error, "Gerar massa exige uma pasta de dados (CLIENTES_MCP_DATA_DIR)."}

  defp exigir_pasta(dir), do: {:ok, dir}

  defp validar(args, max) do
    with {:ok, segmento} <- validar_segmento(args["segmento"]),
         {:ok, quantidade} <- validar_quantidade(Map.get(args, "quantidade", 1), max),
         {:ok, formato} <- validar_formato(Map.get(args, "formato", "json")),
         {:ok, seed} <- validar_seed(args["seed"]),
         {:ok, campos} <- validar_campos(args["campos"], "campos"),
         {:ok, excluir} <- validar_campos(args["excluir"], "excluir"),
         {:ok, locale} <- validar_locale(args["locale"]) do
      {:ok,
       %{
         segmento: segmento,
         quantidade: quantidade,
         formato: formato,
         seed: seed,
         campos: campos,
         excluir: excluir,
         locale: locale
       }}
    end
  end

  defp validar_segmento(valor) do
    with {:ok, texto} <- Clientes.sanitizar(valor) do
      segmento = String.downcase(texto)

      if segmento in DataSeed.segmentos(),
        do: {:ok, segmento},
        else:
          {:error,
           "Segmento inválido: #{inspect(texto)}. Use um destes: #{Enum.join(DataSeed.segmentos(), ", ")}."}
    end
  end

  defp validar_quantidade(valor, max) do
    case inteiro(valor) do
      {:ok, n} when n >= 1 and n <= max ->
        {:ok, n}

      {:ok, n} when n > max ->
        {:error, "Quantidade acima do limite: #{n}. O máximo por massa é #{max}; gere em partes."}

      _ ->
        {:error, "Quantidade inválida: use um número inteiro entre 1 e #{max}."}
    end
  end

  defp validar_formato(valor) do
    with {:ok, texto} <- Clientes.sanitizar(valor) do
      formato = String.downcase(texto)

      if formato in @formatos,
        do: {:ok, formato},
        else: {:error, "Formato inválido: use json ou csv."}
    end
  end

  # Sem seed, sorteia uma: toda massa fica reproduzível.
  defp validar_seed(nil), do: {:ok, :rand.uniform(999_999)}

  defp validar_seed(valor) do
    case inteiro(valor) do
      {:ok, n} -> {:ok, n}
      :error -> {:error, "Seed inválida: use um número inteiro."}
    end
  end

  defp validar_campos(nil, _nome), do: {:ok, nil}

  defp validar_campos(valor, nome) do
    with {:ok, texto} <- Clientes.sanitizar(valor) do
      lista = texto |> String.replace(" ", "")

      cond do
        lista == "" ->
          {:ok, nil}

        String.length(lista) > @max_campos ->
          {:error, "O parâmetro #{nome} passou de #{@max_campos} caracteres."}

        not Regex.match?(~r/^[A-Za-z0-9_.]+(,[A-Za-z0-9_.]+)*$/, lista) ->
          {:error,
           "O parâmetro #{nome} aceita só nomes de campos separados por vírgula (letras, números, _ e .)."}

        true ->
          {:ok, lista}
      end
    end
  end

  defp validar_locale(nil), do: {:ok, nil}

  defp validar_locale(valor) do
    with {:ok, texto} <- Clientes.sanitizar(valor) do
      if Regex.match?(~r/^[A-Za-z]{2,3}(-[A-Za-z]{2,4})?$/, texto),
        do: {:ok, texto},
        else: {:error, "Locale inválido: use algo como pt-BR, en ou es."}
    end
  end

  defp inteiro(n) when is_integer(n), do: {:ok, n}

  defp inteiro(texto) when is_binary(texto) do
    case Integer.parse(String.trim(texto)) do
      {n, ""} -> {:ok, n}
      _ -> :error
    end
  end

  defp inteiro(_), do: :error

  # --- Chamada e resposta ---

  defp parametros(pedido) do
    [
      segment: pedido.segmento,
      count: pedido.quantidade,
      format: pedido.formato,
      seed: pedido.seed,
      include: pedido.campos,
      exclude: pedido.excluir,
      locale: pedido.locale
    ]
    |> Enum.reject(fn {_chave, valor} -> is_nil(valor) end)
  end

  defp interpretar(%{"data" => dados}, %{formato: "json"}) when is_list(dados),
    do: {:ok, %{dados: dados, registros: length(dados)}}

  defp interpretar(texto, %{formato: "csv"}) when is_binary(texto) do
    linhas = String.split(texto, ["\r\n", "\n"], trim: true)
    {:ok, %{dados: texto, linhas: linhas, registros: max(length(linhas) - 1, 0)}}
  end

  defp interpretar(_outro, _pedido),
    do: {:error, "O DataSeed respondeu em um formato inesperado."}

  defp gravar(dir, massa, pedido, url, agora) do
    pasta = Path.join(dir, "massas")
    # Data e hora com milissegundos no nome; se mesmo assim o nome já existir
    # (duas massas no mesmo milissegundo), gravar_sem_sobrescrever/3 acrescenta -2, -3...
    carimbo =
      String.replace(agora, ~r/[^0-9]/, "") <>
        String.pad_leading("#{rem(System.os_time(:millisecond), 1000)}", 3, "0")

    base = Path.join(pasta, "#{pedido.segmento}_#{massa.registros}_seed#{pedido.seed}_#{carimbo}")

    conteudo =
      case pedido.formato do
        "json" ->
          Jason.encode_to_iodata!(
            %{
              fonte: url,
              gerado_em: agora,
              segmento: pedido.segmento,
              seed: pedido.seed,
              registros: massa.registros,
              dados: massa.dados
            },
            pretty: true
          )

        "csv" ->
          massa.dados
      end

    with :ok <- File.mkdir_p(pasta),
         {:ok, caminho} <- gravar_sem_sobrescrever(base, pedido.formato, conteudo) do
      {:ok, Path.expand(caminho)}
    else
      {:error, motivo} -> {:error, "Não foi possível gravar a massa: #{inspect(motivo)}"}
    end
  end

  # :exclusive faz o sistema operacional recusar (:eexist) se o arquivo já
  # existir. Assim uma massa nunca apaga outra.
  defp gravar_sem_sobrescrever(base, extensao, conteudo, tentativa \\ 1)

  defp gravar_sem_sobrescrever(_base, _extensao, _conteudo, tentativa) when tentativa > 100,
    do: {:error, :nomes_esgotados}

  defp gravar_sem_sobrescrever(base, extensao, conteudo, tentativa) do
    sufixo = if tentativa == 1, do: "", else: "-#{tentativa}"
    caminho = "#{base}#{sufixo}.#{extensao}"

    case File.write(caminho, conteudo, [:exclusive]) do
      :ok -> {:ok, caminho}
      {:error, :eexist} -> gravar_sem_sobrescrever(base, extensao, conteudo, tentativa + 1)
      {:error, motivo} -> {:error, motivo}
    end
  end

  defp resumo(massa, pedido, caminho) do
    base = %{
      arquivo: caminho,
      segmento: pedido.segmento,
      registros: massa.registros,
      formato: pedido.formato,
      seed: pedido.seed,
      reproduzir:
        "Use a seed #{pedido.seed} com os mesmos parâmetros para gerar exatamente a mesma massa.",
      aviso: "Dados fictícios, gerados pelo DataSeed, só para testes."
    }

    # O DataSeed corta em silêncio pedidos acima do limite dele. Se vier menos
    # do que o pedido, a IA precisa saber (e não achar que recebeu tudo).
    base =
      if massa.registros < pedido.quantidade,
        do:
          Map.put(
            base,
            :incompleta,
            "Pedido de #{pedido.quantidade}, mas o DataSeed devolveu #{massa.registros}. " <>
              "Confira o limite em listar_segmentos e ajuste CLIENTES_MCP_MAX_REGISTROS."
          ),
        else: base

    case pedido.formato do
      "json" ->
        campos = massa.dados |> List.first(%{}) |> Map.keys() |> Enum.sort()
        Map.merge(base, %{campos: campos, amostra: Enum.take(massa.dados, @tamanho_amostra)})

      "csv" ->
        Map.put(base, :amostra, Enum.take(massa.linhas, @tamanho_amostra + 1))
    end
  end

  defp detalhes(pedido, registros),
    do: %{
      segmento: pedido.segmento,
      registros: registros,
      formato: pedido.formato,
      seed: pedido.seed
    }

  defp descrever_arquivo(caminho) do
    case File.stat(caminho, time: :posix) do
      {:ok, %File.Stat{type: :regular, size: tamanho, mtime: mtime}} ->
        [
          %{
            arquivo: Path.basename(caminho),
            caminho: Path.expand(caminho),
            tamanho_bytes: tamanho,
            modificado_em: mtime |> DateTime.from_unix!() |> DateTime.to_iso8601()
          }
        ]

      _ ->
        []
    end
  end

  defp auditar(ctx, operacao, resultado, agora, detalhes),
    do: Auditoria.registrar(ctx.data_dir, operacao, nil, resultado, agora, detalhes)

  defp agora, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
