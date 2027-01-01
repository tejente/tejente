defmodule TejenteWeb.Directory do
  @moduledoc """
  The member directory as the edge shows it (ADR-044): the members of `networks` with, when the
  network says so, the e-mails of their accounts. The two contexts never call each other: they
  are composed here.
  """
  alias Tejente.Accounts.ApiKeys.Application.ListAgents
  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Shared.Actor

  @doc "The members as anyone in the network sees them: no user ids, e-mails only if turned on."
  @spec public(Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def public(actor, network) do
    with {:ok, directory} <- ListDirectory.run(%{actor: actor, network: network}) do
      emails = if directory.show_member_emails, do: emails(directory.members), else: %{}
      agents = agents(network, directory.members)
      {:ok, %{members: Enum.map(directory.members, &entry(&1, emails, agents))}}
    end
  end

  @doc """
  The members as an admin of the network sees them (SPRINT-040): the directory with every e-mail, plus the
  admin flag, when each joined and when its roles end, from `records` (`ListMembers`). No user ids.
  """
  @spec admin([map()], [map()], String.t()) :: [map()]
  def admin(members, records, network) do
    emails = emails(members)
    agents = agents(network, members)
    records = Map.new(records, &{&1.actor_id, &1})

    for member <- members, record = records[member.actor_id] do
      member
      |> entry(emails, agents)
      |> Map.merge(Map.take(record, [:admin, :joined_at, :role_until]))
    end
  end

  defp entry(member, emails, agents) do
    offered = Map.get(agents, member.user_id, [])

    member
    |> Map.take([:name, :actor_id, :kind, :roles])
    |> Map.put(:agents, Enum.map(offered, & &1.name))
    |> Map.put(:agent_refs, Enum.map(offered, &Map.take(&1, [:id, :name])))
    |> with_email(emails[member.user_id])
  end

  defp with_email(entry, nil), do: entry
  defp with_email(entry, email), do: Map.put(entry, :email, email)

  @doc "`%{user_id => [%{id, name}]}`: the agents these members offer in the network."
  @spec agents(String.t(), [map()]) :: %{String.t() => [map()]}
  def agents(network, members) do
    {:ok, agents} =
      ListAgents.run(%{
        actor: Actor.system(),
        network: network,
        user_ids: Enum.map(members, & &1.user_id)
      })

    agents
  end

  @doc """
  Turns the names and e-mails of `share_with` and `unshare` into actor ids (MB8). Roles pass
  as they are. An address of no account and one of somebody outside the network are refused
  alike; an unknown name is left for the core to refuse.
  """
  @spec resolve_recipients(Actor.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def resolve_recipients(actor, network, cmd) do
    case Map.take(cmd, [:share_with, :unshare]) do
      empty when empty == %{} -> {:ok, cmd}
      given -> resolve(actor, network, cmd, given)
    end
  end

  defp resolve(actor, network, cmd, given) do
    with {:ok, %{members: members}} <- ListDirectory.run(%{actor: actor, network: network}) do
      addresses = addresses(members, given)

      {:ok,
       Enum.reduce(given, cmd, fn {key, names}, cmd ->
         Map.put(cmd, key, Enum.map(names, &recipient(&1, members, addresses)))
       end)}
    end
  catch
    {:unknown_recipient, name} ->
      {:error, DomainError.new(:unknown_recipient, "#{name} is not a member of this network")}
  end

  # E-mails are only read when one was given.
  defp addresses(members, given) do
    if given |> Map.values() |> Enum.concat() |> Enum.any?(&String.contains?(&1, "@")) do
      by_user = emails(members)
      Map.new(members, &{String.downcase(by_user[&1.user_id] || ""), &1.actor_id})
    else
      %{}
    end
  end

  defp recipient("role:" <> _ = role, _members, _addresses), do: role

  defp recipient(name, members, addresses) do
    wanted = String.downcase(String.trim(name))

    if String.contains?(wanted, "@"),
      do: addresses[wanted] || throw({:unknown_recipient, name}),
      else: by_name(members, wanted) || name
  end

  defp by_name(members, wanted) do
    Enum.find_value(members, fn m ->
      if wanted in [String.downcase(m.name), String.downcase(m.actor_id)], do: m.actor_id
    end)
  end

  @doc "The members with their user ids, for the edge only."
  @spec members(Actor.t(), String.t()) :: {:ok, [map()]} | {:error, term()}
  def members(actor, network) do
    with {:ok, %{members: members}} <- ListDirectory.run(%{actor: actor, network: network}),
         do: {:ok, members}
  end

  @doc "`%{actor_id => name}` of the members, for a screen; empty when the actor cannot read them."
  @spec names(Actor.t() | nil, String.t()) :: %{String.t() => String.t()}
  def names(actor, network) do
    case ListDirectory.run(%{actor: actor, network: network}) do
      {:ok, %{members: members} = directory} ->
        # those of an imported network who wait are named in its history (ADR-158)
        Map.new(members ++ Map.get(directory, :awaiting, []), &{&1.actor_id, &1.name})

      _ ->
        %{}
    end
  end

  @doc "`%{user_id => email}` of these members."
  @spec emails([map()]) :: %{String.t() => String.t()}
  def emails(members) do
    {:ok, emails} =
      FindEmails.run(%{actor: Actor.system(), user_ids: Enum.map(members, & &1.user_id)})

    emails
  end
end
