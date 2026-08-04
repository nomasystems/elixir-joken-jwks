defmodule JokenJwks.MixProject do
  use Mix.Project

  @source_url "https://github.com/nomasystems/elixir-joken-jwks"
  @source_ref "v2"
  @version "2.0.0"

  def project do
    [
      app: :joken_jwks,
      version: @version,
      name: "Joken JWKS",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      consolidate_protocols: Mix.env() != :test,
      package: package(),
      deps: deps(),
      docs: docs()
    ]
  end

  def application do
    [
      mod: {JokenJwks.Application, []},
      extra_applications: [:logger]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_environment), do: ["lib"]

  defp deps do
    [
      {:joken, github: "nomasystems/elixir-joken", branch: "feature/signer-create-jose-jwk"},
      {:jose, "~> 1.11.12"},
      {:telemetry, "~> 1.3"},

      # docs
      {:ex_doc, "~> 0.40", only: [:dev, :test], runtime: false},

      # linters
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      description: "A Joken hook that resolves JWT signers from a JWKS",
      files: ["lib", "mix.exs", "README.md", "LICENSE", "CHANGELOG.md"],
      maintainers: ["Nomasystems"],
      licenses: ["Apache-2.0"],
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "#{@source_url}/blob/#{@source_ref}/CHANGELOG.md"
      }
    ]
  end

  defp docs do
    [
      extras: [
        "CHANGELOG.md",
        LICENSE: [title: "License"],
        "README.md": [title: "Overview"]
      ],
      source_url: @source_url,
      source_ref: @source_ref,
      main: "readme",
      formatters: ["html"]
    ]
  end
end
