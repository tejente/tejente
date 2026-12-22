defmodule Tejente.Knowledge.SecretStatesTest do
  # OS27, OS29: a stored state or action is read back by the store's own clauses. Turning the text into an
  # atom that happens to exist fails on a node where no other module that names it has been loaded yet, so
  # each store must name every one of them itself.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Secrets.Infrastructure.{EctoSecretRequestStore, EctoSecretStore}

  @actions ~w(created requested opened pin_failed pasted collected cancelled expired)a

  defp atoms_of(module) do
    {:ok, {^module, [atoms: atoms]}} = :beam_lib.chunks(:code.which(module), [:atoms])
    MapSet.new(atoms, fn {_index, atom} -> atom end)
  end

  defp missing(module, wanted), do: Enum.reject(wanted, &MapSet.member?(atoms_of(module), &1))

  test "OS27 the store of requests names every state it can read" do
    assert missing(EctoSecretRequestStore, ~w(waiting pasted revealed cancelled expired)a) == []
  end

  test "OS29 the store of sent secrets names every state and audit action it can read" do
    assert missing(EctoSecretStore, ~w(pending collected cancelled expired)a ++ @actions) == []
  end

  test "OS27 OS29 neither store turns text into atoms" do
    for module <- [EctoSecretRequestStore, EctoSecretStore] do
      {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(:code.which(module), [:imports])

      refute Enum.any?(imports, fn {m, f, _} ->
               m in [String, :erlang] and
                 f in [:to_existing_atom, :to_atom, :binary_to_existing_atom, :binary_to_atom]
             end),
             inspect(module)
    end
  end
end
