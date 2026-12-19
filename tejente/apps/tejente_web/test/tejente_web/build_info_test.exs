defmodule TejenteWeb.BuildInfoTest do
  # SPRINT-047: version, build number and commit from the injected metadata, with their fallback
  # when the build information is absent.
  use ExUnit.Case, async: false

  alias TejenteWeb.BuildInfo

  setup do
    previous = Application.get_env(:tejente_web, :build)
    on_exit(fn -> restore(previous) end)
    :ok
  end

  defp restore(nil), do: Application.delete_env(:tejente_web, :build)
  defp restore(value), do: Application.put_env(:tejente_web, :build, value)

  defp put_build(value), do: Application.put_env(:tejente_web, :build, value)

  # tejente/mix.exs, read here on its own so that the test does not trust what it checks
  defp root_version do
    mix = File.read!(Path.expand("../../../../mix.exs", __DIR__))
    [_, version] = Regex.run(~r/^\s*version:\s*"([^"]+)"/m, mix)
    version
  end

  test "the version is the one declared in mix.exs, the single version source" do
    assert BuildInfo.version() == root_version()
    assert BuildInfo.version() =~ ~r/^\d+\.\d+\.\d+$/
  end

  test "composes mix_version+build.N with the build number and the commit" do
    commit = "0123456789abcdef0123456789abcdef01234567"

    assert %{
             version: "0.4.0",
             build_number: "123",
             commit: ^commit,
             full: "0.4.0+build.123"
           } = BuildInfo.compose("0.4.0", "123", commit)
  end

  test "without build number the full version is the plain mix version and the commit is kept" do
    assert %{version: "0.4.0", build_number: nil, commit: "abc1234", full: "0.4.0"} =
             BuildInfo.compose("0.4.0", nil, "abc1234")

    assert %{version: "0.4.0", build_number: nil, commit: nil, full: "0.4.0"} =
             BuildInfo.compose("0.4.0", nil, nil)
  end

  test "blank values count as absent, and numeric build numbers are written as text" do
    assert %{build_number: nil, commit: nil, full: "0.4.0"} = BuildInfo.compose("0.4.0", "  ", "")

    assert %{build_number: "123", commit: "abc", full: "0.4.0+build.123"} =
             BuildInfo.compose("0.4.0", 123, " abc ")
  end

  test "info reads the injected build metadata from the application environment" do
    put_build(build_number: "123", commit: "abc1234")

    assert %{version: version, build_number: "123", commit: "abc1234", full: full} =
             BuildInfo.info()

    assert version == root_version()
    assert full == version <> "+build.123"
  end

  test "info falls back to the plain version when there is no build information" do
    Application.delete_env(:tejente_web, :build)

    assert %{version: version, build_number: nil, commit: nil, full: full} = BuildInfo.info()
    assert version == root_version()
    assert full == version
  end
end
