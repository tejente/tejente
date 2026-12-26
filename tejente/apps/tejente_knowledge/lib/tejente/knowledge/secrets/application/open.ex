defmodule Tejente.Knowledge.Secrets.Application.Open do
  @moduledoc """
  OS4: what the pickup page shows of a link, without the content. It never consumes the secret, so a mail
  scanner or a preview cannot spend it. `input`: `token`.
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # whoever holds a link may reload it: the audit stops counting here
  @max_opened 50

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    Context.run(fn ->
      secret = Support.live!(d, d.scope, input[:token])

      Support.transaction(d, &log_opening(d, &1, secret))

      %{
        secret_id: secret.id,
        owner: secret.owner,
        owner_user_id: secret.owner_user_id,
        subject: secret.subject,
        created_at: secret.created_at,
        expires_at: secret.expires_at,
        pin_required: Secret.pin_required?(secret)
      }
    end)
  end

  defp log_opening(d, tx, secret) do
    if d.secrets.count_audit(tx, secret.id, :opened) < @max_opened,
      do: Support.log(d, tx, secret, :opened)
  end
end
