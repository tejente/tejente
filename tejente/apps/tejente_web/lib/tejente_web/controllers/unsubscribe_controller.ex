defmodule TejenteWeb.UnsubscribeController do
  @moduledoc """
  The public page of the link of a workflow mail (WF53, ADR-125). `GET /unsubscribe` is an empty page: the
  token travels after `#`. Its script posts it, in the body, to read which workflow it is and, once the person
  confirms, to end that subscription. No session is needed and nothing else can be done from here. Only the
  `POST` of the confirmation changes anything, as mail scanners open the links of a mail. A used, forged or
  unknown link, one of another kind and one of a network that does not serve answer the same.
  """
  use TejenteWeb, :controller

  alias Tejente.Knowledge.Follows.Application.{PeekStop, Stop}
  alias TejenteWeb.{Composition, UnsubscribeToken}

  def show(conn, _params),
    do: render(conn, :show, lang: Gettext.get_locale(TejenteWeb.Gettext))

  def open(conn, params) do
    with {:ok, deps, id} <- link(params["token"]),
         {:ok, %{workflow: name}} <- PeekStop.run(deps, %{id: id}) do
      json(conn, %{workflow: name, question: question(name)})
    else
      _ -> refuse(conn)
    end
  end

  def confirm(conn, params) do
    with {:ok, deps, id} <- link(params["token"]),
         {:ok, _removed} <- Stop.run(deps, %{id: id}) do
      json(conn, %{message: gettext("Done: you will get no more of these e-mails.")})
    else
      _ -> refuse(conn)
    end
  end

  # the status is read now: the projection the use case also looks at may lag behind a suspension
  defp link(token) do
    with {:ok, %{network: network, subscription: id}} <- UnsubscribeToken.verify(token),
         {:ok, config, :active} <- Composition.load_config(network) do
      {:ok, Composition.deps(network, config), id}
    else
      # a suspended network answers `{:ok, config, :suspended}`, which must not pass as deps
      _ -> :error
    end
  end

  defp question(nil), do: gettext("Stop the e-mails of this workflow subscription?")

  defp question(name),
    do: gettext("Stop the e-mails about the workflow \"%{name}\"?", name: name)

  defp refuse(conn) do
    conn
    |> put_status(404)
    |> json(%{
      error: :gone,
      message: gettext("This link does not work. It may have been used already or be incomplete.")
    })
  end
end
