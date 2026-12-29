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
