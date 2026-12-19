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
