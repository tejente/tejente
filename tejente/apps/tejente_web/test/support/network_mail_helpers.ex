defmodule TejenteWeb.Test.NetworkMailHelpers do
  @moduledoc """
  The mail of the instance and of the networks in tests: both through Resend, whose posts reach the test as
  `{:instance_mail, body}` and `{:network_mail, body}`, so a test sees by which way each message went.
  """
  alias Tejente.Networks.Settings.Application.{GetNetworkMail, SaveNetworkMail}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Mail

  @instance_from "Instance <instance@tejente.es>"

  @doc "Puts the configuration of both ways back when the test ends."
  def restore_mail do
    Enum.each([Mail, Mail.NetworkMail], &restore(&1, Application.get_env(:tejente_web, &1)))
  end

  defp restore(key, previous) do
    ExUnit.Callbacks.on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, key, previous),
        else: Application.delete_env(:tejente_web, key)
    end)
  end

  @doc "The mail of the instance, answering `status`."
  def instance_mail(status \\ 200) do
    Application.put_env(:tejente_web, Mail,
      adapter: Mail.Resend,
      api_key: "re_instance",
      from: @instance_from,
      public_url: "http://localhost",
      post: post(:instance_mail, status)
    )
  end

  def no_instance_mail,
    do:
      Application.put_env(:tejente_web, Mail, adapter: Mail.None, public_url: "http://localhost")

  @doc "What the mail of the networks answers."
  def network_answers(status \\ 200),
    do: Application.put_env(:tejente_web, Mail.NetworkMail, post: post(:network_mail, status))

  defp post(tag, status) do
    test = self()

    fn _url, headers, body ->
      {_, "Bearer " <> key} = List.keyfind(headers, "authorization", 0)
      send(test, {tag, body |> JSON.decode!() |> Map.put("key", key)})
      {:ok, status, "{}"}
    end
  end

  @doc "Saves a Resend mail for `network` as its administrator `user`, with no test."
  def own_mail(network, user, from \\ nil, key \\ "re_network") do
    :ok =
      SaveNetworkMail.run(%{
        actor: Actor.user(user.id, []),
        network: network,
        provider: "resend",
        from: from || "#{network}@own.es",
        secret: key,
        test: fn _ -> :ok end
      })
  end

  @doc "What the administrator `user` sees of the mail of `network`."
  def view(network, user) do
    {:ok, view} = GetNetworkMail.run(%{actor: Actor.user(user.id, []), network: network})
    view
  end
end
