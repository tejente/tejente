defmodule TejenteWeb.OpenFormController do
  @moduledoc """
  The public page of an open link of a form (FM63-FM70, ADR-153), for who has no account. `GET /f` is an
  empty page: the network and the token travel after `#`. Its script posts them, and what was written, in
  the body, which `TejenteWeb.OpenFormBody` keeps out of the parameters and so out of the logs.

  It reads the form of the link and nothing else, and writes one submission. Every link that does not work
  (revoked, ended, unknown, malformed, of a form that takes nothing, of a network that does not serve)
  answers the same bytes, no sooner than a fixed time, so that the time says nothing either.

  What was written is held as `TejenteWeb.Typed`, which prints none of it. A failure is logged by its kind
  only: its message and stack could hold what was sent.
  """
  use TejenteWeb, :controller

  alias Tejente.Knowledge.Forms.Application.{KnownLink, OpenByLink, SubmitByLink}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias TejenteWeb.{ClientIp, Composition, Format, FormFields, FormInput, RateWindow, Typed}

  require Logger

  # FM66: submissions by address and hour, on each link: a help, the limit of the link is what holds
  @per_address 10
  @hour_ms 3_600_000
  @dead_floor_ms 250

  def show(conn, _params),
    do: render(conn, :show, lang: Gettext.get_locale(TejenteWeb.Gettext))

  def open(conn, _params) do
    guarded(conn, fn body, started ->
      with {:ok, deps, network} <- context(body["network"], body["token"]),
           {:ok, view} <- OpenByLink.run(deps, %{token: body["token"]}) do
        html(conn, fragment(view, network, %Typed{}, %{}, request_id()))
      else
        _ -> gone(conn, started)
      end
    end)
  end

  def submit(conn, _params) do
    guarded(conn, fn body, started ->
      case context(body["network"], body["token"]) do
        {:ok, deps, network} -> send_to(conn, deps, network, body, started)
        :error -> gone(conn, started)
      end
    end)
  end

  defp send_to(conn, deps, network, body, started, tries \\ 2) do
    token = body["token"]
    seen = version(body["version"])

    case OpenByLink.run(deps, %{token: token, seen: seen}) do
      {:ok, view} ->
        typed = typed(view, body["form_data"])

        cond do
          not request?(body["request"]) -> unreadable(conn)
          seen == view.version -> accept(conn, deps, network, {view, typed}, body, started, tries)
          true -> changed(conn, view, network, typed, body)
        end

      {:error, _} ->
        gone(conn, started)
    end
  end

  defp accept(conn, deps, network, {view, %Typed{values: values} = typed}, body, started, tries) do
    case FormInput.read(view.fields, values) do
      {data, problems} when problems == %{} ->
        input = %{
          token: body["token"],
          request_id: body["request"],
          version: view.version,
          data: data
        }

        case SubmitByLink.run(deps, input, %{admit: gate(conn, network, body["token"])}) do
          {:ok, %{submission_id: reference}} ->
            done(conn, reference)

          {:error, %DomainError{code: :form_changed}} when tries > 0 ->
            send_to(conn, deps, network, body, started, tries - 1)

          {:error, error} ->
            refused(conn, error, {view, network, typed, body}, started)
        end

      {_, problems} ->
        errors =
          for field <- view.fields, problem = problems[field.key], into: %{} do
            {field.key, FormFields.message(field, problem)}
          end

        wrong(conn, {view, network, typed, body}, errors)
    end
  end

  # what the page makes (FM67); anything else did not come from it
  defp request?(id), do: is_binary(id) and Regex.match?(~r/\A[A-Za-z0-9_-]{16,64}\z/, id)

  # ── what is answered ────────────────────────────────────────────────────────

  defp unreadable(conn),
    do:
      answer(
        conn,
        422,
        :bad_request,
        gettext(
          "What this page sent could not be read. Copy what you wrote, reload the page and send again."
        )
      )

  # the version is the one thing said when the fields changed, with what still fits kept (FM68)
  defp changed(conn, view, network, %Typed{values: values}, body) do
    kept = FormInput.keep(view[:seen_fields] || [], view.fields, values)
    html = fragment(view, network, %Typed{values: kept}, %{}, body["request"])

    answer(
      conn,
      409,
      :form_changed,
      gettext(
        "The form changed while you were filling it in. Check your answers before sending."
      ),
      %{html: html}
    )
  end

  defp wrong(conn, {view, network, typed, body}, errors) do
    first = Enum.find(view.fields, &errors[&1.key])

    answer(conn, 422, :invalid, gettext("Check the fields marked."), %{
      html: fragment(view, network, typed, errors, body["request"]),
      focus: first && FormFields.dom_id(first.key)
    })
  end

  defp refused(conn, %{code: :forbidden_data, details: %{field: key}}, sent, _started) do
    message = gettext("It holds data that this form does not take. Remove it and send again.")
    wrong(conn, sent, %{key => message})
  end

  defp refused(conn, %{code: :daily_limit_reached, details: %{until: until}}, _sent, _started),
    do:
      answer(
        conn,
        429,
        :daily_limit_reached,
        gettext("This form takes no more submissions until %{when} UTC.",
          when: Format.datetime(until)
        )
      )

  defp refused(conn, %{code: :rate_limited}, _sent, _started),
    do:
      answer(
        conn,
        429,
        :rate_limited,
        gettext("Too many have been sent from here. Wait a while and try again.")
      )

  defp refused(conn, %{code: :request_reused}, _sent, _started),
    do:
      answer(
        conn,
        409,
        :request_reused,
        gettext(
          "What this page sent before was already received. Reload the page to send another."
        )
      )

  defp refused(conn, %{code: :invalid_input}, _sent, _started),
    do:
      answer(
        conn,
        422,
        :invalid_input,
        gettext("What you wrote is too large. Shorten the longest texts and send again.")
      )

  defp refused(conn, _gone, _sent, started), do: gone(conn, started)

  defp done(conn, reference) do
    html =
      Phoenix.Template.render_to_string(TejenteWeb.OpenFormHTML, "received", "html",
        reference: reference
      )

    conn |> put_status(200) |> json(%{html: html})
  end

  defp answer(conn, status, code, message, extra \\ %{}),
    do:
      conn
      |> put_status(status)
      |> json(Map.merge(%{error: code, message: message}, extra))

  # one answer, whatever was wrong: nothing in it, headers included, depends on the link
  defp gone(conn, started) do
    floor = Application.get_env(:tejente_web, :open_form_dead_floor_ms, @dead_floor_ms)
    spent = System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)
    Process.sleep(max(floor - spent, 0))

    conn
    |> delete_resp_header("x-request-id")
    |> answer(
      404,
      :gone,
      gettext(
        "This link does not work. It may have been closed or have expired, or be incomplete. " <>
          "Nothing was sent."
      )
    )
  end

  defp fragment(view, network, typed, errors, request) do
    Phoenix.Template.render_to_string(TejenteWeb.OpenFormHTML, "form", "html",
      view: view,
      network_name: network,
      values: typed,
      errors: errors,
      request: request
    )
  end

  # ── what is asked ───────────────────────────────────────────────────────────

  # The network of the link, only while it is active; the deps name it, the page its name. The token is
  # looked for first: nothing else of the network is read for one that is nobody's (FM79).
  defp context(network, token) when is_binary(network) and byte_size(network) <= 63 do
    with true <- String.valid?(network) and not String.contains?(network, <<0>>),
         true <- KnownLink.run(Composition.link_deps(network), token),
         {:ok, config, :active, name} <- Composition.load_named(network) do
      deps = Composition.deps(network, config, caller: %{actor: "system"})
      {:ok, deps, %{id: network, name: name}}
    else
      _ -> :error
    end
  end

  defp context(_network, _token), do: :error

  defp guarded(conn, act) do
    started = System.monotonic_time()
    body = Map.get(conn.private, :open_form, fn -> %{} end)

    try do
      case body.() do
        :too_large -> too_large(conn)
        fields -> act.(fields, started)
      end
    rescue
      error -> failed(conn, inspect(error.__struct__))
    catch
      kind, _ -> failed(conn, to_string(kind))
    end
  end

  # before anything of the link is looked at, so it is the same for every one
  defp too_large(conn),
    do:
      answer(
        conn,
        413,
        :too_large,
        gettext("What you wrote is too large. Shorten the longest texts and send again.")
      )

  defp failed(conn, kind) do
    Logger.error("open form failed (#{kind})")
    answer(conn, 500, :failed, gettext("It could not be done now. Try again."))
  end

  defp version(seen) when is_integer(seen), do: seen

  defp version(seen) when is_binary(seen) and byte_size(seen) <= 9 do
    case Integer.parse(seen) do
      {number, ""} -> number
      _ -> nil
    end
  end

  defp version(_seen), do: nil

  # only text, of the fields the form has
  defp typed(view, %{} = given) do
    keys = Enum.map(view.fields ++ (view[:seen_fields] || []), & &1.key)

    values =
      for key <- keys, value = given[key], is_binary(value), into: %{}, do: {key, value}

    %Typed{values: values}
  end

  defp typed(_view, _given), do: %Typed{}

  defp gate(conn, %{id: network}, token) do
    address = :crypto.hash(:sha256, ClientIp.of(conn))
    link = :crypto.hash(:sha256, to_string(token))

    fn -> RateWindow.count({:open_form, network, link, address}, @hour_ms) <= @per_address end
  end

  defp request_id, do: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
end
