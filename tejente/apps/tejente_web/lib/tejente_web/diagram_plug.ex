defmodule TejenteWeb.DiagramPlug do
  @moduledoc """
  `GET /n/:network/diagrams/:token` (DG10, ADR-090): the picture a signed link names, drawn when it is
  opened. Nothing but the token grants it, and what stands behind the token is checked again: the person is
  still the same member, the key is alive and still holds the permissions, and sees what it asks for.
  """
  @behaviour Plug

  import Plug.Conn

  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias Tejente.Shared.Authorization
  alias TejenteWeb.{Composition, Diagrams, Listen, SignedLinks}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "GET", path_info: ["n", network, "diagrams", token]} = conn, _opts),
    do: conn |> serve(network, token) |> halt()

  def call(conn, _opts), do: conn

  defp serve(conn, network, token) do
    with {:ok, claims} <- claims(network, token),
         {:ok, session} <- session(claims),
         :ok <- permitted(session, claims.kind),
         params = Map.put(Map.get(claims, :params, %{}), :id, claims.id),
         {:ok, %{png: png}} <-
           Diagrams.picture(session, claims.kind, params, claims.language) do
      conn
      |> put_resp_header("content-type", "image/png")
      |> put_resp_header("content-disposition", "inline")
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("cache-control", "no-store")
      |> send_resp(200, png)
    else
      {:error, %DomainError{code: code, message: message}} ->
        error(conn, status(code), to_string(code), message)

      {:error, status, code, message} ->
        error(conn, status, code, message)
    end
  end

  defp claims(network, token) do
    case SignedLinks.verify(:diagram, token) do
      {:ok, %{network: ^network} = claims} -> {:ok, claims}
      _ -> invalid()
    end
  end

  # Somebody removed, or a key revoked, since the link was made gets nothing.
  defp session(claims) do
    with {:ok, %{actor: %{id: actor}} = member} <-
           ResolveMember.run(%{user_id: claims.user_id, network: claims.network}),
         true <- actor == claims.actor,
         {:ok, key} <- Listen.key(claims.key_id, claims.user_id, claims.network),
         {:ok, config, _status} <- Composition.load_config(claims.network) do
      deps =
        Composition.deps(claims.network, config,
          caller: Composition.caller(member, key),
          acting: {actor, key}
        )

      {:ok, %{deps: deps, member_id: actor, actor: key, network: claims.network}}
    else
      _ -> invalid()
    end
  end

  defp permitted(session, kind) do
    case Enum.find(Diagrams.permissions(kind), &(not Authorization.allowed?(session.actor, &1))) do
      nil -> :ok
      permission -> {:error, 403, "forbidden", "This API key does not hold #{permission}"}
    end
  end

  defp invalid, do: {:error, 403, "invalid_link", "This link is not valid or has expired"}

  defp status(code) when code in [:not_found, :area_not_found], do: 404
  defp status(:render_busy), do: 503
  defp status(_), do: 422

  defp error(conn, status, code, message) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, JSON.encode!(%{error: %{code: code, message: message}}))
  end
end
