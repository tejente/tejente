defmodule Tejente.Accounts.MixProject do
  use Mix.Project

  def project do
    [
      app: :tejente_accounts,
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
    [mod: {Tejente.Accounts.Application, []}, extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # hex:deps
      {:tejente_shared, in_umbrella: true},
      {:tejente_accounts_contracts, in_umbrella: true},
      {:tejente_networks_contracts, in_umbrella: true},
      {:tejente_event_bus, in_umbrella: true},
      {:ecto, "~> 3.13"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:jason, "~> 1.2"},
      {:boruta, "~> 2.3"},
      {:boundary, "~> 0.12", runtime: false},
      {:stream_data, "~> 1.1", only: :test}
    ]
  end

  defp aliases do
    [
      setup: ["ecto.setup"],
      "ecto.setup": [
        "ecto.create",
        "ecto.migrate",
        "run #{Path.expand("priv/repo/seeds.exs", __DIR__)}"
      ],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end
end
