defmodule TejenteWeb.OpenFormHTML do
  @moduledoc """
  The public pages of an open link (FM64, ADR-153). `show` is the whole page, with its own head and no
  LiveView; `form` and `received` are the pieces its script puts in it. What a form says is shown as text.
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Format, FormFields, Layouts}

  embed_templates "open_form_html/*"

  @doc "FM69: what is told to who sends when the version of the form says nothing of its own."
  def default_privacy(network) do
    gettext(
      "What you write in this form is sent to the network “%{network}”, which receives it. It is used to handle what you send with this form, and it may be passed on to other systems that the network uses, where this page cannot delete it. This page uses a session cookie, needed to send the form, and keeps a coded form of your network address for up to an hour, to limit how many are sent. To ask for what you sent to be deleted, or for anything else about it, contact the person or organisation that gave you this link, and give them the reference you get when you send it.",
      network: network
    )
  end
end
