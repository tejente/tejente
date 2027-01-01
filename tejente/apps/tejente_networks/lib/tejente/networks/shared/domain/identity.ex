defmodule Tejente.Networks.Shared.Domain.Identity do
  @moduledoc """
  The form of what names a member, kept once (NI3): whoever writes one and the import of a network ask here, so
  that no network holds a value it cannot be imported with.
  """
  alias Tejente.Shared.NetworkPackage.Lines

  @email ~r/\A[^@\s]+@[^@\s]+\.[^@\s]+\z/
  @actor ~r/\A[a-z0-9][a-z0-9:_-]*\z/
  @role ~r/\Arole:[a-z0-9][a-z0-9-]*\z/

  @doc "The e-mail of a member or of who is invited, already trimmed."
  def email?(value), do: is_binary(value) and String.valid?(value) and Regex.match?(@email, value)

  @doc "An actor id, as long as a package carries an identifier."
  def actor_id?(id),
    do: short?(id) and Regex.match?(@actor, id) and not String.starts_with?(id, "role:")

  @doc "The id of a role, as long as a package carries an identifier."
  def role_id?(id), do: short?(id) and Regex.match?(@role, id)

  defp short?(id), do: is_binary(id) and byte_size(id) <= Lines.max_id()
end
