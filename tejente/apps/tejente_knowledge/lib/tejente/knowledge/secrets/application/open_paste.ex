defmodule Tejente.Knowledge.Secrets.Application.OpenPaste do
  @moduledoc "OS22: what the paste page shows of a link. It never consumes it. `input`: `token`."
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # whoever holds a link may reload it: the audit stops counting here
  @max_opened 50

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    Context.run(fn ->
      request = Support.request!(d, d.scope, input[:token])
      Support.transaction(d, &opened(d, &1, request))
      view(request)
    end)
  end

  @doc "The same view of the link, for whoever writes through it: the audit is not told it was opened."
  @spec check(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def check(%Deps{} = d, input),
    do: Context.run(fn -> view(Support.request!(d, d.scope, input[:token])) end)

  defp view(request) do
    %{
      secret_id: request.id,
      owner: request.owner,
      owner_user_id: request.owner_user_id,
      channel: request.channel,
      subject: request.subject,
      created_at: request.created_at,
      expires_at: request.expires_at,
      pin_required: request.pin_required
    }
  end

  defp opened(d, tx, request) do
    if d.secrets.count_audit(tx, request.id, :opened) < @max_opened,
      do: Support.log(d, tx, request, :opened, nil, %{channel: "web"})
  end
end
