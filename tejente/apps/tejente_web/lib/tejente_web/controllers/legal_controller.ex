defmodule TejenteWeb.LegalController do
  @moduledoc """
  AUTH17: the terms of use and the privacy policy, public pages that the registration page links to. Their
  text is the one the instance published (`TejenteWeb.Legal`); until then the default one, saying so.
  """
  use TejenteWeb, :controller

  alias TejenteWeb.{Auth, LegalAcceptance, LocalPath}

  plug :require_authenticated when action == :accept

  @doc "LT16: the person signed in accepts, for their own account, and goes back to the page they were on."
  def accept(conn, params) do
    conn =
      case LegalAcceptance.accept(conn.assigns.current_actor, params["number"], params["locale"]) do
        :ok ->
          put_flash(conn, :info, gettext("Accepted."))

        {:error, _} ->
          put_flash(
            conn,
            :error,
            gettext(
              "The terms of use and the privacy policy changed. Read them again and accept them."
            )
          )
      end

    redirect(conn, to: LocalPath.or_default(params["return_to"], ~p"/networks"))
  end

  def terms(conn, _params), do: show(conn, :terms, gettext("Terms of use"))
  def privacy(conn, _params), do: show(conn, :privacy, gettext("Privacy policy"))

  defp show(conn, document, title) do
    %{blocks: blocks, published?: published?} =
      TejenteWeb.Legal.page(document, conn.assigns.locale)

    render(conn, :page, title: title, blocks: blocks, published?: published?, page_title: title)
  end

  defp require_authenticated(conn, _opts), do: Auth.require_authenticated(conn, [])
end
