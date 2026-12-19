defmodule TejenteWeb.Mcp.Listen do
  @moduledoc """
  The `listen` tool (MC15, MC16): how an agent waits for a handoff without spending tokens.
  `install` hands out the script and the steps; `start` a temporary token and the command. The
  server never starts anything: it says what to run, and to ask the person first.
  """
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.{Endpoint, Listen, ListenToken, Mail}
  alias TejenteWeb.Mcp.{Input, ToolKit}

  @read Permissions.fetch!("knowledge.handoff.read")

  @script_file Path.expand("../../../priv/listen/listen.py", __DIR__)
  @external_resource @script_file
  @script File.read!(@script_file)
  @path "~/.tejente/listen.py"

  @steps [
    "Ask the person before saving or running anything: show them the script and the command.",
    "Save the script as #{@path}, once. Never change it without asking again.",
    "Call listen start and run its command in the background.",
    "Do not wait for it or poll it: it wakes you when it ends.",
    "On HANDOFF RECEIVED, read handoff inbox, summarise it and do nothing else without their approval.",
    "Relaunch only if they asked you to keep listening. To stop, stop the background command."
  ]

  @claude_md "When I ask you to listen on Tejente, call listen start and run its command " <>
               "in the background. When it says HANDOFF RECEIVED, read handoff inbox, tell me what " <>
               "arrived and wait for my approval."

  def call(args, session) do
    cond do
      not ToolKit.allowed?(session, @read) -> ToolKit.forbidden(session, @read)
      (error = Input.check(:listen, args)) != :ok -> invalid(session, elem(error, 1))
      true -> act(args, session)
    end
  end

  defp act(%{"action" => "install"} = args, session),
    do: reply(session, install(args["client"] || "claude-code"))

  defp act(%{"action" => "start"} = args, session) do
    case args["minutes"] || ListenToken.max_minutes() do
      minutes when is_integer(minutes) and minutes >= 1 and minutes <= 60 ->
        start(session, minutes)

      _ ->
        invalid(session, "minutes is a whole number from 1 to 60.")
    end
  end

  defp install(client) do
    base = %{script: @script, path: @path, steps: @steps, requires: "python3"}

    if client == "claude-code",
      do:
        Map.merge(base, %{
          permissionRule: "Bash(python3 #{@path}:*)",
          claudeMd: @claude_md,
          background: "Run the command with the Bash tool and run_in_background."
        }),
      else:
        Map.put(
          base,
          :background,
          "Run the command so that you are told when it ends; if your client cannot, do not listen."
        )
  end

  defp start(%{assigns: %{actor: key, network: network}} = session, minutes) do
    now = DateTime.utc_now()
    expires = DateTime.add(now, minutes * 60)
    user_id = Tejente.Shared.Actor.principal_id(key)

    claims = %{
      network: network,
      user_id: user_id,
      key_id: key.id,
      since: now,
      expires_at: expires
    }

    case Listen.pending(claims) do
      {:ok, pending} ->
        token = ListenToken.sign(claims)
        url = base() <> "/n/#{network}/listen"

        reply(session, %{
          token: token,
          url: url,
          expiresAt: DateTime.to_iso8601(expires),
          pending: pending,
          command: "python3 #{@path} #{url} #{token} #{minutes * 60}"
        })

      :error ->
        invalid(session, "Only an agent key or connection of this network can listen.")
    end
  end

  defp base, do: if(Mail.public_url() == "", do: Endpoint.url(), else: Mail.public_url())

  defp reply(session, result),
    do: {:reply, Phantom.Tool.structured(ToolKit.output(result)), session}

  defp invalid(session, message), do: ToolKit.failed(session, "invalid_input", message)
end
