defmodule TejenteWeb.EntityWorkNoticeConfigTest do
  # EN38 (SPRINT-185): the switch of the notice of works in progress, read by runtime.exs as a start would.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Application.Deps

  @name "TEJENTE_ENTITY_WORK_NOTICE"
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

  defp start(value, env) do
    vars = if env == :prod, do: @prod, else: %{}
    before = Map.new([@name | Map.keys(@prod)], &{&1, System.get_env(&1)})

    try do
      System.delete_env(@name)
      System.put_env(vars)
      if value, do: System.put_env(@name, value)
      Config.Reader.read!(@runtime, env: env)[:tejente_knowledge][:overrides]
    after
      for {name, old} <- before,
          do: if(old, do: System.put_env(name, old), else: System.delete_env(name))
    end
  end

  test "EN38 with nothing configured it is on, in development and in a release" do
    assert Deps.default_config().entity_work_notice

    for env <- [:dev, :prod],
        value <- [nil, "", "true"],
        do: assert(start(value, env)[:entity_work_notice] == true)
  end

  test "EN38 `false` turns it off, in development and in a release" do
    for env <- [:dev, :prod], do: assert(start("false", env)[:entity_work_notice] == false)
    # the other overrides of a release are still there
    assert start("false", :prod)[:handoff_per_hour] == 30
  end

  test "EN38 a wrong value turns it off and is warned about by name, never by value" do
    warned =
      ExUnit.CaptureIO.capture_io(:stderr, fn ->
        for env <- [:dev, :prod], do: refute(start("yes-please", env)[:entity_work_notice])
      end)

    assert warned =~ @name
    refute warned =~ "yes-please"
  end
end
