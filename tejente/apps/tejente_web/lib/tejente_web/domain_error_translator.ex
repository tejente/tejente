defmodule TejenteWeb.DomainErrorTranslator do
  @moduledoc """
  Turns domain errors (data) into user messages at the edge. The web layer
  never re-validates: it maps the value object that failed to a form field.
  """
  use Gettext, backend: TejenteWeb.Gettext

  # value object module => form field
  @fields %{
    # hex:fields
    Tejente.Accounts.Users.Domain.Email => :email,
    Tejente.Accounts.Users.Domain.Password => :password,
    Tejente.Accounts.ApiKeys.Domain.ApiKeyName => :name
  }

  @doc "Returns `{field | nil, message}`."
  def translate({:invalid, value_object, reason}) do
    {Map.get(@fields, value_object), reason_message(reason)}
  end

  def translate({:not_found, _aggregate, id}),
    do: {nil, dgettext("errors", "%{id} does not exist", id: id)}

  def translate({:forbidden, permission}),
    do:
      {nil,
       dgettext("errors", "You are not allowed to do that (%{permission}).",
         permission: permission
       )}

  def translate({:not_owner, _aggregate, _id}),
    do: {nil, dgettext("errors", "Only its owner can do that.")}

  # hex:errors
  def translate({:email_taken, _email}), do: {:email, dgettext("errors", "is already registered")}

  def translate({:permissions_not_held, []}),
    do: {nil, dgettext("errors", "Pick at least one permission.")}

  def translate({:permissions_not_held, permissions}),
    do: {nil, dgettext("errors", "You do not hold: %{list}", list: Enum.join(permissions, ", "))}

  def translate({:permissions_not_delegable, permissions}),
    do:
      {nil,
       dgettext("errors", "Internal permissions cannot be delegated: %{list}",
         list: Enum.join(permissions, ", ")
       )}

  def translate(:invalid_credentials), do: {nil, dgettext("errors", "Invalid email or password.")}

  def translate(other),
    do: {nil, dgettext("errors", "Unexpected error: %{error}", error: inspect(other))}

  defp reason_message(:length), do: dgettext("errors", "must have between 1 and 255 characters")
  defp reason_message(:type), do: dgettext("errors", "is required")
  defp reason_message(:encoding), do: dgettext("errors", "contains invalid characters")
  defp reason_message(:format), do: dgettext("errors", "has an invalid format")
  # hex:reasons
  defp reason_message(:password_length),
    do: dgettext("errors", "must have between 12 and 72 characters")

  defp reason_message(other), do: to_string(other)
end
