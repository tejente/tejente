defmodule TejenteWeb.SecretPasteHTML do
  @moduledoc """
  The public pages of a requested secret (OS22, ADR-104). `show` is the whole page, with its own head and no
  LiveView; `details` is the piece its script puts in it. The requester's name and e-mail come from the
  account; the subject is marked as their words, or their agent's, and escaped.
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Format, Layouts}

  embed_templates "secret_paste_html/*"
end
