defmodule TejenteWeb.NetworkImportController do
  @moduledoc """
  The doors by which the page of an import sends the package of a network (NI16, ADR-158): ask for it, each
  part, how it stands and hand it over. Who asks is a person signed in with a session of the browser, read
  again on each request; every use case asks whether they may import. One part is in memory at a time.
  """
  use TejenteWeb, :controller

  alias Tejente.Networks.Networks.Application.Imports
  alias Tejente.Networks.Networks.Domain.{Network, NetworkImport}
  alias TejenteWeb.{Format, NetworkImports}

  require Logger

  plug :signed_in

  # the e-mail is judged here, by the rule of handing over, so that no upload is wasted on a wrong one
  def create(conn, %{"request_id" => request_id, "size" => size, "email" => email}) do
    with :ok <- NetworkImports.check_administrator(actor(conn), text(email)),
         {:ok, job} <- NetworkImports.start(actor(conn), %{request_id: request_id, size: size}) do
      answer_status(conn, job.id)
    else
      {:error, error} -> refused(conn, error)
    end
  end

  def create(conn, _params), do: refused(conn, :bad_request)

  def show(conn, %{"id" => id}), do: answer_status(conn, id)

  def part(conn, %{"id" => id, "number" => number}) do
    # asked before anything is read
    with :ok <- Imports.authorize(actor(conn)),
         {number, ""} <- Integer.parse(number),
         {:ok, data, conn} <- body(conn) do
      case NetworkImports.put_part(actor(conn), id, number, data) do
        :ok -> kept(conn, id, number)
        {:error, error} -> refused(conn, error)
      end
    else
      {:error, error} -> refused(conn, error)
      {:too_long, conn} -> refused(conn, :part_too_long)
      _ -> refused(conn, {:invalid, NetworkImport, :part})
    end
  end

  # NI24: the password comes in the body, and whatever fails while it is at hand says only its kind
  def unlock(conn, %{"id" => id} = params) do
    case NetworkImports.unlock(actor(conn), id, params["password"]) do
      :ok -> json(conn, %{})
      {:error, error} -> refused(conn, error)
    end
  rescue
    error ->
      Logger.error("import not unlocked: #{inspect(error.__struct__)}")
      refused(conn, :unavailable)
  end

  def submit(conn, %{"id" => id} = params) do
    input = %{email: text(params["email"]), network_id: text(params["network_id"])}

    case NetworkImports.submit(actor(conn), id, input) do
      {:ok, job} -> json(conn, %{state: job.state})
      {:error, error} -> refused(conn, error)
    end
  end

  defp signed_in(%{assigns: %{current_actor: %{kind: :anonymous}}} = conn, _opts) do
    message = gettext("Your session has ended. Reload the page and sign in.")
    conn |> put_status(401) |> json(%{error: message}) |> halt()
  end

  defp signed_in(conn, _opts), do: conn

  defp actor(conn), do: conn.assigns.current_actor
  defp text(value), do: if(is_binary(value), do: value)

  defp body(conn) do
    length = NetworkImport.part_size()

    case read_body(conn, length: length, read_length: 1_048_576, read_timeout: 60_000) do
      {:ok, data, conn} -> {:ok, data, conn}
      {:more, _, conn} -> {:too_long, conn}
      {:error, _} -> {:error, :interrupted}
    end
  end

  # NI24: the first part says whether the file has a password, before anything else is sent
  defp kept(conn, id, 1) do
    case NetworkImports.status(actor(conn), id) do
      {:ok, %{locked: true}} -> json(conn, %{locked: true})
      _ -> send_resp(conn, 204, "")
    end
  end

  defp kept(conn, _id, _number), do: send_resp(conn, 204, "")

  defp answer_status(conn, id) do
    case NetworkImports.status(actor(conn), id) do
      {:ok, %{import: job, parts: parts, locked: locked}} ->
        json(conn, %{
          id: job.id,
          state: job.state,
          part_size: NetworkImport.part_size(),
          parts: NetworkImport.parts(job),
          received: parts,
          locked: locked
        })

      {:error, error} ->
        refused(conn, error)
    end
  end

  defp refused(conn, error) do
    {status, field, message} = refusal(error)
    conn |> put_status(status) |> json(%{error: message, field: field})
  end

  defp refusal({:forbidden, _}),
    do: {403, nil, gettext("You are not allowed to import networks.")}

  defp refusal({:not_found, _, _}),
    do: {404, nil, gettext("That import no longer exists. Choose the file and send it again.")}

  defp refusal({:too_large, max}),
    do:
      {422, "file",
       gettext("The file is larger than the %{size} this Tejente takes.", size: Format.bytes(max))}

  defp refusal({:invalid, NetworkImport, :size}),
    do: {422, "file", gettext("The file is empty.")}

  defp refusal({:invalid, NetworkImport, :email}),
    do: {422, "email", gettext("Write a valid e-mail.")}

  defp refusal(:account_not_eligible),
    do:
      {422, "email",
       gettext(
         "That e-mail is of an account that runs this Tejente. To administer a network, that person needs another account."
       )}

  defp refusal({:invalid, Network, :id}),
    do: {422, "network_id", gettext("Use lowercase letters, numbers and hyphens.")}

  defp refusal(:wrong_password),
    do:
      {422, "password",
       gettext(
         "That password does not open the file. If it is the right one, the file is damaged."
       )}

  defp refusal(:no_password),
    do: {422, "password", gettext("Write the password of the file.")}

  defp refusal(:password_required),
    do: {422, "password", gettext("This file has a password. Write it.")}

  defp refusal(:not_requester),
    do:
      {403, "file",
       gettext(
         "Another account began this upload, and only that one can open the file with its password. To import it yourself, upload the file again."
       )}

  defp refusal(:not_protected),
    do: {422, "password", gettext("That file has no password.")}

  defp refusal(:too_many_passwords),
    do:
      {422, "file",
       gettext("Too many wrong passwords: the file was removed. Choose it and send it again.")}

  defp refusal({:protection, _}),
    do:
      {422, "file",
       gettext(
         "The file is protected in a way this Tejente does not take. Update this server, or export the network again."
       )}

  defp refusal(:upload_incomplete),
    do: {422, "file", gettext("The file did not arrive whole. Press the button again.")}

  defp refusal({:invalid_transition, _}),
    do: {409, "file", gettext("This import no longer takes the file. Look at it below.")}

  defp refusal(:part_too_long),
    do: {413, "file", gettext("The file did not arrive whole. Press the button again.")}

  defp refusal({:invalid, NetworkImport, _}),
    do: {422, "file", gettext("The file did not arrive whole. Press the button again.")}

  defp refusal(:bad_request),
    do: {400, "file", gettext("The file did not arrive whole. Press the button again.")}

  # the place where the parts are kept, or a connection that broke: it is tried again
  defp refusal(_),
    do: {503, nil, gettext("The server cannot keep the file now.")}
end
