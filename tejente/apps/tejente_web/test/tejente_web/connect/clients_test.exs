defmodule TejenteWeb.Connect.ClientsTest do
  # CN1, CN2: the nine clients, the ways each one identifies and what to install.
  use ExUnit.Case, async: true

  # the words of these tests are Spanish: fix the language of the process (I18N3)
  setup do
    Gettext.put_locale(TejenteWeb.Gettext, "es")
    :ok
  end

  alias TejenteWeb.Connect.Clients

  @url "https://tejente.example/n/estudio/mcp"

  test "CN1 there are nine clients, in display order" do
    assert Enum.map(Clients.all(), & &1.id) ==
             ~w(claude chatgpt claude_code codex gemini_cli cursor vscode opencode other)

    assert Enum.all?(Clients.all(), &(is_binary(&1.label) and &1.label != ""))
  end

  test "CN2 Claude and ChatGPT only admit the e-mail entry; the rest admit both" do
    assert Clients.methods("claude") == [:oauth]
    assert Clients.methods("chatgpt") == [:oauth]

    for id <- ~w(claude_code codex gemini_cli cursor vscode opencode other),
        do: assert(Clients.methods(id) == [:oauth, :key])
  end

  test "CN1 every client has an install for the e-mail entry with the address of the network" do
    for %{id: id} <- Clients.all() do
      install = Clients.install(id, :oauth, @url, nil, "estudio")
      assert install.text =~ @url
      assert is_binary(install.where) and is_binary(install.after)
      assert is_boolean(install.confirmed?)
      refute install.text =~ "<tu-clave>"
    end
  end

  test "CN1 every client that takes a key has an install that carries the token or its placeholder" do
    for %{id: id} <- Clients.all(), :key in Clients.methods(id) do
      assert Clients.install(id, :key, @url, nil, "estudio").text =~ "<tu-clave>"

      with_token = Clients.install(id, :key, @url, "ak_abc_secret", "estudio")
      assert with_token.text =~ "ak_abc_secret"
      refute with_token.text =~ "<tu-clave>"
      assert with_token.text =~ @url
    end
  end

  test "CN1 a client with no way for that method has no install" do
    assert Clients.install("claude", :key, @url, nil, "estudio") == nil
    assert Clients.install("nobody", :oauth, @url, nil, "estudio") == nil
  end

  test "CN1 what was not checked says so and the checked lines do not" do
    assert Clients.install("claude_code", :oauth, @url, nil, "estudio").confirmed?
    assert Clients.install("claude_code", :key, @url, nil, "estudio").confirmed?
    assert Clients.install("opencode", :key, @url, nil, "estudio").confirmed?
    refute Clients.install("claude", :oauth, @url, nil, "estudio").confirmed?
    assert Clients.install("vscode", :key, @url, nil, "estudio").confirmed?
  end

  test "CN1 the connector is named after the network in every client" do
    assert Clients.server("estudio") == "estudio-network"

    for %{id: id} <- Clients.all(), id not in ~w(other cursor) do
      assert Clients.install(id, :oauth, @url, nil, "estudio").text =~ "estudio-network"
    end
  end

  test "CN1 the Claude Code line is the one the old screen gave" do
    assert Clients.install("claude_code", :key, @url, "tok", "estudio").text ==
             ~s(claude mcp add --scope user --transport http estudio-network "#{@url}" --header "Authorization: Bearer tok")
  end

  test "CN1 the OpenCode and Cursor configurations are valid JSON with the header" do
    for id <- ~w(opencode cursor) do
      text = Clients.install(id, :key, @url, "tok", "estudio").text
      assert {:ok, json} = Jason.decode(text)
      assert inspect(json) =~ "Bearer tok"
    end
  end
end
