defmodule TejenteWeb.SecretPickupHTML do
  @moduledoc """
  The public pages of a one-time secret (OS13, OS18). `show` is the whole page, with its own head and no
  LiveView; `details` is the piece its script puts in it once the server knows which link it is. The sender's
  name and e-mail come from the account; the subject is marked as their words and escaped.
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Format, Layouts}

  embed_templates "secret_pickup_html/*"
end
