defmodule Tejente.Networks.Networks.Application.Imports do
  @moduledoc """
  What the instance account does with its imports of whole networks (NI1): see them, give the e-mail of the
  administrator and cancel one. Asked again who it is on every call.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias Tejente.Shared.{Actor, Authorization}

  @permission Permissions.fetch!("networks.network.import")

  @doc "Only a person signed in who holds the permission: never a key."
  def authorize(%Actor{kind: :user} = actor), do: Authorization.authorize(actor, @permission)
  def authorize(_actor), do: {:error, {:forbidden, @permission}}

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]), do: {:ok, deps.imports.list()}
  end

  @spec get(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def get(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]), do: find(deps, input[:id])
  end

  @doc "`:ok`, or why `email` cannot be the administrator of an import; `platform?` as for `submit/2`."
  @spec check_administrator(map()) :: :ok | {:error, term()}
  def check_administrator(input) do
    with :ok <- authorize(input[:actor]),
         {:ok, _} <- email(input[:email]),
         do: eligible(input[:platform?])
  end

  @doc """
  The upload is complete: `email` is the administrator's and `platform?` says whether it is of a platform
  account, which is refused (AUTH21). `network_id` gives another id than the package's. The import is queued.
  `protected?` says the file has a password: then, or once a password was tried on it, only the account that
  began it hands it over, and only opened (NI27).
  """
  @spec submit(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def submit(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]),
         {:ok, email} <- email(input[:email]),
         :ok <- eligible(input[:platform?]),
         {:ok, network} <- requested(input[:network_id]) do
      change(deps, input[:id], [:uploading], &queued(&1, input, email, network))
    end
  end

  defp queued(job, input, email, network) do
    with :ok <- handed_over(job, input) do
      # whoever was looking at the upload has nothing to do with the import
      {:ok,
       %{job | state: :queued, email: email, requested_network_id: network, lease_until: nil}}
    end
  end

  @doc "A part arrived: the upload is abandoned a day after the last one (NI14)."
  @spec touch(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def touch(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]),
         do: change(deps, input[:id], [:uploading], &{:ok, &1})
  end

  @doc """
  Counts a try of a password before it is looked at, so that tries at once are all counted (NI25).
  """
  @spec attempt(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def attempt(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]) do
      change(deps, input[:id], [:uploading], &counted(&1, input))
    end
  end

  defp counted(job, input) do
    tried = NetworkImport.attempts(job)

    with :ok <- begun_by(job, input) do
      if tried < NetworkImport.max_attempts(),
        do: {:ok, protection(job, "attempts", tried + 1)},
        else: {:error, :too_many_passwords}
    end
  end

  @doc "Keeps what opens the file; the try that found it is not counted."
  @spec unlock(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def unlock(%{lock: %{} = lock} = input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]) do
      change(deps, input[:id], [:uploading], &unlocked(&1, input, lock))
    end
  end

  defp unlocked(job, input, lock) do
    with :ok <- begun_by(job, input) do
      job = protection(job, "attempts", max(NetworkImport.attempts(job) - 1, 0))
      {:ok, protection(job, "lock", lock)}
    end
  end

  @doc "NI25: too many wrong passwords. The import fails and its file is to be removed."
  @spec give_up(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def give_up(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]) do
      change(deps, input[:id], [:uploading], &failed(&1, input))
    end
  end

  defp failed(job, input) do
    with :ok <- begun_by(job, input),
         do: {:ok, %{job | state: :failed, failure: "password_attempts", lease_until: nil}}
  end

  # NI27: a protected file is of the account that began its upload
  defp begun_by(job, input) do
    if NetworkImport.begun_by?(job, Actor.principal_id(input.actor)),
      do: :ok,
      else: {:error, :not_requester}
  end

  # `protection` is there once a password was tried, whatever the parts hold now
  defp handed_over(%{protection: protection} = job, input) do
    protected? = input[:protected?] == true

    cond do
      not protected? and is_nil(protection) -> :ok
      begun_by(job, input) != :ok -> {:error, :not_requester}
      protected? and is_nil(NetworkImport.lock(job)) -> {:error, :password_required}
      true -> :ok
    end
  end

  defp protection(job, key, value),
    do: %{job | protection: Map.put(job.protection || %{}, key, value)}

  @doc "Stops one that no server has begun."
  @spec cancel(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def cancel(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]) do
      change(deps, input[:id], [:uploading, :queued], &{:ok, %{&1 | state: :cancelled}})
    end
  end

  @doc "Has the indexes of an imported network that were left unfinished built again."
  @spec reindex(map(), map()) :: {:ok, NetworkImport.t()} | {:error, term()}
  def reindex(input, deps \\ deps()) do
    with :ok <- authorize(input[:actor]) do
      change(deps, input[:id], [:done], fn
        %{detail: detail} = job when detail in ["indexing_failed", "no_model"] ->
          {:ok, %{job | state: :activated, detail: nil, holder: nil, lease_until: nil}}

        _ ->
          {:error, :nothing_to_index}
      end)
    end
  end

  defp change(deps, id, states, fun) do
    deps.transaction.run(fn ->
      case is_binary(id) && deps.imports.lock(id) do
        %NetworkImport{} = job ->
          apply_change(deps, job, states, fun)

        _ ->
          {:error, {:not_found, NetworkImport, id}}
      end
    end)
  end

  defp apply_change(deps, %{state: state} = job, states, fun) do
    if state in states do
      with {:ok, next} <- fun.(job),
           :ok <- deps.imports.update(next),
           do: {:ok, next}
    else
      {:error, {:invalid_transition, state}}
    end
  end

  defp find(deps, id) do
    case is_binary(id) && deps.imports.get(id) do
      %NetworkImport{} = job -> {:ok, job}
      _ -> {:error, {:not_found, NetworkImport, id}}
    end
  end

  defp email(value) do
    case NetworkImport.email(value) do
      {:ok, email} -> {:ok, email}
      :error -> {:error, {:invalid, NetworkImport, :email}}
    end
  end

  defp eligible(false), do: :ok
  defp eligible(_), do: {:error, :account_not_eligible}

  defp requested(id) when id in [nil, ""], do: {:ok, nil}

  defp requested(id) do
    with {:ok, id} <- Lifecycle.parse_id(id), do: {:ok, id.value}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
