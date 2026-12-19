defmodule TejenteWeb.BuildInfo do
  @moduledoc """
  The release metadata: the version of `tejente/mix.exs` (the single version source),
  the build number of the GitHub Actions run (`BUILD_NUMBER`) and the commit that produced the image
  (`GIT_COMMIT`, falling back to `GITHUB_SHA`). The panel and the MCP `whoami` tool show them.

  Everything is optional: a local run without CI variables still starts and shows what it knows.
  The full version composes `mix_version+build.N` when the build number is present (for example
  `0.4.0+build.123`).
  """
  # the root mix.exs, not the web app's own: `Mix.Project.config/0` here would give the app's version
  @root_mix Path.expand("../../../../mix.exs", __DIR__)
  @external_resource @root_mix
  @version Regex.run(~r/^\s*version:\s*"([^"]+)"/m, File.read!(@root_mix)) |> Enum.at(1)

  @type t :: %{
          version: String.t(),
          build_number: String.t() | nil,
          commit: String.t() | nil,
          full: String.t()
        }

  @doc "The version declared in `tejente/mix.exs`."
  @spec version() :: String.t()
  def version, do: @version

  @doc "The build metadata: version, build number, commit and the composed full version."
  @spec info() :: t()
  def info do
    config = Application.get_env(:tejente_web, :build, [])
    build_number = presence(config[:build_number])
    commit = presence(config[:commit])
    compose(@version, build_number, commit)
  end

  @doc "Composes the release metadata from a version, a build number and a commit. Values may be absent."
  @spec compose(String.t(), String.t() | nil, String.t() | nil) :: t()
  def compose(version, build_number, commit) do
    build_number = presence(build_number)
    commit = presence(commit)

    %{
      version: version,
      build_number: build_number,
      commit: commit,
      full:
        if(build_number,
          do: version <> "+build." <> build_number,
          else: version
        )
    }
  end

  defp presence(nil), do: nil

  defp presence(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp presence(value), do: to_string(value)
end
