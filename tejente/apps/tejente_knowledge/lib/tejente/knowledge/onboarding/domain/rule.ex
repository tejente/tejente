defmodule Tejente.Knowledge.Onboarding.Domain.Rule do
  @moduledoc """
  OG3–OG5 (ADR-130). Where a network is goes by how many people got an answered search; what `whoami` may offer
  goes by who asks, two dates and what they answered before. Nothing of this is stored.
  """

  @admin_days 30
  @member_days 14
  @day_seconds 86_400

  @type stage :: :first_answer | :second_person | :done
  @type choice :: %{read_at: DateTime.t() | nil, declined_at: DateTime.t() | nil} | nil
  @type subject :: %{
          admin?: boolean(),
          kind: atom(),
          joined_at: DateTime.t() | nil,
          network_created_at: DateTime.t() | nil,
          now: DateTime.t()
        }

  @spec stage(non_neg_integer()) :: stage()
  def stage(0), do: :first_answer
  def stage(1), do: :second_person
  def stage(people) when people > 1, do: :done

  @doc """
  `:result` (an administrator, offered the next result), `:orientation` (who joined) or `:none`. A member of kind
  agent is offered nothing, and neither is who declined; an administrator goes only by the age of the network.
  """
  @spec offer(subject(), choice()) :: :result | :orientation | :none
  def offer(%{kind: :agent}, _choice), do: :none
  def offer(_subject, %{declined_at: %DateTime{}}), do: :none

  def offer(%{admin?: true} = s, _choice),
    do: if(within?(s.network_created_at, s.now, @admin_days), do: :result, else: :none)

  def offer(_subject, %{read_at: %DateTime{}}), do: :none

  def offer(s, _choice),
    do: if(within?(s.joined_at, s.now, @member_days), do: :orientation, else: :none)

  # the last day counts to the second
  defp within?(nil, _now, _days), do: false
  defp within?(from, now, days), do: DateTime.diff(now, from, :second) <= days * @day_seconds
end
