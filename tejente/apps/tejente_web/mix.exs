defmodule TejenteWeb.MixProject do
  use Mix.Project

  def project do
    [
      app: :tejente_web,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      compilers: [:boundary, :phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      # I18N5: no line numbers in the references, so moving code does not change the gettext files
      gettext: [write_reference_line_numbers: false]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {TejenteWeb.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.17"},
      {:phoenix_pubsub, "~> 2.1"},
      # MCP 2026-07-28 and the Events extension: events are on main, not in 0.9.0 (docs/plans/2026-12-12-phantom-spike.md)
      {:phantom_mcp, github: "dbernheisel/phantom_mcp", ref: "1de2b8c"},
      {:mint, "~> 1.10"},
      # SMTP (ADR-115): its low-level commands, so the adapter can require encryption
      {:mua, "~> 0.2.6"},
      {:group, "~> 0.3.2"},
      {:phoenix_ecto, "~> 4.5"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.17"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.5", runtime: Mix.env() == :dev},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      # hex:deps
      {:tejente_networks, in_umbrella: true},
      {:tejente_networks_contracts, in_umbrella: true},
      {:tejente_knowledge, in_umbrella: true},
      {:tejente_knowledge_contracts, in_umbrella: true},
      {:tejente_accounts, in_umbrella: true},
      {:tejente_accounts_contracts, in_umbrella: true},
      {:tejente_shared, in_umbrella: true},
      {:tejente_event_bus, in_umbrella: true},
      {:boundary, "~> 0.12", runtime: false},
      {:jason, "~> 1.2"},
      {:bandit, "~> 1.5"},
      # server-rendered diagrams (ADR-090): precompiled NIF, no Rust toolchain needed
      {:resvg, "~> 0.6"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "assets.setup", "assets.build"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": [
        "compile",
        "tailwind tejente_web",
        "esbuild tejente_web"
      ],
      "assets.deploy": [
        "tailwind tejente_web --minify",
        "esbuild tejente_web --minify",
        "phx.digest"
      ]
    ]
  end
end
