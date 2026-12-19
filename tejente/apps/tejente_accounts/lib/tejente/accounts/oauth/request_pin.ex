defmodule Tejente.Accounts.OAuth.RequestPin do
  @moduledoc """
  OA2, OA3: an agent asked to connect and the person gives their e-mail on the authorization page.
  `input`: `email`, `network`, `client_name` (what the agent says it is), `scopes` and `ip`.

  Returns `{:ok, %{request_id, delivery}}` where `delivery` is `nil` unless the PIN was created: the web
  sends the mail from it, after this use case returned, and never puts the PIN anywhere else.

  The answer is the same for an address nobody owns, for a person who is not a member of the network
  and for a request over the limits (3 PINs per address and hour, 10 per IP and hour): a `request_id`
  and no delivery. Nothing here says which one it was, so the page cannot be used to find out who is
  a member of what.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.OAuth.Pin
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Domain.Email

  @per_email 3
  @per_ip 10
  @window_seconds 3600

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, request} <- request(input) do
      now = deps.clock.utc_now()

      case eligible(request, deps, now) do
        {:ok, user_id} -> create(request, user_id, deps, now)
        :ignore -> {:ok, %{request_id: Ecto.UUID.generate(), delivery: nil}}
      end
    end
  end

  defp request(input) do
    email = String.downcase(String.trim(to_string(input[:email] || "")))
    network = String.trim(to_string(input[:network] || ""))
    client = String.trim(to_string(input[:client_name] || ""))
    scopes = input[:scopes] |> List.wrap() |> Enum.map(&to_string/1) |> Enum.uniq()

    if email == "" or network == "" or client == "" or scopes == [],
      do: {:error, {:invalid, __MODULE__, :request}},
      else:
        {:ok,
         %{
           email: email,
           network: network,
           client_name: String.slice(client, 0, 120),
           scopes: scopes,
           ip_hash: Pin.ip_hash(input[:ip])
         }}
  end

  defp eligible(request, deps, now) do
    since = DateTime.add(now, -@window_seconds, :second)

    with {:ok, email} <- Email.new(request.email),
         %{} = user <- deps.users.search_by_email(email),
         user_id = UserId.value(user.id),
         true <- deps.members.member?(user_id, request.network),
         true <- deps.repository.count_pins(:email, request.email, since) < @per_email,
         true <- under_ip_limit?(deps, request.ip_hash, since) do
      {:ok, user_id}
    else
      _ -> :ignore
    end
  end

  defp under_ip_limit?(_deps, nil, _since), do: true

  defp under_ip_limit?(deps, ip, since),
    do: deps.repository.count_pins(:ip_hash, ip, since) < @per_ip

  defp create(request, user_id, deps, now) do
    {pin, salt, hash} = Pin.generate()
    id = Ecto.UUID.generate()
    expires_at = DateTime.add(now, Pin.ttl_seconds(), :second)

    :ok =
      deps.repository.insert_pin(%{
        id: id,
        email: request.email,
        user_id: user_id,
        network_id: request.network,
        client_name: request.client_name,
        scopes: request.scopes,
        salt: salt,
        pin_hash: hash,
        ip_hash: request.ip_hash,
        expires_at: expires_at,
        inserted_at: now
      })

    {:ok,
     %{
       request_id: id,
       delivery: %{
         to: request.email,
         pin: pin,
         expires_at: expires_at,
         network: request.network,
         client_name: request.client_name,
         scopes: request.scopes
       }
     }}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
