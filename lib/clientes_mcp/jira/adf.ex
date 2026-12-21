defmodule ClientesMcp.Jira.ADF do
  @moduledoc """
  Converte o ADF (Atlassian Document Format) em texto simples, e texto
  simples em ADF (para criar issues).

  Na API v3, descrições e comentários do Jira não vêm como texto: vêm como
  uma árvore JSON (`doc` > `paragraph` > `text`...). A IA entende muito
  melhor texto corrido, e ele ocupa bem menos espaço na conversa.

  É uma função recursiva: cada nó vira texto, juntando o texto dos filhos.

      iex> doc = %{"type" => "doc", "content" => [
      ...>   %{"type" => "paragraph", "content" => [
      ...>     %{"type" => "text", "text" => "Login falha com "},
      ...>     %{"type" => "text", "text" => "senha errada", "marks" => [%{"type" => "strong"}]}
      ...>   ]},
      ...>   %{"type" => "bulletList", "content" => [
      ...>     %{"type" => "listItem", "content" => [
      ...>       %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => "passo 1"}]}
      ...>     ]}
      ...>   ]}
      ...> ]}
      iex> ClientesMcp.Jira.ADF.para_texto(doc)
      "Login falha com senha errada\\n- passo 1"
  """

  @blocos ~w(paragraph heading blockquote codeBlock panel rule table tableRow)

  @doc "Texto simples de um documento ADF (ou `nil`)."
  @spec para_texto(map() | String.t() | nil) :: String.t() | nil
  def para_texto(nil), do: nil
  def para_texto(texto) when is_binary(texto), do: texto

  def para_texto(%{} = doc) do
    doc
    |> no()
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.trim()
  end

  defp no(%{"type" => "text", "text" => texto}), do: texto
  defp no(%{"type" => "hardBreak"}), do: "\n"
  defp no(%{"type" => "mention", "attrs" => %{"text" => texto}}), do: texto
  defp no(%{"type" => "emoji", "attrs" => %{"shortName" => nome}}), do: nome
  defp no(%{"type" => t, "attrs" => %{"url" => url}}) when t in ~w(inlineCard blockCard), do: url
  defp no(%{"type" => "listItem"} = n), do: "- " <> String.trim(filhos(n)) <> "\n"
  defp no(%{"type" => "tableCell"} = n), do: String.trim(filhos(n)) <> " | "
  defp no(%{"type" => "tableHeader"} = n), do: String.trim(filhos(n)) <> " | "
  defp no(%{"type" => t} = n) when t in @blocos, do: filhos(n) <> "\n"
  defp no(%{} = n), do: filhos(n)
  defp no(_), do: ""

  defp filhos(%{"content" => lista}) when is_list(lista), do: Enum.map_join(lista, &no/1)
  defp filhos(_), do: ""

  @doc """
  O caminho inverso: texto simples vira um documento ADF, para criar issues.
  Linha em branco separa parágrafos; quebra de linha simples vira `hardBreak`.

      iex> doc = ClientesMcp.Jira.ADF.de_texto("Passo 1\\nPasso 2\\n\\nFim")
      iex> [p1, p2] = doc["content"]
      iex> Enum.map(p1["content"], & &1["type"])
      ["text", "hardBreak", "text"]
      iex> p2
      %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => "Fim"}]}
  """
  @spec de_texto(String.t()) :: map()
  def de_texto(texto) do
    paragrafos =
      texto
      |> String.split(~r/\r?\n\s*\r?\n/)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(fn paragrafo ->
        conteudo =
          paragrafo
          |> String.split(~r/\r?\n/)
          |> Enum.map(&%{"type" => "text", "text" => &1})
          |> Enum.intersperse(%{"type" => "hardBreak"})

        %{"type" => "paragraph", "content" => conteudo}
      end)

    %{"type" => "doc", "version" => 1, "content" => paragrafos}
  end
end
