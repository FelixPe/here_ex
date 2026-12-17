defmodule HereEx.MixProject do
  use Mix.Project

  @source_url "https://github.com/FelixPe/here_ex"

  def project do
    [
      app: :here_ex,
      version: "0.3.0",
      elixir: "~> 1.18",
      name: "HereEx",
      description:
        "An Elixir client for HERE APIs: Network Positioning v2 and Geocoding & Search v7.",
      source_url: @source_url,
      package: [
        licenses: ["MIT"],
        links: %{"GitHub" => @source_url},
        files: ~w(lib mix.exs README.md LICENSE .formatter.exs)
      ],
      docs: [main: "readme", extras: ["README.md"]],
      aliases: [
        precommit: [
          "format --check-formatted",
          "compile --warnings-as-errors",
          "deps.unlock --check-unused",
          "test --warnings-as-errors"
        ]
      ],
      deps: [
        {:req, "~> 0.7.5"},
        {:plug, "~> 1.16", only: :test},
        {:ex_doc, "~> 0.40", only: :dev, runtime: false}
      ]
    ]
  end

  def application, do: [extra_applications: [:crypto]]

  def cli, do: [preferred_envs: [precommit: :test]]
end
