defmodule Tejente.Networks.Networks.Application.RunImport do
  @moduledoc """
  What the server that does an import asks of `networks` (ADR-158), for the system actor only. It takes a lease,
  reserves the id, and at the end makes the network exist in one transaction: its rows, the members who wait and
  the invitation of its administrator (NI10, NI11). Every step is refused, `:lost`, to who does not hold the
  import any more (NI9).
  """
  alias Tejente.Networks.AdminLog.Domain, as: AdminLog
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.ImportCheck
  alias Tejente.Networks.Networks.Domain.{Network, NetworkId, NetworkImport}
  alias Tejente.Shared.Actor

  @lease_seconds 120
  @admin_role "role:admin"
  @instance_admin "instance-admin"

  def lease_seconds, do: @lease_seconds

  @doc "One import with work to do, taken for `holder`, or nil."
  def claim(%Actor{kind: :system}, holder, deps \\ deps()),
    do: deps.imports.claim(holder, deps.clock.utc_now(), @lease_seconds)

  @doc "The job as it is stored, while this server still holds it: whatever its state."
  @spec current(NetworkImport.t(), map()) :: {:ok, NetworkImport.t()} | :lost
  def current(%NetworkImport{} = held, deps \\ deps()) do
    in_transaction(deps, fn -> owned(deps, held, &{:ok, &1}) end)
  end

  @doc "Keeps the lease of a job that has not ended, for the heartbeat of the server that holds it."
  @spec renew(NetworkImport.t(), map()) :: {:ok, NetworkImport.t()} | :lost
  def renew(%NetworkImport{} = held, deps \\ deps()) do
    in_transaction(deps, fn -> owned(deps, held, &store(deps, &1, %{})) end)
  end

  @doc "Keeps the lease and writes `changes` on the job, which is still in the state this server left it."
  @spec update(NetworkImport.t(), map(), map()) :: {:ok, NetworkImport.t()} | :lost
  def update(%NetworkImport{} = held, changes \\ %{}, deps \\ deps()) do
    in_transaction(deps, fn -> holding(deps, held, &store(deps, &1, changes)) end)
  end

  @doc "Why the rows of `networks` of a package cannot be taken, or `:ok`."
  def check(network, collections, deps \\ deps()) do
    with :ok <- deps.import_rows.check(network, collections),
         do: ImportCheck.run(collections, deps.area_validator)
  end

  @doc "Takes the id `network` for this import: `:taken` when anything has it."
  @spec reserve(NetworkImport.t(), String.t(), String.t(), map()) ::
          {:ok, NetworkImport.t()} | :taken | :lost
  def reserve(%NetworkImport{} = held, network, name, deps \\ deps()) do
    {:ok, id} = NetworkId.new(network)

    in_transaction(deps, fn ->
      holding(deps, held, &take(deps, &1, id, name, network))
    end)
  end

  defp take(deps, job, id, name, network) do
    case deps.repository.reserve(id, name, job.id) do
      :ok -> store(deps, job, %{network_id: network, state: :running})
      :taken -> {:error, :taken}
    end
  end

  @doc """
  The network exists, in one step: `collections` are the lines of `networks` of the package. Returns the job and
  the invitation of the administrator with its token, or `:platform_account` (AUTH21).
  """
  def activate(%NetworkImport{} = held, collections, platform?, deps \\ deps()) do
    result =
      in_transaction(deps, fn ->
        holding(deps, held, &unless_platform(deps, &1, collections, platform?))
      end)

    with {:ok, {job, invitation, token}} <- result, do: {:ok, job, invitation, token}
  end

  defp unless_platform(_deps, _job, _collections, true), do: {:error, :platform_account}
  defp unless_platform(deps, job, collections, false), do: open(deps, job, collections)

  defp open(deps, job, collections) do
    {:ok, id} = NetworkId.new(job.network_id)
    [row] = collections["networks.networks"]

    members =
      collections |> Map.get("networks.memberships", []) |> NetworkImport.settle()

    reserved =
      collections |> Map.get("networks.reserved_actors", []) |> Enum.map(& &1["actor_id"])

    :ok =
      deps.repository.materialize(id, job.id, %{
        name: row["name"],
        inserted_at: time(row["inserted_at"]) || deps.clock.utc_now(),
        onboarding_ended_at: time(row["onboarding_ended_at"])
      })

    :ok = deps.import_rows.write(id.value, collections)
    {actor_id, members} = administrator(members, reserved, job.email)
    :ok = deps.import_rows.await(id.value, members)

    {:ok, invitation, token} = invitation(deps, id.value, job.email, actor_id, members)
    :ok = deps.invitations.save(invitation)
    :ok = log(deps, invitation)

    {network, events} = Network.create(id, row["name"])
    :ok = Tejente.Shared.UseCase.save_and_publish(deps, network, events)
    {:ok, job} = store(deps, job, %{state: :activated, administrator: actor_id})
    {:ok, {job, invitation, token}}
  end

  # a member of the package keeps their actor id, and from now on is its administrator
  defp administrator(members, reserved, email) do
    case NetworkImport.administrator(members, reserved, email) do
      {:new, actor_id} ->
        {actor_id, members}

      {:member, member} ->
        admin = %{
          member
          | "admin" => true,
            "roles" => Enum.uniq((member["roles"] || []) ++ [@admin_role]),
            "role_until" => Map.delete(member["role_until"] || %{}, @admin_role)
        }

        {member["actor_id"],
         Enum.map(members, &if(&1["actor_id"] == member["actor_id"], do: admin, else: &1))}
    end
  end

  # the roles that end are given on joining, with their end (`AcceptInvitation`)
  defp invitation(deps, network, email, actor_id, members) do
    member = Enum.find(members, &(&1["actor_id"] == actor_id))

    Invitation.issue(
      %{
        network_id: network,
        email: email,
        actor_id: actor_id,
        kind: kind(member),
        roles: (member && member["roles"]) || [@admin_role],
        admin: true,
        created_by: @instance_admin
      },
      deps.clock.utc_now()
    )
  end

  defp kind(%{"kind" => "agent"}), do: :agent
  defp kind(_), do: :person

  defp log(deps, invitation) do
    AdminLog.record(deps, invitation.network_id, %{
      event: "invitation.sent",
      by: @instance_admin,
      on: invitation.actor_id,
      at: deps.clock.utc_now(),
      detail: %{
        "invitationId" => invitation.id,
        "kind" => to_string(invitation.kind),
        "roles" => invitation.roles,
        "admin" => true
      }
    })
  end

  @doc """
  A new link for the administrator of an imported network who has not joined: the earlier one stops working.
  For the instance account, which sees the link only where no mail goes out.
  """
  def reissue(%{actor: actor, id: id}, deps \\ deps()) do
    with :ok <- Tejente.Networks.Networks.Application.Imports.authorize(actor),
         %NetworkImport{state: state, network_id: network} = job
         when state in [:activated, :done] <- deps.imports.get(id),
         {:ok, network_id} <- NetworkId.new(network) do
      deps.transaction.run(fn ->
        _locked = deps.repository.lock(network_id)
        link_again(deps, job, network)
      end)
    else
      {:error, _} = error -> error
      _ -> {:error, {:not_found, NetworkImport, id}}
    end
  end

  defp link_again(deps, job, network) do
    pending =
      Enum.find(
        deps.invitations.list(network),
        &(&1.actor_id == job.administrator and &1.created_by == @instance_admin and
            &1.status == :pending)
      )

    case pending do
      nil ->
        {:error, :first_admin_not_needed}

      invitation ->
        {invitation, token} = Invitation.reissue(invitation, deps.clock.utc_now())
        :ok = deps.invitations.update(invitation)
        {:ok, %{invitation: invitation, token: token}}
    end
  end

  @doc "Frees the id a failed import had reserved; only its holder."
  def release(%NetworkImport{} = held, deps \\ deps()) do
    in_transaction(deps, fn ->
      holding(deps, held, &free(deps, &1))
    end)
  end

  defp free(deps, job) do
    with network when is_binary(network) <- job.network_id,
         {:ok, id} <- NetworkId.new(network),
         do: :ok = deps.repository.release(id, job.id)

    {:ok, job}
  end

  # `:lost` and `:taken` are answers of their own; the transaction rolls back on both
  defp in_transaction(deps, fun) do
    case deps.transaction.run(fun) do
      {:error, reason} when reason in [:lost, :taken] -> reason
      other -> other
    end
  end

  # the row of the job is locked, still of this server and in the state it was: a cancel that came meanwhile, or
  # any other change, refuses whatever follows (NI9)
  defp holding(deps, held, fun) do
    owned(deps, held, fn
      %NetworkImport{state: state} = job when state == held.state -> fun.(job)
      _ -> {:error, :lost}
    end)
  end

  defp owned(deps, held, fun) do
    case deps.imports.lock(held.id) do
      %NetworkImport{holder: holder, epoch: epoch} = job
      when holder == held.holder and epoch == held.epoch ->
        fun.(job)

      _ ->
        {:error, :lost}
    end
  end

  defp store(deps, job, changes) do
    next =
      job
      |> struct!(changes)
      |> Map.put(:lease_until, DateTime.add(deps.clock.utc_now(), @lease_seconds))

    :ok = deps.imports.update(next)
    {:ok, next}
  end

  defp time(nil), do: nil

  # a column with no time zone travels without its offset
  defp time(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _} -> usec(at)
      {:error, :missing_offset} -> time(iso <> "Z")
      _ -> nil
    end
  end

  defp usec(at), do: %{at | microsecond: {elem(at.microsecond, 0), 6}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
