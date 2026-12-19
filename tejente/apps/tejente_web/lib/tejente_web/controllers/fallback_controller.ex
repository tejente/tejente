defmodule TejenteWeb.FallbackController do
  @moduledoc "Maps domain errors (data) to HTTP responses (JSON, for agents: always in English)."
  use TejenteWeb, :controller

  alias TejenteWeb.DomainErrorTranslator

  # I18N2: what an agent reads stays in English whatever language the process was left in (a connection
  # that is kept alive serves browsers too): the stable code and the English text do not change.
  defp translate(error),
    do:
      Gettext.with_locale(TejenteWeb.Gettext, "en", fn ->
        DomainErrorTranslator.translate(error)
      end)

  def call(conn, {:error, {:invalid, _vo, _reason} = error}) do
    {field, message} = translate(error)

    conn
    |> put_status(:unprocessable_entity)
    |> json(%{errors: %{(field || :base) => [message]}})
  end

  def call(conn, {:error, {:not_found, _aggregate, _id} = error}) do
    {_field, message} = translate(error)
    conn |> put_status(:not_found) |> json(%{errors: %{base: [message]}})
  end

  # anonymous → 401 (authenticate first); authenticated but not allowed → 403
  def call(conn, {:error, {:forbidden, _permission} = error}) do
    {_field, message} = translate(error)

    status =
      if conn.assigns[:current_actor] in [nil, Tejente.Shared.Actor.anonymous()],
        do: :unauthorized,
        else: :forbidden

    conn |> put_status(status) |> json(%{errors: %{base: [message]}})
  end

  def call(conn, {:error, {:not_owner, _aggregate, _id} = error}) do
    {_field, message} = translate(error)
    conn |> put_status(:forbidden) |> json(%{errors: %{base: [message]}})
  end

  def call(conn, {:error, _other}) do
    conn |> put_status(:internal_server_error) |> json(%{errors: %{base: ["internal error"]}})
  end
end
