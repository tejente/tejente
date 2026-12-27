defmodule TejenteWeb.SignUpController do
  @moduledoc """
  OR7: the first two steps of open registration, for a visitor: the e-mail and its code, then the account. Plain
  requests: only one can sign the new account in. While registration is not open every one goes back to `/`.

  Nothing here says whether an e-mail has an account: the page is the same, the mail tells its owner, and it leaves
  outside the request so that the time of the answer says nothing either.
  """
  use TejenteWeb, :controller

  alias Tejente.Accounts.Users.Application.{
    LogIn,
    RegisterUser,
    RequestEmailCode,
    VerifyEmailCode
  }

  alias TejenteWeb.{AccountFields, Auth, ClientIp, LegalAcceptance}
  alias TejenteWeb.{Locale, Mail, OpenRegistration, Setup, Uuid}
  alias TejenteWeb.Mail.{AccountMail, SignUpMail}

  # the page of the code to come back to after changing the language: never the code nor the password
  @code_page "sign_up_code_page"
  @next "/sign-up/network"

  plug :visitors_only
  plug :while_open
  plug :private_page

  def new(conn, _params), do: email_page(conn, "", nil)

  def code(conn, %{"user" => %{"email" => typed} = params}) do
    email = text(typed)

    case RequestEmailCode.run(%{email: email, ip: ClientIp.of(conn), visitor: true}) do
      {:ok, %{request_id: id, delivery: delivery}} ->
        send_later(delivery)
        account_page(conn, delivery.to, id)

      {:error, :invalid_email} ->
        conn
        |> put_status(:unprocessable_entity)
        |> email_page(email, gettext("Write a valid e-mail."))

      {:error, :too_many_requests} ->
        too_many(conn, email, text(params["request_id"]))
    end
  end

  def code(conn, _params), do: redirect(conn, to: ~p"/sign-up")

  @doc "ON1: the page of the code again, where the language selector of that page returns to."
  def resume(conn, _params) do
    case get_session(conn, @code_page) do
      %{"email" => email, "request_id" => id} -> account_page(conn, email, id)
      _ -> redirect(conn, to: ~p"/sign-up")
    end
  end

  def create(conn, %{"user" => params}) when is_map(params) do
    email = text(params["email"])
    id = text(params["request_id"])
    name = text(params["name"])
    legal = LegalAcceptance.check(params["legal_shown"])

    errors =
      for {field, message} when message != nil <- [
            name: AccountFields.name_error(name),
            password: AccountFields.password_error(params["password"]),
            terms: AccountFields.terms_error(params["terms"], legal)
          ],
          into: %{},
          do: {field, message}

    # the code is spent only once the rest is right
    with true <- errors == %{} || {:error, errors},
         {:ok, accepted} = legal,
         :ok <- register(email, id, params, accepted) do
      enter(conn, email, params["password"], name)
    else
      {:error, errors} ->
        conn
        |> put_status(:unprocessable_entity)
        |> account_page(email, id, values: %{"name" => name}, errors: errors)
    end
  end

  def create(conn, _params), do: redirect(conn, to: ~p"/sign-up")

  # an address that has an account answers as a wrong code: whoever guessed it learns nothing
  defp register(email, id, params, accepted) do
    with :ok <- VerifyEmailCode.run(%{email: email, request_id: id, code: params["code"]}),
         :ok <-
           RegisterUser.run(%{
             id: Uuid.generate(),
             email: email,
             password: params["password"],
             acceptance: accepted
           }) do
      :ok
    else
      {:error, _} ->
        {:error,
         %{
           code:
             gettext("The code is not valid. It may have expired or been used: send another one.")
         }}
    end
  end

  # the name waits in the session for the network it will be known in: an account has none
  defp enter(conn, email, password, name) do
    case LogIn.run(%{email: email, password: password, user_agent: Auth.user_agent(conn)}) do
      {:ok, token} ->
        conn
        |> delete_session("invitation_token")
        |> Locale.carry()
        |> put_flash(:info, gettext("Account created."))
        |> Auth.log_in(token, to: @next, keep: %{"sign_up_name" => name})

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
    end
  end

  # the code already sent still works: stay on its page
  defp too_many(conn, email, request_id) do
    conn = put_status(conn, :too_many_requests)

    notice =
      gettext(
        "Too many codes have been asked for this e-mail or from this address. Wait an hour."
      )

    if request_id == "",
      do: email_page(conn, email, notice),
      else: account_page(conn, email, request_id, notice: notice)
  end

  defp email_page(conn, email, error),
    do:
      render(conn, :email,
        email: email,
        error: error,
        days: OpenRegistration.days(),
        credit: credit?(),
        page_title: gettext("Create your network")
      )

  defp account_page(conn, email, id, assigns \\ []) do
    conn
    |> put_session(@code_page, %{"email" => email, "request_id" => id})
    |> render(
      :account,
      Keyword.merge(
        [
          email: email,
          request_id: id,
          values: %{},
          errors: %{},
          notice: nil,
          credit: credit?(),
          page_title: gettext("Create your account")
        ],
        assigns
      )
    )
  end

  defp credit?, do: OpenRegistration.ai_payment() == :instance_credit

  defp send_later(delivery) do
    locale = Gettext.get_locale(TejenteWeb.Gettext)
    base = if Mail.public_url() == "", do: TejenteWeb.Endpoint.url(), else: Mail.public_url()

    AccountMail.deliver_later(fn ->
      # a task has no language of its own
      Locale.put(locale)
      SignUpMail.build(delivery, base <> "/log-in")
    end)
  end

  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(_value), do: ""

  defp visitors_only(conn, _opts) do
    if conn.assigns.current_actor.kind == :user,
      do: conn |> redirect(to: Setup.landing(conn.assigns.current_actor)) |> halt(),
      else: conn
  end

  defp while_open(conn, _opts) do
    case OpenRegistration.state() do
      :open ->
        conn

      state ->
        conn
        |> put_flash(:error, why(state))
        |> redirect(to: ~p"/")
        |> halt()
    end
  end

  defp why(:full), do: gettext("There is no room for more networks now. Try again another day.")
  defp why(:closed), do: gettext("Registration is closed on this instance.")

  defp private_page(conn, _opts), do: put_resp_header(conn, "cache-control", "no-store")
end
