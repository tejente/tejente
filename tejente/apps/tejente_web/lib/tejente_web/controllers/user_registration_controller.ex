defmodule TejenteWeb.UserRegistrationController do
  @moduledoc """
  AUTH1, AUTH11, AUTH17: sign up (accepting the terms and the privacy policy), then log in directly. There is no open registration: an account is created
  only from an invitation link opened in this browser (its token waits in the session), and it takes
  the e-mail of the invitation, never one typed in the form.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.{LogIn, RegisterUser}
  alias Tejente.Networks.Memberships.Application.FindInvitation
  alias TejenteWeb.{AccountFields, Auth, DomainErrorTranslator, LegalAcceptance, Uuid}

  def new(conn, _params) do
    with_invitation(conn, fn invitation ->
      render(conn, :new,
        form: form(%{}),
        invitation: invitation,
        page_title: gettext("Create an account")
      )
    end)
  end

  def create(conn, %{"user" => params}) when is_map(params) do
    with_invitation(conn, fn invitation ->
      password = params["password"]
      legal = LegalAcceptance.check(params["legal_shown"])
      terms_error = AccountFields.terms_error(params["terms"], legal)

      cond do
        terms_error ->
          render_error(conn, invitation, :terms, terms_error)

        is_binary(password) and params["password_confirmation"] == password ->
          {:ok, accepted} = legal
          register(conn, invitation, password, accepted)

        true ->
          render_error(
            conn,
            invitation,
            :password_confirmation,
            gettext("The passwords do not match.")
          )
      end
    end)
  end

  def create(conn, _params), do: with_invitation(conn, fn _ -> refuse(conn) end)

  defp register(conn, invitation, password, accepted) do
    email = invitation.email
    input = %{id: Uuid.generate(), email: email, password: password, acceptance: accepted}

    with :ok <- RegisterUser.run(input),
         {:ok, token} <-
           LogIn.run(%{email: email, password: password, user_agent: Auth.user_agent(conn)}) do
      conn |> put_flash(:info, gettext("Account created.")) |> Auth.log_in(token)
    else
      # The invitation's address already has an account: signing in brings back to the invitation.
      {:error, {:email_taken, _}} ->
        conn
        |> put_flash(
          :info,
          gettext("You already have an account with %{email}: sign in to accept the invitation.",
            email: email
          )
        )
        |> redirect(to: ~p"/log-in")

      # the account exists, but signing in is paused for this address (AUTH18)
      {:error, {:too_many_attempts, _seconds}} ->
        conn
        |> put_flash(
          :info,
          gettext(
            "Account created. Wait a few minutes and sign in with your e-mail and password."
          )
        )
        |> redirect(to: ~p"/log-in")

      {:error, error} ->
        {field, message} = DomainErrorTranslator.translate(error)
        render_error(conn, invitation, field || :password, message)
    end
  end

  defp render_error(conn, invitation, field, message) do
    conn
    |> put_status(:unprocessable_entity)
    |> render(:new,
      form: form(%{}, [{field, {message, []}}]),
      invitation: invitation,
      page_title: gettext("Create an account")
    )
  end

  defp with_invitation(conn, fun) do
    with token when is_binary(token) <- get_session(conn, "invitation_token"),
         {:ok, invitation} <- FindInvitation.run(token) do
      fun.(invitation)
    else
      _ -> refuse(conn)
    end
  end

  defp refuse(conn) do
    conn
    |> delete_session("invitation_token")
    |> put_flash(
      :error,
      gettext("To create an account you need an invitation. Open the link you were sent.")
    )
    |> redirect(to: ~p"/")
  end

  defp form(params, errors \\ []),
    do: Phoenix.Component.to_form(params, as: :user, errors: errors)
end
