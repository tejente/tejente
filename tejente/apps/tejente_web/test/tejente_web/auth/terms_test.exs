defmodule TejenteWeb.TermsTest do
  # AUTH17 (redesign F1, mock-up Invitacion): accepting the terms and the privacy policy to create an account.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.LogIn

  @password "correct horse battery"

  defp register(conn, email, terms) do
    user = %{email: email, password: @password, password_confirmation: @password}
    user = Map.put(user, :legal_shown, TejenteWeb.Test.LegalHelpers.shown())
    post(conn, ~p"/register", %{user: if(terms, do: Map.put(user, :terms, terms), else: user)})
  end

  test "AUTH17 the terms and the privacy policy have public pages, with the default text at first" do
    for {path, title} <- [
          {~p"/legal/terms", "Condiciones de uso"},
          {~p"/legal/privacy", "Política de privacidad"}
        ] do
      html = build_conn() |> get(path) |> html_response(200)
      assert html =~ title
      assert html =~ "Este es el texto por defecto de Tejente"
    end

    {conn, _user} = log_in(build_conn())
    assert conn |> get(~p"/legal/terms") |> html_response(200) =~ "Condiciones de uso"
  end

  test "AUTH17 the registration page asks to accept both, with links to them", %{conn: conn} do
    {conn, _token} = invited(conn, "nuria@estudio.es")
    html = conn |> get(~p"/register") |> html_response(200)

    assert html =~ ~s(name="user[terms]")
    assert html =~ ~s(href="/legal/terms")
    assert html =~ ~s(href="/legal/privacy")
    assert html =~ ~r/<input[^>]*name="user\[terms\]"[^>]*required/
  end

  test "AUTH17 without accepting, no account is created", %{conn: conn} do
    email = "sin-terminos-#{System.unique_integer([:positive])}@estudio.es"
    {conn, _token} = invited(conn, email)

    for terms <- [nil, "false", ""] do
      response = register(conn, email, terms)
      assert html_response(response, 422) =~ "condiciones de uso"
      refute get_session(response, "user_token")
    end

    assert {:error, :invalid_credentials} = LogIn.run(%{email: email, password: @password})
  end

  test "AUTH17 accepting them creates the account as before", %{conn: conn} do
    email = "con-terminos-#{System.unique_integer([:positive])}@estudio.es"
    {conn, _token} = invited(conn, email)

    response = register(conn, email, "true")
    assert redirected_to(response) =~ "/invitations/"
    assert get_session(response, "user_token")
    assert {:ok, _} = LogIn.run(%{email: email, password: @password})
  end
end
