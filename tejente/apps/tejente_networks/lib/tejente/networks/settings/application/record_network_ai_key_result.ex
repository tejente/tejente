defmodule Tejente.Networks.Settings.Application.RecordNetworkAiKeyResult do
  @moduledoc """
  AIK4: whether the key of a network still pays its calls, for its administrators to see. Only for the system
  actor. `input`: `actor`, `network`, `revision` (of the key used) and `result`: `:ok` or `{:failed, reason}`.
  """
  @reasons ~w(rejected_key no_credit refused)a

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}, result: :ok} = input, deps),
    do: deps.ai_keys.clear_failure(input.network, input.revision)

  def run(%{actor: %{kind: :system}, result: {:failed, reason}} = input, deps)
      when reason in @reasons do
    deps.ai_keys.mark_failed(
      input.network,
      input.revision,
      deps.clock.utc_now(),
      Atom.to_string(reason)
    )
  end

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
