defmodule Tejente.Knowledge.Test.BrokenClaims do
  @moduledoc "A claim store that fails: a network whose scheduled run crashes."
  def list(_reader, _filter), do: raise("the claim store is down")
end

defmodule Tejente.Knowledge.Test.CrashingNotifier do
  @moduledoc "A notifier that takes the whole run down (not a failed delivery)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Notifier

  @impl true
  def deliver(_scope, _recipient, _notice), do: raise("the notifier crashed")
end

defmodule Tejente.Knowledge.Test.OldAccess do
  @moduledoc "PF13: the access of a shared configuration from before anybody was in the network."
  def resolve(_scope, _id), do: {:error, :unknown_actor}
  def actors(_scope), do: []
  def can_see?(_scope, _actor, _item), do: false
  def role?(_scope, _role), do: false

  @doc "The deps as a round of the scheduler shares them, this old; `current` gives `d`."
  def shared(d), do: %{d | access: __MODULE__, current: fn -> d end}
end

defmodule Tejente.Knowledge.Test.OldOwners do
  @moduledoc "PF13: the areas of a shared configuration from before its owners took over."
  alias Tejente.Knowledge.Test.InMemory.AreaRegistry

  def get(scope, id), do: scope |> AreaRegistry.get(id) |> old()
  def tree(scope, root), do: scope |> AreaRegistry.tree(root) |> Enum.map(&old/1)

  defp old(nil), do: nil
  defp old(area), do: %{area | owner: "role:before", steward: nil}
end

defmodule Tejente.Knowledge.Test.NoAreas do
  @moduledoc "PF13: the areas of a shared configuration from before any of them was created."
  def get(_scope, _id), do: nil
  def tree(_scope, _root), do: []
end

defmodule Tejente.Knowledge.Test.Shared do
  @moduledoc "PF13: the deps a round of the scheduler shares."

  @doc "`d` as it was before `old` changed; asking for the configuration of now gives `now`."
  def before(d, old, now \\ nil), do: struct!(d, [current: fn -> now || d end] ++ old)

  @doc "Shared deps that tell the calling process when the configuration of now is asked for."
  def watched(d) do
    test = self()

    %{
      d
      | current: fn ->
          send(test, :loaded)
          d
        end
    }
  end
end
