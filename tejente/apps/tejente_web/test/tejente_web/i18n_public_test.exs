defmodule TejenteWeb.I18nPublicTest do
  # I18N2: what a person sees before signing in, the mails and the errors shown to people, in English and
  # in Spanish; what an agent reads (JSON, MCP) stays in English.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Accounts.Users.Application.ChangeLocale
  alias Tejente.Knowledge.Shared.Domain.DomainError

  alias TejenteWeb.{
    DomainErrorTranslator,
    FallbackController,
    MemberErrors,
    Net,
    RoleErrors
  }

  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias Tejente.Networks.Roles.Domain.Role
  alias TejenteWeb.Mcp.AdminErrors
  alias TejenteWeb.Test.{AuthHelpers, MailCapture, McpHelpers, OAuthFlow}

  defp mail_on do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: MailCapture,
      notify: self(),
      public_url: "http://localhost"
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  # a first visit that reads `locale` (the header of the browser), nothing in the session
  defp visit(locale, path, status \\ 200) do
    Phoenix.ConnTest.build_conn()
    |> put_req_header("accept-language", locale)
    |> get(path)
    |> html_response(status)
  end

  defp both(path, status, en, es) do
    en_html = visit("en", path, status)
    es_html = visit("es", path, status)
    assert en_html =~ en
    assert es_html =~ es
    refute en_html =~ es
    refute es_html =~ en
  end

  describe "public screens" do
    setup do
      mail_on()
      :ok
    end

    test "I18N2 sign-in, in English and in Spanish" do
      both("/log-in", 200, "Sign in with your e-mail and your password", "Entra con tu correo")
      assert visit("en", "/log-in") =~ "Forgot it?"
      assert visit("es", "/log-in") =~ "¿La has olvidado?"
      assert visit("en", "/log-in") =~ ~r/<html[^>]* lang="en"/
      assert visit("es", "/log-in") =~ ~r/<html[^>]* lang="es"/
    end

    test "I18N2 sign-in without mail says to ask the admin, in both" do
      Application.delete_env(:tejente_web, TejenteWeb.Mail)

      both(
        "/log-in",
        200,
        "Ask whoever administers the network to reset it",
        "Pide a quien administra la red que te la restablezca"
      )
    end

    test "I18N2 the code pages" do
      both("/log-in/code", 200, "We send you a 6-digit code", "Te enviamos un código de 6 cifras")

      for {locale, sent, resend} <- [
            {"en", "We have sent you a code", "Send another code"},
            {"es", "Te hemos enviado un código", "Enviar otro código"}
          ] do
        html =
          Phoenix.ConnTest.build_conn()
          |> put_req_header("accept-language", locale)
          |> post("/log-in/code", %{user: %{email: "nobody@example.com"}})
          |> html_response(200)

        assert html =~ sent and html =~ resend
      end
    end

    test "I18N2 the code that is wrong says so in the language of the request" do
      for {locale, message} <- [
            {"en", "The code is not valid"},
            {"es", "El código no es válido"}
          ] do
        html =
          Phoenix.ConnTest.build_conn()
          |> put_req_header("accept-language", locale)
          |> post("/log-in/code/verify", %{
            user: %{email: "nobody@example.com", code: "000000"},
            request_id: Ecto.UUID.generate()
          })
          |> html_response(401)

        assert html =~ message
      end
    end

    test "I18N2 the recovery pages" do
      both(
        "/password/recover",
        200,
        "We send you a link to choose another",
        "Te enviamos un enlace"
      )

      both(
        "/password/reset?token=invented",
        410,
        "This link no longer works",
        "Este enlace ya no sirve"
      )

      for {locale, sent} <- [
            {"en", "If the e-mail has an account, the link is on its way"},
            {"es", "Si el correo tiene cuenta, el enlace ya va de camino"}
          ] do
        html =
          Phoenix.ConnTest.build_conn()
          |> put_req_header("accept-language", locale)
          |> post("/password/recover", %{user: %{email: "nobody@example.com"}})
          |> html_response(200)

        assert html =~ sent
      end
    end

    test "I18N2 a wrong password says so in the language of the request" do
      for {locale, message} <- [
            {"en", "E-mail or password not recognized"},
            {"es", "Correo o contraseña no reconocidos"}
          ] do
        html =
          Phoenix.ConnTest.build_conn()
          |> put_req_header("accept-language", locale)
          |> post("/log-in", %{user: %{email: "nobody@example.com", password: "whatever"}})
          |> html_response(401)

        assert html =~ message
      end
    end

    test "I18N2 the terms and the privacy policy" do
      both("/legal/terms", 200, "Terms of use", "Condiciones de uso")
      both("/legal/privacy", 200, "Privacy policy", "Política de privacidad")

      both(
        "/legal/terms",
        200,
        "This is the default text of Tejente",
        "Este es el texto por defecto de Tejente"
      )
    end

    test "I18N2 the registration page, from an invitation" do
      for {locale, title, button} <- [
            {"en", "Create an account", "Create account"},
            {"es", "Crear una cuenta", "Crear cuenta"}
          ] do
        {conn, _token} =
          AuthHelpers.invited(put_req_header(build_conn(), "accept-language", locale))

        html = conn |> get("/register") |> html_response(200)
        assert html =~ title and html =~ button
      end

      {conn, _token} = AuthHelpers.invited(put_req_header(build_conn(), "accept-language", "en"))

      html =
        conn
        |> post("/register", %{
          user: %{
            password: "short",
            password_confirmation: "other",
            terms: "true",
            legal_shown: TejenteWeb.Test.LegalHelpers.shown()
          }
        })
        |> html_response(422)

      assert html =~ "The passwords do not match."
    end

    test "I18N2 the error pages in the language of the process" do
      for {locale, text} <- [
            {"en", "We could not find this page"},
            {"es", "No encontramos esta página"}
          ] do
        Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
          html =
            Phoenix.Template.render_to_string(TejenteWeb.ErrorHTML, "404", "html", [])

          assert html =~ text
        end)
      end
    end
  end

  describe "invitation page" do
    setup do
      McpHelpers.create_network("estudio", [])
      admin = AuthHelpers.create_user()
      McpHelpers.add_member("estudio", admin, "ana", [], true)

      {:ok, %{token: token}} =
        CreateInvitation.run(%{
          actor: Tejente.Shared.Actor.user(admin.id, []),
          network: "estudio",
          email: "nuria@estudio.es",
          actor_id: "nuria",
          kind: :person,
          roles: [],
          admin: true
        })

      %{token: token}
    end

    test "I18N2 the invitation, in English and in Spanish", %{token: token} do
      en = visit("en", "/invitations/#{token}")
      assert en =~ "You have been invited to “estudio”"
      assert en =~ "You will join as"
      assert en =~ "You will be able to administer the network."
      assert en =~ "Sign in and join"
      assert en =~ ~r/Expires on \w{3} \d{1,2}, \d{4}/

      es = visit("es", "/invitations/#{token}")
      assert es =~ "Te han invitado a «estudio»"
      assert es =~ "Entrarás como"
      assert es =~ "Podrás administrar la red."
      assert es =~ "Entrar y unirme"
      assert es =~ ~r/Caduca el \d{1,2} \w{3} \d{4}/
    end

    test "I18N2 an invalid invitation", %{} do
      both("/invitations/inv_nope_nope", 404, "Invalid invitation", "Invitación no válida")
    end
  end

  describe "the OAuth door" do
    test "I18N2 the pages of the PIN door in English and in Spanish" do
      network = McpHelpers.create_network(McpHelpers.unique("oa"))
      OAuthFlow.pilot([network])
      client = OAuthFlow.register("Muse")
      verifier = OAuthFlow.verifier()
      params = OAuthFlow.authorize_params(client, network, verifier)

      for {locale, label, says, lang} <- [
            {"en", "Your e-mail in this network", "says it is “Muse”", "en"},
            {"es", "Tu correo en esta red", "dice ser «Muse»", "es"}
          ] do
        html =
          Phoenix.ConnTest.build_conn()
          |> put_req_header("accept-language", locale)
          |> get("/oauth/authorize?" <> URI.encode_query(params))
          |> html_response(200)

        assert html =~ label and html =~ says
        assert html =~ ~s(<html lang="#{lang}">)
      end

      # an unknown client: the page of errors
      for {locale, text} <- [
            {"en", "We do not know this agent"},
            {"es", "No conocemos a este agente"}
          ] do
        html =
          Phoenix.ConnTest.build_conn()
          |> put_req_header("accept-language", locale)
          |> get(
            "/oauth/authorize?" <>
              URI.encode_query(%{params | "client_id" => Ecto.UUID.generate()})
          )
          |> html_response(400)

        assert html =~ text
      end
    end
  end

  describe "mail in the language of its recipient" do
    setup do
      mail_on()
      :ok
    end

    defp user_speaking(locale) do
      user = AuthHelpers.create_user()
      if locale, do: :ok = ChangeLocale.run(%{actor: user.actor, locale: locale})
      user
    end

    test "I18N2 the recovery link is in the language the account chose, whatever the browser says" do
      es_user = user_speaking("es")
      en_user = user_speaking("en")

      for {user, header} <- [{es_user, "en"}, {en_user, "es"}] do
        Phoenix.ConnTest.build_conn()
        |> put_req_header("accept-language", header)
        |> post("/password/recover", %{user: %{email: user.email}})
        |> html_response(200)
      end

      assert_receive {:mail, %{to: to_es} = for_es}, 2000
      assert_receive {:mail, %{to: _} = for_en}, 2000
      {es_mail, en_mail} = if to_es == es_user.email, do: {for_es, for_en}, else: {for_en, for_es}

      assert es_mail.subject == "Elige una contraseña nueva"
      assert es_mail.text =~ "ignora este correo"
      assert en_mail.subject == "Choose a new password"
      assert en_mail.text =~ "ignore this e-mail"
    end

    test "I18N2 an account with no language gets the mail in the language of the request" do
      user = user_speaking(nil)

      Phoenix.ConnTest.build_conn()
      |> put_req_header("accept-language", "en")
      |> post("/password/recover", %{user: %{email: user.email}})
      |> html_response(200)

      assert_receive {:mail, mail}, 2000
      assert mail.subject == "Choose a new password"
    end

    test "I18N2 the sign-in code, in the language of the account" do
      user = user_speaking("es")

      Phoenix.ConnTest.build_conn()
      |> put_req_header("accept-language", "en")
      |> post("/log-in/code", %{user: %{email: user.email}})
      |> html_response(200)

      assert_receive {:mail, mail}, 2000
      assert mail.subject =~ "Tu código para entrar: "
      assert mail.text =~ "Escríbelo en la página de acceso"
    end

    test "I18N2 the PIN of the OAuth door, in the language of the account" do
      network = McpHelpers.create_network(McpHelpers.unique("oa"))
      user = user_speaking("es")

      :ok =
        Tejente.Networks.Memberships.Application.AddMember.run(%{
          actor: Tejente.Shared.Actor.system(),
          network: network,
          user_id: user.id,
          actor_id: "laura",
          kind: :person,
          roles: [],
          admin: false
        })

      OAuthFlow.pilot([network])
      client = OAuthFlow.register("Muse")
      params = OAuthFlow.authorize_params(client, network, OAuthFlow.verifier())

      conn =
        Phoenix.ConnTest.build_conn()
        |> put_req_header("accept-language", "en")
        |> get("/oauth/authorize?" <> URI.encode_query(params))

      assert html_response(conn, 200) =~ "Your e-mail in this network"

      conn
      |> recycle()
      |> put_req_header("accept-language", "en")
      |> post("/oauth/authorize/email", Map.put(OAuthFlow.fields(conn), "email", user.email))
      |> html_response(200)

      assert_receive {:mail, mail}, 2000
      assert mail.subject =~ "Tu PIN para conectar un agente"
      assert mail.text =~ "dice ser «Muse»"
    end

    test "I18N2 an invitation is written in the language of whoever invites, when the person has no account" do
      invitation = %{
        network_id: "estudio",
        email: "nuria-#{System.unique_integer([:positive])}@estudio.es",
        actor_id: "nuria",
        expires_at: DateTime.add(DateTime.utc_now(), 86_400, :second)
      }

      for {locale, subject} <- [
            {"en", "You are invited to Estudio"},
            {"es", "Te invitan a Estudio"}
          ] do
        Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
          assert %{mail: :sent} =
                   TejenteWeb.InvitationLink.deliver(invitation, "tok", "Estudio")

          assert_receive {:mail, mail}, 2000
          assert mail.subject == subject
        end)
      end
    end

    test "I18N2 an invitation to an account with a language is written in that language, not the inviter's" do
      user = user_speaking("es")

      Gettext.with_locale(TejenteWeb.Gettext, "en", fn ->
        invitation = %{
          network_id: "estudio",
          email: user.email,
          actor_id: "nuria",
          expires_at: DateTime.add(DateTime.utc_now(), 86_400, :second)
        }

        TejenteWeb.InvitationLink.deliver(invitation, "tok", "Estudio")
        assert_receive {:mail, mail}, 2000
        assert mail.subject == "Te invitan a Estudio"
        # the inviter's process keeps its language
        assert Gettext.get_locale(TejenteWeb.Gettext) == "en"
      end)
    end

    test "I18N2 the mail of a shared document, in English and in Spanish" do
      input = %{
        email: "a@b.es",
        network_name: "Estudio",
        title: "Plan",
        area: "obra",
        by: "Ana",
        link: "http://x/d"
      }

      en = TejenteWeb.Mail.DocumentMail.build(Map.put(input, :locale, "en"))
      es = TejenteWeb.Mail.DocumentMail.build(Map.put(input, :locale, "es"))
      assert en.subject == "Ana shared a document with you in Estudio"
      assert en.text =~ "shared “Plan” (area obra)" and en.html =~ "View the document"
      assert es.subject == "Ana te ha compartido un documento en Estudio"
      assert es.text =~ "te ha compartido «Plan» (área obra)" and es.html =~ "Ver el documento"
    end
  end

  describe "errors shown to people" do
    test "I18N2 a duplicated role, in English and in Spanish; the agent's text and the JSON stay in English" do
      error = {:already_exists, Role, "site-manager"}

      for {locale, text} <- [
            {"en", "There is already a role with that name."},
            {"es", "Ya hay un rol con ese nombre."}
          ] do
        Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
          assert RoleErrors.describe(error) == text
        end)
      end

      Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
        assert {"role_exists", "The catalog already has a role with that name: site-manager."} =
                 AdminErrors.render(error)
      end)
    end

    test "I18N2 a role in use composes its sentences in each language" do
      error = {:role_in_use, %{members: ["ana", "luis"], areas: [], invitations: ["x@y.es"]}}

      Gettext.with_locale(TejenteWeb.Gettext, "en", fn ->
        assert RoleErrors.describe(error) ==
                 "It cannot be deleted: it is still in use. Held by ana, luis. It is in open invitations of x@y.es. Remove it first."
      end)

      Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
        assert RoleErrors.describe(error) ==
                 "No se puede borrar: lo siguen usando. Lo tienen ana, luis. Está en invitaciones abiertas de x@y.es. Quítaselo antes."
      end)
    end

    test "I18N2 the refusals of members and of the core, in each language" do
      for {locale, member, core} <- [
            {"en", "The e-mail is not valid.", "Not found."},
            {"es", "El correo no es válido.", "No se ha encontrado."}
          ] do
        Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
          assert MemberErrors.describe({:invalid, :x, :email}, %{}) == member
          assert Net.message(DomainError.new(:not_found, "Not found")) == core
        end)
      end

      Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
        assert Net.message(DomainError.new(:forbidden, "Missing x")) ==
                 "No tienes permiso para hacerlo."

        # a code that has no sentence keeps the text of the core, in English
        assert Net.message(DomainError.new(:odd_code, "Odd thing")) == "Odd thing"
        assert DomainErrorTranslator.translate({:not_found, :x, "z"}) == {nil, "z no existe"}
      end)
    end

    test "I18N2 the JSON of the API keeps the code and the English text whatever the language of the process" do
      Gettext.with_locale(TejenteWeb.Gettext, "es", fn ->
        conn =
          build_conn()
          |> put_req_header("accept", "application/json")
          |> FallbackController.call({:error, {:not_found, :x, "z"}})

        assert conn.status == 404
        assert Jason.decode!(conn.resp_body) == %{"errors" => %{"base" => ["z does not exist"]}}

        conn =
          build_conn()
          |> FallbackController.call(
            {:error, {:invalid, Tejente.Accounts.Users.Domain.Email, :format}}
          )

        assert conn.status == 422

        assert Jason.decode!(conn.resp_body) ==
                 %{"errors" => %{"email" => ["has an invalid format"]}}

        assert Gettext.get_locale(TejenteWeb.Gettext) == "es"
      end)
    end

    test "I18N2 the wait after too many attempts agrees in number, in each language" do
      for {locale, one, many} <- [
            {"en", "Wait 1 minute", "Wait 3 minutes"},
            {"es", "Espera 1 minuto", "Espera 3 minutos"}
          ] do
        Gettext.with_locale(TejenteWeb.Gettext, locale, fn ->
          assert TejenteWeb.Auth.wait_message(30) =~ one
          assert TejenteWeb.Auth.wait_message(170) =~ many
        end)
      end
    end
  end

  test "I18N2 a log line is not written by the pages (nothing here logs a mail address)" do
    log = capture_log(fn -> visit("en", "/log-in") end)
    refute log =~ "@"
  end
end
