defmodule TejenteWeb.Test.OpenRegistrationHelpers do
  @moduledoc "What open registration needs: mail that reaches the test, the legal texts, and the registration open."
  import Phoenix.ConnTest

  import Phoenix.LiveViewTest,
    only: [assert_redirect: 2, form: 3, live: 1, render_async: 2, render_submit: 1]

  alias Tejente.Accounts.LegalTexts.Application.{CurrentPublication, PublishLegalTexts}
  alias Tejente.Networks.Networks.Application.ChangeRegistration
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.NetworkAiKeyHelpers

  @endpoint TejenteWeb.Endpoint
  @password "correct horse battery"
  @key "sk-or-v1-0123456789abcdef-wxyz"

  def key, do: @key
  def root, do: Actor.user("root", ["networks.registration.manage"])

  @doc "Mail and legal texts; each may be left out."
  def conditions(missing \\ []) do
    unless :mail in missing,
      do:
        put_web(TejenteWeb.Mail,
          adapter: TejenteWeb.Test.MailCapture,
          notify: self(),
          public_url: "https://tejente.example.com"
        )

    unless :legal in missing, do: publish()
    :ok
  end

  @doc "Publishes the legal texts, over whatever is in force."
  def publish(changes \\ %{}) do
    {:ok, current} = CurrentPublication.run(%{})

    input = %{
      actor: Actor.user(Ecto.UUID.generate(), ["accounts.legal_texts.manage"]),
      based_on: if(current, do: current.number, else: 0),
      operator_name: "Estudio Nave",
      operator_contact: "legal@estudio.example",
      terms_en: "## T\n\nUno.",
      privacy_en: "Dos."
    }

    {:ok, {_, publication}} = PublishLegalTexts.run(Map.merge(input, changes))
    publication
  end

  def change(changes), do: ChangeRegistration.run(Map.put(changes, :actor, root()))

  @doc "Open, with OpenRouter answering well."
  def open_registration(changes \\ %{}) do
    conditions()
    NetworkAiKeyHelpers.openrouter()
    {:ok, _} = change(Map.put(changes, :open, true))
    :ok
  end

  def put_web(key, value) do
    previous = Application.get_env(:tejente_web, key)

    ExUnit.Callbacks.on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, key, previous),
        else: Application.delete_env(:tejente_web, key)
    end)

    Application.put_env(:tejente_web, key, value)
  end

  @doc "Step 1: the page that answers and what was mailed."
  def ask(conn, email) do
    conn = post(conn, "/sign-up/code", %{"user" => %{"email" => email}})

    mail =
      receive do
        {:mail, %{to: ^email} = mail} -> mail
      after
        1000 -> nil
      end

    {conn, mail}
  end

  def account(conn, email, changes \\ %{}) do
    {page, mail} = ask(conn, email)
    [_, id] = Regex.run(~r/name="user\[request_id\]" value="([^"]+)"/, page.resp_body)
    [code] = Regex.run(~r/\b\d{6}\b/, mail.text)

    post(recycle(page), "/sign-up", %{
      "user" =>
        Map.merge(
          %{
            "email" => email,
            "request_id" => id,
            "code" => code,
            "name" => "Ana Ruiz",
            "password" => @password,
            "terms" => "true",
            "legal_shown" => TejenteWeb.Test.LegalHelpers.shown_in(page.resp_body)
          },
          changes
        )
    })
  end

  def password, do: @password

  @doc "Steps 3 and 4 with the signed-in `conn`, up to the network."
  def network(conn, name) do
    {path, _flash} = conn |> send_key(name) |> assert_redirect(5000)
    "/sign-up/mail/" <> _ = path
  end

  @doc "Steps 3 and 4 when the key is refused: the page."
  def refused_network(conn, name), do: conn |> send_key(name) |> render_async(5000)

  defp send_key(conn, name) do
    {:ok, view, _} = conn |> get("/sign-up/network") |> live()
    view |> form("#sign-up-network", network: %{name: name}) |> render_submit()
    view |> form("#sign-up-key", ai: %{secret_value: @key}) |> render_submit()
    view
  end
end
