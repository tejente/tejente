defmodule Tejente.Networks.Settings.Application.SharingSettings do
  @moduledoc """
  MB7, CU12: whether the members of a network see each other's e-mails and whether document
  recipients are told by e-mail. A network admin reads and changes them; both are off by default.

  `input`: `actor`, `network` and, to change one, `show_member_emails` or `email_document_notices`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Settings.Domain.Settings

  @flags [:show_member_emails, :email_document_notices]
  @names %{
    show_member_emails: "showMemberEmails",
    email_document_notices: "emailDocumentNotices"
  }

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps),
         {:ok, changes} <- changes(input) do
      deps.transaction.run(fn ->
        apply_changes(deps, network.id.value, caller.actor_id, changes)
      end)
    end
  end

  defp apply_changes(deps, id, by, changes) do
    current = deps.settings.search(id) || create(deps, id)
    if changes != %{}, do: :ok = deps.settings.update_sharing(id, changes)

    with :ok <- log(deps, id, by, current, changes),
         do: {:ok, Map.take(Map.merge(current, changes), @flags)}
  end

  # only the flags that really change
  defp log(deps, id, by, current, changes) do
    detail =
      for {flag, value} <- changes, Map.get(current, flag) != value, into: %{} do
        {@names[flag], value}
      end

    if detail == %{},
      do: :ok,
      else: Invitations.log(deps, id, %{event: "settings.changed", by: by, detail: detail})
  end

  defp create(deps, id) do
    settings = Settings.new(id, %{})
    :ok = deps.settings.save(settings)
    settings
  end

  defp changes(input) do
    changes = Map.take(input, @flags)

    if Enum.all?(Map.values(changes), &is_boolean/1),
      do: {:ok, changes},
      else: {:error, {:invalid, __MODULE__, :settings}}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
