defmodule Meili.MixProject do
  use Mix.Project

  def project do
    [
      app: :meili,
      version: "0.1.0",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      aliases: [
        precommit: [
          "compile --warnings-as-errors",
          "format --check-formatted",
          "test --warnings-as-errors"
        ]
      ]
    ]
  end

  def cli, do: [preferred_envs: [precommit: :test]]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:spark, "~> 2.7"},
      {:req, "~> 0.7.0"},
      {:jason, "~> 1.4"},
      {:plug, "~> 1.16", only: :test}
    ]
  end
end
