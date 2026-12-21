defmodule ClientesMcp.MixProject do
  use Mix.Project

  def project do
    [
      app: :clientes_mcp,
      version: "0.1.0",
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      releases: releases(),
      aliases: aliases()
    ]
  end

  # `mix ci` roda no ambiente de teste (para o `test` funcionar na sequência).
  def cli do
    [preferred_envs: [ci: :test]]
  end

  # CI local: as mesmas checagens do .github/workflows/ci.yml.
  # Também é chamado pelo hook .githooks/pre-push antes de cada `git push`.
  defp aliases do
    [
      # A ordem importa: "hex.audit" vem ANTES de "compile". O compile poda os
      # caminhos de código (opção :prune_code_paths, ligada por padrão) e tira
      # o Hex, que é um archive e não uma dependência; depois dele, a tarefa
      # hex.audit não é mais encontrada.
      ci: [
        "format --check-formatted",
        "hex.audit",
        "compile --force --warnings-as-errors",
        "test"
      ]
    ]
  end

  # test/support tem o DataSeed falso, usado só nos testes (sem internet).
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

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
      # Cliente HTTP: usado para falar com o DataSeed (massa de dados) e,
      # depois, com Jenkins e Jira. O SDK também precisa dele para compilar
      # (usa a struct %Req.Response{}).
      # Mantenha mint/hpax atualizados com:  mix deps.update mint hpax
      {:req, "~> 0.5"}
    ]
  end
end
