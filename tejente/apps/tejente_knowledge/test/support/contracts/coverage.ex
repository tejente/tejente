defmodule Tejente.Knowledge.Test.Contracts.Coverage do
  @moduledoc """
  What the contract suite covers (CT1, ADR-095).

  The ports are those of `Stores.postgres()` (their `@behaviour`) plus `AccessControl` and `AreaRegistry`, keyed
  by their field of `Deps`. A callback is covered when the suite calls it as `<anything>.<port>.<fun>(...)`,
  directly (`a.d.claims.save(...)`) or through a variable bound to the port in the same function or test
  (`s = a.d.subscriptions`). `problems/3` is pure so a test can feed it a suite with a call removed.
  """

  alias Tejente.Knowledge.Shared.Domain.Ports.{AccessControl, AreaRegistry}

  @type callback :: {port :: atom(), fun :: atom()}
  @type exempt :: %{
          port: atom(),
          funs: [atom()],
          reason: String.t(),
          pending: String.t() | nil
        }

  @suite_glob "test/support/contracts/*.ex"
  @adapter_tests [
    "test/tejente/knowledge/contract_test.exs",
    "test/tejente/knowledge/postgres/contract_test.exs"
  ]

  @doc "The files whose calls count as the suite, relative to the app."
  def suite_files, do: Path.wildcard(@suite_glob) ++ @adapter_tests

  @doc "`port => [behaviour]` for the ports the suite has to cover."
  def ports do
    stores =
      Map.new(Tejente.Knowledge.Infrastructure.Stores.postgres(), fn {key, module} ->
        Code.ensure_loaded!(module)
        {key, Keyword.get(module.module_info(:attributes), :behaviour, [])}
      end)

    Map.merge(stores, %{access: [AccessControl], areas: [AreaRegistry]})
  end

  @doc "Every `{port, fun}` the ports declare as a callback."
  def callbacks(ports \\ ports()) do
    for {port, behaviours} <- ports,
        behaviour <- behaviours,
        {fun, _arity} <- behaviour.behaviour_info(:callbacks),
        into: MapSet.new(),
        do: {port, fun}
  end

  @doc "Every `{port, fun}` the files call."
  def called(files \\ suite_files(), ports \\ Map.keys(ports())) do
    Enum.reduce(files, MapSet.new(), fn file, acc ->
      ast = file |> File.read!() |> Code.string_to_quoted!()
      acc |> MapSet.union(calls(ast, %{}, ports)) |> MapSet.union(scoped_calls(ast, ports))
    end)
  end

  # A variable bound to a port is only known inside the function or test that binds it.
  defp scoped_calls(ast, ports) do
    {_, acc} =
      Macro.prewalk(ast, MapSet.new(), fn
        {kind, _, [_ | _]} = node, acc when kind in [:test, :def, :defp, :setup, :setup_all] ->
          {node, MapSet.union(acc, calls(node, bindings(node, ports), ports))}

        node, acc ->
          {node, acc}
      end)

    acc
  end

  defp bindings(node, ports) do
    {_, found} =
      Macro.prewalk(node, %{}, fn
        {:=, _, [{var, _, ctx}, rhs]} = n, found when is_atom(var) and is_atom(ctx) ->
          case port_of(rhs, %{}, ports) do
            nil -> {n, found}
            port -> {n, Map.put(found, var, port)}
          end

        n, found ->
          {n, found}
      end)

    found
  end

  defp calls(node, vars, ports) do
    {_, acc} =
      Macro.prewalk(node, MapSet.new(), fn
        {{:., _, [receiver, fun]}, _, _} = n, acc when is_atom(fun) ->
          case port_of(receiver, vars, ports) do
            nil -> {n, acc}
            port -> {n, MapSet.put(acc, {port, fun})}
          end

        n, acc ->
          {n, acc}
      end)

    acc
  end

  defp port_of({{:., _, [_, key]}, _, []}, _vars, ports) when is_atom(key),
    do: if(key in ports, do: key)

  defp port_of({var, _, ctx}, vars, _ports) when is_atom(var) and is_atom(ctx),
    do: Map.get(vars, var)

  defp port_of(_other, _vars, _ports), do: nil

  @doc """
  What is wrong with the suite: a callback neither called nor exempt, and an exempt entry that is covered, names
  a callback or a port that does not exist, or has no reason.
  """
  @spec problems(MapSet.t(callback()), MapSet.t(callback()), [exempt()]) :: [String.t()]
  def problems(callbacks, called, exempt) do
    entries = for e <- exempt, fun <- e.funs, do: {{e.port, fun}, e}
    exempt_set = MapSet.new(entries, &elem(&1, 0))

    missing =
      for cb <- Enum.sort(callbacks),
          not MapSet.member?(called, cb),
          not MapSet.member?(exempt_set, cb),
          do: "#{label(cb)} is neither called by the contract suite nor exempt"

    stale =
      for {cb, _entry} <- entries do
        cond do
          not MapSet.member?(callbacks, cb) ->
            "exempt #{label(cb)} is not a callback of its port any more"

          MapSet.member?(called, cb) ->
            "exempt #{label(cb)} is already covered by the suite: remove it from the exempt list"

          true ->
            nil
        end
      end

    blank =
      for e <- exempt, String.trim(e.reason) == "", do: "exempt #{e.port} has no reason"

    missing ++ Enum.reject(stale, &is_nil/1) ++ blank
  end

  defp label({port, fun}), do: "#{port}.#{fun}"
end
