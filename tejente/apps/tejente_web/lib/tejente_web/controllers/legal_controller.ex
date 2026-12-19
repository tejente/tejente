defmodule TejenteWeb.LegalController do
  @moduledoc """
  AUTH17: the terms of use and the privacy policy, public pages that the registration page links to. Their
  text is not written yet: the pages exist, say so, and carry no claim in the meantime.
  """
  use TejenteWeb, :controller

  def terms(conn, _params), do: render(conn, :terms, page_title: gettext("Terms of use"))
  def privacy(conn, _params), do: render(conn, :privacy, page_title: gettext("Privacy policy"))
end
