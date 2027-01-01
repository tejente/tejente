defmodule TejenteWeb.NetworkImportControllerTest do
  # NI16 (SPRINT-182): the doors by which the page of an import sends the package: a person signed in who may
  # import, read again on each request.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.RevokeRole
  alias Tejente.Networks.Networks.Domain.NetworkImport
  alias TejenteWeb.NetworkImports
  alias TejenteWeb.Test.{BrowserUpload, McpHelpers, WebHelpers}

  @base "/admin/networks/imports"

  setup %{conn: conn} do
    WebHelpers.with_vault()
    {conn, instance} = log_in(conn, ["instance_admin"])
    conn = put_req_header(conn, "accept-language", "en")
    %{page: BrowserUpload.open(conn, "/admin/networks/import"), instance: instance}
  end

  defp request_id, do: "req-#{System.unique_integer([:positive])}"

  defp start(page, size, email \\ "a@example.com"),
    do:
      BrowserUpload.fetch(page, :post, @base, %{
        "request_id" => request_id(),
        "size" => size,
        "email" => email
      })

  defp put_part(page, id, number, data),
    do: BrowserUpload.fetch(page, :put, "#{@base}/#{id}/parts/#{number}", data)

  defp show(page, id), do: BrowserUpload.fetch(page, :get, "#{@base}/#{id}")

  defp submit(page, id, params),
    do: BrowserUpload.fetch(page, :post, "#{@base}/#{id}/submit", params)

  test "NI16 it answers the parts to send and those received", %{page: conn} do
    size = NetworkImport.part_size() + 3
    body = start(conn, size) |> json_response(200)
    assert %{"id" => id, "state" => "uploading", "parts" => 2, "received" => []} = body
    assert body["part_size"] == NetworkImport.part_size()

    assert put_part(conn, id, 2, "abc").status == 204
    assert %{"received" => [2]} = show(conn, id) |> json_response(200)
  end

  test "NI16 a part of another size, or larger than any, is refused", %{page: conn} do
    %{"id" => id} = start(conn, 10) |> json_response(200)
    assert put_part(conn, id, 1, "short").status == 422
    assert put_part(conn, id, 2, "abc").status == 422
    assert put_part(conn, id, 1, :binary.copy("a", NetworkImport.part_size() + 1)).status == 413
    assert %{"received" => []} = show(conn, id) |> json_response(200)
  end

  test "NI16 the size limit is said before anything is sent", %{page: conn} do
    body = start(conn, NetworkImports.max_bytes() + 1) |> json_response(422)
    assert body["error"] =~ "larger than"
    assert body["field"] == "file"
  end

  test "NI16 submitting queues it, and each refusal names its field", %{
    page: conn,
    instance: instance
  } do
    %{"id" => id} = start(conn, 3) |> json_response(200)
    submit = fn params -> submit(conn, id, params) end

    assert submit.(%{"email" => "a@example.com"}) |> json_response(422) |> Map.get("field") ==
             "file"

    assert put_part(conn, id, 1, "abc").status == 204

    assert %{"field" => "email"} = submit.(%{"email" => "nonsense"}) |> json_response(422)

    assert %{"field" => "email", "error" => error} =
             submit.(%{"email" => instance.email}) |> json_response(422)

    assert error =~ "another account"

    assert %{"field" => "network_id"} =
             submit.(%{"email" => "a@example.com", "network_id" => "No Way"})
             |> json_response(422)

    assert %{"state" => "queued"} =
             submit.(%{"email" => "a@example.com"}) |> json_response(200)

    # nothing more is taken once it is handed over
    assert put_part(conn, id, 1, "abc").status == 409
  end

  test "NI16 the e-mail is refused before anything is uploaded, by the rule of handing it over",
       %{
         page: page,
         instance: instance
       } do
    for email <- ["nonsense", "", instance.email] do
      assert %{"field" => "email"} = start(page, 3, email) |> json_response(422)
    end

    assert {:ok, []} = NetworkImports.list(instance.actor)
  end

  test "NI16 only the instance account, read again on each request", %{
    page: page,
    instance: instance
  } do
    %{"id" => id} = start(page, 3) |> json_response(200)

    McpHelpers.create_network("importers", [])
    {admin_conn, admin} = log_in(build_conn())
    McpHelpers.add_member("importers", admin, "ana", [], true)

    for {other, status} <- [
          {BrowserUpload.open(admin_conn, "/n/importers"), 403},
          {BrowserUpload.open(build_conn(), "/log-in"), 401}
        ] do
      assert start(other, 3).status == status
      assert put_part(other, id, 1, "abc").status == status
      assert show(other, id).status == status
      assert submit(other, id, %{"email" => "a@example.com"}).status == status
    end

    english = put_req_header(build_conn(), "accept-language", "en")

    assert %{"error" => error} =
             BrowserUpload.open(english, "/log-in") |> start(3) |> json_response(401)

    assert error =~ "Reload the page"

    :ok =
      RevokeRole.run(%{
        user_id: instance.id,
        role: "instance_admin",
        actor: Tejente.Shared.Actor.system()
      })

    assert put_part(page, id, 1, "abc").status == 403
    assert start(page, 3).status == 403
  end
end
