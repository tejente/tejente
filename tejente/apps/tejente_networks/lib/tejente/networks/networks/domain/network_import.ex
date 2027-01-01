defmodule Tejente.Networks.Networks.Domain.NetworkImport do
  @moduledoc """
  One import of a whole network (ADR-158): asked by the instance account, uploaded in parts, then done by a
  server that holds its lease. It is `:uploading`, `:queued` once the e-mail of the administrator is given,
  `:running` while a server writes, `:activated` once the network is open and its indexes are still to be built,
  and ends `:done`, `:failed` or `:cancelled`. `epoch` grows each time a server takes it, so that one that
  lost it writes nothing more (NI9).

  Of a protected file (ADR-160), `protection` counts the passwords tried (`"attempts"`) and keeps, until the job
  is over, what opens it (`"lock"`, the derived key sealed by who derived it). Pure.
  """
  alias Tejente.Networks.Shared.Domain.Identity

  @derive {Inspect, except: [:protection]}
  @enforce_keys [:id, :request_id, :requested_by, :state, :size]
  defstruct [
    :id,
    :request_id,
    :requested_by,
    :state,
    :size,
    :email,
    :requested_network_id,
    :network_id,
    :administrator,
    :holder,
    :lease_until,
    :failure,
    :detail,
    :progress,
    :inserted_at,
    :updated_at,
    :protection,
    epoch: 0,
    upload_removed: false
  ]

  @type state :: :uploading | :queued | :running | :activated | :done | :failed | :cancelled
  @type t :: %__MODULE__{}

  # parts of one size, so that a part sent again replaces itself
  @part_size 8 * 1_048_576
  @abandoned_seconds 86_400
  # wrong passwords after which the file is removed
  @max_attempts 10
  # states in which nothing will open the file again
  @opened [:activated, :done, :failed, :cancelled]
  @request ~r/\A[A-Za-z0-9_-]{1,100}\z/

  def part_size, do: @part_size
  def abandoned_seconds, do: @abandoned_seconds
  def parts(%__MODULE__{size: size}), do: div(size + @part_size - 1, @part_size)

  @doc "The size of part `number` of the upload, or nil when it has no such part."
  @spec part_size(t(), term()) :: pos_integer() | nil
  def part_size(%__MODULE__{size: size} = job, number) when is_integer(number) do
    parts = parts(job)

    cond do
      number < 1 or number > parts -> nil
      number < parts -> @part_size
      true -> size - (parts - 1) * @part_size
    end
  end

  def part_size(_job, _number), do: nil

  def max_attempts, do: @max_attempts

  @doc "The passwords tried on the file."
  def attempts(%__MODULE__{protection: %{"attempts" => n}}), do: n
  def attempts(%__MODULE__{}), do: 0

  @doc "NI27: whether `principal` is the account that began the import, the only one a protected file is of."
  def begun_by?(%__MODULE__{requested_by: requested_by}, principal), do: requested_by == principal

  @doc "What opens the file, or nil."
  def lock(%__MODULE__{protection: %{"lock" => lock}}), do: lock
  def lock(%__MODULE__{}), do: nil

  @doc "NI25: a job keeps what opens its file only while it may still have to."
  @spec shed(t()) :: t()
  def shed(%__MODULE__{state: state, protection: %{} = protection} = job) when state in @opened,
    do: %{job | protection: Map.delete(protection, "lock")}

  def shed(%__MODULE__{} = job), do: job

  def request_id?(id), do: is_binary(id) and Regex.match?(@request, id)

  def email(value) when is_binary(value) do
    email = String.trim(value)

    if Identity.email?(email),
      do: {:ok, email},
      else: :error
  end

  def email(_), do: :error

  @doc """
  NI11: the `members` of a package as they are taken. A network of before this rule may hold a member who waits
  under the e-mail or the name of one who joined: the one who joined keeps them, and who waits keeps their
  actor id, which history names, without that e-mail or name.
  """
  @spec settle([map()]) :: [map()]
  def settle(members) do
    {waiting, joined} = Enum.split_with(members, &(&1["waiting"] == true))
    emails = held(joined, ["email"])
    names = held(joined, ["actor_id", "name"])

    Enum.map(members, fn member ->
      if member in waiting,
        do: member |> yield("email", emails) |> yield("name", names),
        else: member
    end)
  end

  defp held(members, fields) do
    for member <- members,
        field <- fields,
        is_binary(member[field]),
        into: MapSet.new(),
        do: String.downcase(member[field])
  end

  defp yield(member, field, held) do
    value = member[field]

    if is_binary(value) and MapSet.member?(held, String.downcase(value)),
      do: Map.put(member, field, nil),
      else: member
  end

  @doc "Whether the job is over."
  def ended?(%__MODULE__{state: state}), do: state in [:done, :failed, :cancelled]

  @doc """
  Who the administrator is among the `members` of a package (NI10): the member of that e-mail keeps their actor
  id; otherwise a new actor named after the e-mail, that no member nor reserved name has.
  """
  @spec administrator([map()], [String.t()], String.t()) :: {:member, map()} | {:new, String.t()}
  def administrator(members, reserved, email) do
    wanted = String.downcase(email)

    case Enum.find(members, &(is_binary(&1["email"]) and String.downcase(&1["email"]) == wanted)) do
      nil ->
        taken =
          Enum.flat_map(members, &[&1["actor_id"], &1["name"]])
          |> Enum.concat(reserved)
          |> Enum.reject(&is_nil/1)
          |> MapSet.new(&String.downcase/1)

        {:new, free(slug(wanted), taken, 1)}

      member ->
        {:member, member}
    end
  end

  defp slug(email) do
    name =
      email
      |> String.split("@")
      |> hd()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> String.slice(0, 40)

    if name in ["", "system", "instance-admin"], do: "admin", else: name
  end

  defp free(base, taken, n) do
    candidate = if n == 1, do: base, else: "#{base}-#{n}"
    if MapSet.member?(taken, candidate), do: free(base, taken, n + 1), else: candidate
  end
end
