defmodule Tejente.Knowledge.Forms.Application.ByLink do
  @moduledoc false
  # The whole authority of an open link (FM61, ADR-153): the token of a living link of a form that takes
  # submissions, in a network that writes. It names no member and no actor, and only the two use cases of
  # the public page ask for it. Whatever fails is the same refusal.
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.FormLink
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @token_bytes 43

  @spec gone() :: DomainError.t()
  def gone, do: DomainError.new(:link_gone, "This link does not work")

  @doc "`{link, form, area}` of `token` as `reader` sees them now, or raises `gone/0`."
  def open!(%Deps{} = d, reader, token) do
    # whatever was given is looked for, so that a malformed token costs as an unknown one
    given = if is_binary(token), do: token, else: ""
    found = d.forms.find_link(reader, FormLink.hash_token(given))

    with true <- Context.writable?(d),
         true <- byte_size(given) == @token_bytes,
         %FormLink{} = link <- found,
         true <- FormLink.alive?(link, Context.now(d)),
         form when not is_nil(form) <- Support.form(d, reader, link.form_id),
         %{} = area <- d.areas.get(d.scope, form.area),
         true <- Support.takes?(form, area) do
      {link, form, area}
    else
      _ -> raise gone()
    end
  end
end
