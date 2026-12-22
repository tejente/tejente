defmodule Mix.Tasks.Gettext.Check do
  @shortdoc "Fails when a gettext text is not extracted or not translated"
  @moduledoc """
  I18N5:

      mix gettext.check

  Run from the umbrella root. It extracts the texts of the code and merges them into the languages the
  application supports (`config :tejente_web, :locales`), and fails when that changed any `.pot`
  or `.po` file (a text of the code was added, changed or removed and its files were not updated), or
  when a supported language other than the source (`en`) has an empty or fuzzy `msgstr`. After a failure
  the files are already extracted and merged: translate the empty ones, review the diff and commit.

  A folder of `priv/gettext/` for a language that is not in the list (a language being prepared, or the
  partial French of the acceptance test) is neither merged nor required to be complete: it joins the
  check the day its code is added to the list. See "Add a language" in the README.
  """
  use Mix.Task
  use Boundary, top_level?: true

  @source "en"

  @impl true
  def run(_args) do
    before = snapshot()
    locales = Application.get_env(:tejente_web, :locales, ["en", "es"])

    # the umbrella runs `extract` inside each app: look for the folders from where this was started
    dirs = gettext_dirs()
    extract()

    for dir <- dirs, locale <- locales, File.dir?(Path.join(dir, locale)) do
      Mix.Tasks.Gettext.Merge.run([dir, "--locale", locale])
    end

    after_extract = snapshot()

    problems = changed(before, after_extract) ++ untranslated(after_extract, locales)
    report(problems)
  end

  # `gettext.extract` compiles the umbrella by force and then each app where it runs once more: from the
  # umbrella it runs only in the apps that can have texts
  defp extract do
    if Mix.Project.umbrella?(),
      do: Mix.Task.run_in_apps("gettext.extract", with_gettext(deps_of_apps())),
      else: Mix.Task.run("gettext.extract")
  end

  defp deps_of_apps do
    Map.new(Mix.Project.apps_paths(), fn {app, path} ->
      {app, Mix.Project.in_project(app, path, fn _module -> Mix.Project.config()[:deps] end)}
    end)
  end

  @doc "The apps, of `%{app => its dependencies}`, that depend on Gettext: the only ones that can have texts."
  @spec with_gettext(%{atom() => [tuple()]}) :: [atom()]
  def with_gettext(deps) do
    for {app, deps} <- Enum.sort(deps), Enum.any?(deps, &(elem(&1, 0) == :gettext)), do: app
  end

  defp gettext_dirs do
    root = File.cwd!()

    ["priv/gettext" | Path.wildcard("apps/*/priv/gettext")]
    |> Enum.map(&Path.join(root, &1))
    |> Enum.filter(&File.dir?/1)
  end

  @doc "The `.pot` and `.po` files below `priv/gettext` of the project or of its apps, with their content."
  @spec snapshot() :: %{Path.t() => binary()}
  def snapshot do
    ["apps/*/priv/gettext/**/*.{po,pot}", "priv/gettext/**/*.{po,pot}"]
    |> Enum.flat_map(&Path.wildcard/1)
    |> Map.new(&{&1, File.read!(&1)})
  end

  @doc "A problem for each file that is different (or new, or gone) after extracting."
  @spec changed(map(), map()) :: [String.t()]
  def changed(before, after_extract) do
    (Map.keys(before) ++ Map.keys(after_extract))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.filter(&(Map.get(before, &1) != Map.get(after_extract, &1)))
    |> Enum.map(&"#{&1} was out of date: a gettext text is not extracted or merged")
  end

  @doc """
  A problem for each message without translation in a language that is not the source. With `locales`
  (the supported ones) only those are required; without it, every language of the files.
  """
  @spec untranslated(%{Path.t() => binary()}, [String.t()] | :all) :: [String.t()]
  def untranslated(files, locales \\ :all) do
    for {path, content} <- Enum.sort(files),
        String.ends_with?(path, ".po"),
        locale = locale_of(path),
        locale not in [nil, @source],
        locales == :all or locale in locales,
        message <- Expo.PO.parse_string!(content).messages,
        empty?(message),
        do: "#{path}: no translation for #{inspect(msgid(message))}"
  end

  defp locale_of(path) do
    case Path.split(path) |> Enum.reverse() do
      [_file, "LC_MESSAGES", locale | _] -> locale
      _ -> nil
    end
  end

  defp empty?(%Expo.Message.Singular{msgstr: msgstr} = message),
    do: blank?(msgstr) or fuzzy?(message)

  defp empty?(%Expo.Message.Plural{msgstr: msgstr} = message),
    do: Enum.any?(Map.values(msgstr), &blank?/1) or fuzzy?(message)

  defp blank?(parts), do: parts |> IO.iodata_to_binary() |> String.trim() == ""
  defp fuzzy?(message), do: Expo.Message.has_flag?(message, "fuzzy")

  defp msgid(message), do: message.msgid |> IO.iodata_to_binary()

  defp report([]), do: Mix.shell().info("gettext.check: extracted, merged and translated")

  defp report(problems) do
    Enum.each(problems, &Mix.shell().error(&1))
    Mix.raise("gettext.check: #{length(problems)} problem(s)")
  end
end
