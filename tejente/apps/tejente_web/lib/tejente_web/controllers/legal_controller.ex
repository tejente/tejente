defmodule TejenteWeb.LegalController do
  @moduledoc """
  AUTH17: the terms of use and the privacy policy, public pages that the registration page links to. Their
  text is the one the instance published (`TejenteWeb.Legal`); until then the default one, saying so.
  """
  use TejenteWeb, :controller

  def terms(conn, _params), do: show(conn, :terms, gettext("Terms of use"))
  def privacy(conn, _params), do: show(conn, :privacy, gettext("Privacy policy"))

  defp show(conn, document, title) do
    %{blocks: blocks, published?: published?} =
      TejenteWeb.Legal.page(document, conn.assigns.locale)

    render(conn, :page, title: title, blocks: blocks, published?: published?, page_title: title)
  end
end
