defmodule Mehungry.MixProject do
  use Mix.Project

  def project do
    [
      app: :mehungry,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.7",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      test_coverage: [tool: ExCoveralls],
      preferred_cli_env: [
        coveralls: :test,
        "coveralls.html": :test,
        "coveralls.json": :test,
        "coveralls.detail": :test
      ]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Mehungry.Application, []},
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
      {:excoveralls, "~> 0.18", only: :test},
      {:tzdata, "~> 1.1"},
      {:bcrypt_elixir, "~> 3.0"},
      {:poison, "~> 5.0"},
      {:numexy, "~> 0.1.9"},
      {:hackney, "~> 1.19"},
      {:ex_aws, "~> 2.1"},
      {:aws, "~> 1.0.0"},
      {:oban, "~> 2.17"},
      {:igniter, "~> 0.6", only: [:dev, :test]},
      {:hackney, "~> 1.18"},
      {:ex_aws, "~> 2.5"},
      {:ex_aws_s3, "~> 2.5"},
      {:hackney, "~> 1.18"},
      {:sweet_xml, "~> 0.7"},
      # For
      {:configparser_ex, "~> 4.0", optional: true},
      {:ueberauth, "~> 0.6"},
      {:oauth2, "~> 2.0", override: true},
      {:ueberauth_facebook, "~> 0.8"},
      {:ueberauth_google, "~> 0.8"},
      {:phoenix, "~> 1.7.10"},
      {:swoosh, "~> 1.8"},
      # Required by Swoosh's Mailgun adapter to send multipart messages
      # (needed for the .ics appointment-invite attachments).
      {:multipart, "~> 0.4"},
      {:gen_smtp, "~> 1.0"},
      {:phoenix_pubsub, "~> 2.0"},
      {:ecto_sql, "~> 3.11"},
      {:postgrex, ">= 0.0.0"},
      {:jason, "~> 1.0"},
      {:paginator, "~> 1.2.0"},
      {:httpoison, "~> 2.2"},
      {:jason, "~> 1.2"},
      {:floki, ">= 0.30.0"},
      {:cachex, "~> 3.4"},
      {:pgvector, "~> 0.3"},
      {:nimble_csv, "~> 1.2"},
      {:nimble_totp, "~> 1.0"}
      # The heavy Bumblebee/EXLA/Nx stack lives in apps/mehungry_local_ai (a
      # non-deployed, local-only measurement-extraction service) — deliberately
      # absent here so the production release stays lean.
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end
end
