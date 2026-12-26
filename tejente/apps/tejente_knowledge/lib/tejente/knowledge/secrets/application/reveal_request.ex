defmodule Tejente.Knowledge.Secrets.Application.RevealRequest do
  @moduledoc """
  OS26: hands the pasted text to who asked for it, once, and destroys it. `cmd`: `secret_id` and
  `owner_user_id`. Returns `%{content: text, subject: subject}`, so the screen says which request the
  text answers.

  Only the requester: the member and the account behind it, so neither the administrator nor another account
  under the same name. And only a person signed in on the web: a call of an agent's key, or one nobody is
  attributed to, is refused, whatever the delivery edge lets through. A text that cannot be opened (no key, or
  another one) destroys nothing.
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.SecretRequest
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{secret_id: id, owner_user_id: user_id}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      :ok = Context.writable!(d)

      if Context.provenance(d) != %{human: true},
        do: Context.fail!(:forbidden, "A requested secret is read only on the web, signed in")

      :ok = Support.cipher!(d)

      Support.transaction(d, &take(d, &1, actor, mine!(d, &1, id, actor, user_id)))
    end)
  end

  defp mine!(d, tx, id, actor, user_id) do
    case d.secret_requests.get(tx, id) do
      %SecretRequest{owner: owner, owner_user_id: ^user_id} = request when owner == actor.id ->
        request

      _ ->
        Context.fail!(:not_found, "Secret not found")
    end
  end

  # raising rolls back, so what does not open is still there
  defp take(d, tx, actor, request) do
    case d.secret_requests.take(tx, request.id, Context.now(d)) do
      {:ok, sealed} ->
        open!(d, tx, actor, request, sealed)

      :gone ->
        Context.fail!(:invalid_transition, "There is nothing to read in that request")
    end
  end

  defp open!(d, tx, actor, request, %{ciphertext: ciphertext, iv: iv}) do
    case d.secret_cipher.open(d.scope, request.id, ciphertext, iv) do
      {:ok, text} ->
        :ok = Support.log(d, tx, request, :collected, actor.id, %{channel: "web"})
        %{content: text, subject: request.subject}

      {:error, _} ->
        Support.unavailable!()
    end
  end
end
