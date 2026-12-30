defmodule Tejente.Knowledge.Forms.Application.SubmitByLink do
  @moduledoc """
  What somebody with no account sends through an open link (FM61, FM65-FM67, ADR-153). The token is all the
  authority: it writes one submission in its form, and nothing is read back but a reference that opens
  nothing. No member, role or permission is asked for, nothing of who made the link goes into what is
  written, and the case a destination opens is opened as for anybody else (FM39).

  `input`: `token`, `request_id` (made by the page, 16 to 64 characters of a URL), `version` (the one the
  page showed) and `data` (value by field key). `opts`: `admit`, a function asked before a new submission is
  stored, that answers `false` when the sender's address sent too many (FM66). Returns
  `{:ok, %{submission_id}}`.

  The same `request_id` on the same link with the same data is the same submission; with other data it is
  refused (`request_reused`) and nothing of the first is told. The link takes its `daily_limit` a day (UTC),
  counted under the lock of the area and apart from the limit of the members.
  """
  alias Tejente.Knowledge.Forms.Application.{ByLink, Support}
  alias Tejente.Knowledge.Forms.Domain.{FormLink, Submission, Values}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input, opts \\ %{}) do
    # nobody is attributed: what is done here is done by the link
    d = %{d | scope: %{d.scope | caller: %{actor: "system"}}}

    Support.quietly("open form submit", fn -> send_in(d, input, opts) end)
  end

  defp send_in(d, input, opts) do
    with {:ok, result} <- Context.run(fn -> submit(d, input, opts) end) do
      # whatever it does, the submission is in: its result is never that of the case
      _ = d.case_opener.open(d, result.submission_id, %{})
      {:ok, result}
    end
  end

  defp submit(d, input, opts) do
    {_link, form, area} = ByLink.open!(d, d.scope, input[:token])
    request_id = request_id!(input[:request_id])
    :ok = allowed_early!(d, form, area, input)
    digest = digest(request_id, input[:data])

    d.uow.in_area(d.scope, form.area, &once(d, &1, input, opts, {request_id, digest}))
  end

  # forbidden data is refused before anybody waits for the area. A published version never changes, so what
  # the page filled in can be checked now; `store/6` checks again, since the policy of the area may change.
  # Data that does not fit is left for it to say, after what goes before (FM68).
  defp allowed_early!(d, %{version: seen} = form, area, %{version: seen} = input) do
    version = d.forms.get_version(d.scope, form.id, seen)

    case Values.check(version.fields, input[:data]) do
      {:ok, data} -> Support.allowed!(d, area, data)
      {:error, _} -> :ok
    end
  end

  defp allowed_early!(_d, _form, _area, _input), do: :ok

  # again, under the lock: it may have been revoked, paused or filled meanwhile
  defp once(d, tx, input, opts, {request_id, digest}) do
    {link, form, area} = ByLink.open!(d, tx, input[:token])
    key = key(link, request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> store(d, tx, {link, form, area}, input, opts, {key, digest})
      %{digest: ^digest} = done -> %{submission_id: done.submission_id}
      _other -> reused!()
    end
  end

  defp store(d, tx, {link, form, area}, input, opts, {key, digest}) do
    version = d.forms.get_version(tx, form.id, form.version)
    at = Context.now(d)
    today = DateTime.to_date(at)
    day = d.forms.link_day(tx, link.id, today)
    if not Support.open_now?(d, form.area), do: raise(ByLink.gone())
    :ok = same_version!(form, input[:version])
    :ok = room!(link, day, today)
    data = Context.ok!(Values.check(version.fields, input[:data]))
    :ok = Support.allowed!(d, area, data)
    :ok = admit!(opts)

    sent =
      Submission.new(%{
        id: Context.next_id(d, "submission"),
        form_id: form.id,
        version: form.version,
        area: form.area,
        origin: :link,
        by: nil,
        at: at,
        data: data,
        link_id: link.id,
        link_name: link.name
      })

    :ok = d.forms.save_submission(tx, sent)
    :ok = d.forms.save_link(tx, FormLink.used(link, at))
    ctx = Context.new(d, %{id: link.id, kind: :open_link, roles: []})

    event =
      Support.emit(ctx, tx, "FormSubmitted", form, %{
        submission_id: sent.id,
        version: form.version,
        link_id: link.id
      })

    what = "Open link #{link.name} of form #{form.id} (#{form.name})"
    day = Support.count(ctx, tx, area, event, day, link.daily_limit, what, form.id)
    :ok = d.forms.save_link_day(tx, link.id, today, day)
    :ok = d.idempotency.save(tx, key, %{submission_id: sent.id, digest: digest})
    %{submission_id: sent.id}
  end

  defp request_id!(id) do
    if is_binary(id) and Regex.match?(~r/\A[A-Za-z0-9_-]{16,64}\z/, id),
      do: id,
      else: Context.fail!(:invalid_input, "The request has no identifier: reload the page")
  end

  # by link: the same id on another link is another request (FM67)
  defp key(link, request_id),
    do:
      Context.idempotency_key(
        "form_link_submit",
        "#{link.id}:#{Base.encode16(:crypto.hash(:sha256, request_id), case: :lower)}"
      )

  # keyed with the request id, which is stored nowhere: what is kept cannot be guessed from the data
  defp digest(request_id, data),
    do:
      :hmac
      |> :crypto.mac(:sha256, request_id, :erlang.term_to_binary(data, [:deterministic]))
      |> Base.encode64()

  @spec reused!() :: no_return()
  defp reused!,
    do: Context.fail!(:request_reused, "What this page sent was already received")

  defp same_version!(%{version: version}, version), do: :ok

  defp same_version!(_form, _seen),
    do: Context.fail!(:form_changed, "The form changed while it was being filled in")

  defp room!(%{daily_limit: limit}, %{sent: sent}, _today) when sent < limit, do: :ok

  defp room!(_link, _day, today),
    do:
      Context.fail!(
        :daily_limit_reached,
        "This link takes no more submissions until #{DateTime.to_iso8601(Support.next_day(today))}",
        %{until: Support.next_day(today)}
      )

  defp admit!(%{admit: admit}) do
    if admit.(),
      do: :ok,
      else: Context.fail!(:rate_limited, "Too many were sent from here: wait a while")
  end

  defp admit!(_opts), do: :ok
end
