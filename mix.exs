defmodule ClientesMcp.MixProject do
  use Mix.Project

  def project do
    [
      app: :clientes_mcp,
      version: "0.1.0",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: releases()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {ClientesMcp.Application, []}
    ]
  end

  # Release: um pacote autocontido (já com o Erlang), que roda sem precisar
  # do Elixir/Mix instalado.  Gere com:  MIX_ENV=prod mix release
  # Veja: https://hexdocs.pm/mix/Mix.Tasks.Release.html
  defp releases do
    [
      clientes_mcp: [
        include_executables_for: [:unix, :windows]
      ]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:mcp_elixir_sdk, "~> 1.1"},
      # Este projeto só usa o transporte stdio, mas o {:req, ...} continua
      # necessário: o arquivo MCP.Transport.StreamableHTTP.Client do SDK usa a
      # struct %Req.Response{}, e sem o Req o SDK não compila.
      # As vulnerabilidades de mint/hpax (que vêm via req -> finch) são
      # resolvidas atualizando-os:  mix deps.update mint hpax
      {:req, "~> 0.5"}
    ]
  end
end
