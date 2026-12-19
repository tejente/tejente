defmodule Tejente.EventBus.MixProject do
  use Mix.Project

  def project do
    [
      app: :tejente_event_bus,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      compilers: [:boundary] ++ Mix.compilers(),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:tejente_shared, in_umbrella: true},
      {:ecto, "~> 3.13"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:jason, "~> 1.2"},
      {:telemetry, "~> 1.2"},
      {:excellent_migrations, "~> 0.1.10", only: [:dev, :test], runtime: false},
      {:boundary, "~> 0.12", runtime: false}
    ]
  end

  defp aliases do
    [
      test: [
        "ecto.create --quiet -r Tejente.EventBus.TestRepo",
        "ecto.migrate --quiet -r Tejente.EventBus.TestRepo",
        "test"
      ]
    ]
  end
end
