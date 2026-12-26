defmodule TejenteWeb.CustodyConfigTest do
  # CU6, CU10, CU13 (ADR-091): the environment of an installation changes the limits and the link
  # lifetimes, an invalid value stops the start, and the guide names every variable.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.Settings
  alias TejenteWeb.SignedLinks

  @root Path.expand("../../../..", __DIR__)
  @runtime Path.join(@root, "config/runtime.exs")

  # what a release needs to get as far as the end of runtime.exs; nothing is connected to
  @prod %{
    "DATABASE_URL" => "ecto://postgres:postgres@localhost:5436/none",
    "OPENROUTER_API_KEY" => "test",
    "TEJENTE_VAULT_DIR" => "/tmp/none",
    "TEJENTE_VAULT_KEY" => Base.encode64(:binary.copy(<<1>>, 32)),
    "SECRET_KEY_BASE" => String.duplicate("a", 64)
  }

  # reads runtime.exs as a start would, with `vars` and no other custody variable
  defp start(vars, env) do
    names = Settings.custody_variables() ++ Map.keys(@prod)
    before = Map.new(names, &{&1, System.get_env(&1)})

    try do
      Enum.each(names, &System.delete_env/1)
      vars = if env == :prod, do: Map.merge(@prod, vars), else: vars
      System.put_env(vars)
      Config.Reader.read!(@runtime, env: env)
    after
      for {name, value} <- before,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end
  end

  defp custody(config) do
    overrides = config[:tejente_knowledge][:overrides]
    links = config[:tejente_web][SignedLinks]

    {overrides[:custody_default_bytes], overrides[:custody_max_bytes], links[:upload_seconds],
     links[:download_seconds], overrides[:custody_chunk_bytes],
     overrides[:custody_concurrent_transfers], links[:chunked_seconds],
     overrides[:custody_stage_seconds]}
  end

  test "CU10 CU13 CU6 a start with no variables takes the defaults" do
    assert custody(start(%{}, :dev)) ==
             {25_000_000, 25_000_000, 1800, 900, 25_000_000, 2, 7200, 7200}
  end

  test "CU10 CU13 CU6 each variable changes its value at start, in development and in a release" do
    vars = %{
      "TEJENTE_CUSTODY_DEFAULT_MB" => "7",
      "TEJENTE_CUSTODY_MAX_MB" => "90",
      "TEJENTE_UPLOAD_LINK_SECONDS" => "61",
      "TEJENTE_DOWNLOAD_LINK_SECONDS" => "62",
      "TEJENTE_CUSTODY_CHUNK_MB" => "9",
      "TEJENTE_CUSTODY_CONCURRENT_TRANSFERS" => "3",
      "TEJENTE_CHUNKED_LINK_SECONDS" => "63"
    }

    expected = {7_000_000, 90_000_000, 61, 62, 9_000_000, 3, 63, 63}
    assert custody(start(vars, :dev)) == expected
    release = start(vars, :prod)
    assert custody(release) == expected
    # the other overrides of a release are still there
    assert release[:tejente_knowledge][:overrides][:handoff_per_hour] == 30
  end

  test "CU10 CU13 CU6 an invalid value stops the start with the name of the variable" do
    for env <- [:dev, :prod], name <- Settings.custody_variables() do
      error = assert_raise RuntimeError, fn -> start(%{name => "0"}, env) end
      assert error.message =~ name
    end

    for vars <- [
          %{"TEJENTE_CUSTODY_MAX_MB" => "1025"},
          %{"TEJENTE_CUSTODY_DEFAULT_MB" => "26"}
        ] do
      [name] = Map.keys(vars)
      error = assert_raise RuntimeError, fn -> start(vars, :dev) end
      assert error.message =~ name
    end
  end

  test "CU13 CU6 a link lives as long as the configuration says" do
    previous = Application.get_env(:tejente_web, SignedLinks)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, SignedLinks, previous),
        else: Application.delete_env(:tejente_web, SignedLinks)
    end)

    Application.delete_env(:tejente_web, SignedLinks)
    assert SignedLinks.age(:upload) == 1800
    assert SignedLinks.age(:download) == 900
    assert SignedLinks.age(:diagram) == 300
    assert SignedLinks.age(:chunked) == 7200

    Application.put_env(:tejente_web, SignedLinks,
      upload_seconds: 1,
      download_seconds: 1000,
      chunked_seconds: 5000
    )

    assert SignedLinks.age(:chunked) == 5000
    assert SignedLinks.age(:upload) == 1
    token = fn kind -> SignedLinks.url(kind, "acme", %{}) |> String.split("/") |> List.last() end
    upload = token.(:upload)
    download = token.(:download)
    assert {:ok, _} = SignedLinks.verify(:upload, upload)
    Process.sleep(1_100)
    assert {:error, :expired} = SignedLinks.verify(:upload, upload)
    assert {:ok, _} = SignedLinks.verify(:download, download)
  end

  @variable ~r/TEJENTE_(?:CUSTODY_[A-Z_]+|[A-Z]+_LINK_SECONDS)/

  defp variables(file) do
    File.read!(Path.join(@root, file))
    |> then(&Regex.scan(@variable, &1))
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort()
  end

  test "CU10 the upload guide and .env.example hold every variable of the code, and no other" do
    names = Enum.sort(Settings.custody_variables())
    assert variables("docs/FILE_UPLOADS.md") == names
    assert variables(".env.example") == names

    guide = File.read!(Path.join(@root, "docs/FILE_UPLOADS.md"))
    assert guide =~ "not measured"
    assert guide =~ "Formula"
    for size <- ["Small server", "Medium server", "Large server"], do: assert(guide =~ size)
  end
end
