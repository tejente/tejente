defmodule TejenteWeb.Permissions do
  @moduledoc "Permissions of operational pages owned by the web (not by a bounded context)."
  use Tejente.Shared.Permissions, ~w(ops.outbox.manage ops.mail.read)
end
