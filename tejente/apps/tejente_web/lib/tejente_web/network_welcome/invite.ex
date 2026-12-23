defmodule TejenteWeb.NetworkWelcome.Invite do
  @moduledoc """
  ON23–ON25: the e-mails typed in the onboarding of a network, turned into invitations of the role Member.
  Every invitation goes through `CreateInvitation`, which authorizes it. What is said of a refused line is
  what the administrator already sees on the members screen (who is in, who is invited); nothing is said of
  a platform account (AUTH21), which is invited like any other.

  The batch is sent by `deliver_all/4` in a task of its own, so that closing the page stops nothing.
  """
  require Logger

  alias Tejente.Accounts.Users.Application.RegisterUser

  alias Tejente.Networks.Memberships.Application.{
    CreateInvitation,
    ListDirectory,
    ListInvitations
  }

  alias TejenteWeb.{Directory, Hidden, InvitationLink, Locale, MemberErrors, Setup}

  @max_lines 20
  # room for twenty addresses with the names a list is pasted with
  @max_text 5_200
  # what a pasted list puts around an address
  @around "[\\s,;<>\"'“”‘’«»]+"
  # `Marta Gil <marta@example.com>`: one address after a name
  @named ~r/\A[^<>@]*<\s*([^<>\s,;]+@[^<>\s,;]+)\s*>[\s,;]*\z/u
  # inside an address these are a mistake
  @punctuation ~r/[,;:<>()\[\]\\"“”‘«»]|\.\.|\.@|\A\./u
  @domain ~r/@[\p{L}\p{M}\p{N}-]+(\.[\p{L}\p{M}\p{N}-]+)+\z/u
  @role "role:member"
  # when nothing of the address can be part of an id
  @fallback_id "member"
  # the names the log and the permissions give to who is not a member
  @not_names ~w(system instance-admin)
  # how many numbers a taken id is tried with
  @attempts 100

  @type reason :: :invalid | :member | :invited | {:other, String.t()}
  @type refused :: %{email: String.t(), reason: reason()}
  @type created :: %{email: String.t(), invitation: map(), token: Hidden.t()}
  @type sent :: %{email: String.t(), link: Hidden.t(), mail: :sent | :unavailable | :failed}

  def max_lines, do: @max_lines
  def max_text, do: @max_text

  @doc """
  The addresses of a text, each once whatever its case: one per line, or several separated by commas,
  semicolons or spaces, without what surrounds them and without invisible characters. A line that cannot be
  told apart is returned whole, to be refused.
  """
  @spec lines(String.t()) :: {:ok, [String.t()]} | {:error, :empty | :too_long | :too_many}
  def lines(text) do
    if String.length(text) > @max_text do
      {:error, :too_long}
    else
      text
      |> String.split(~r/\R/u)
      |> Enum.flat_map(&addresses_in/1)
      |> Enum.uniq_by(&String.downcase/1)
      |> counted()
    end
  end

  defp addresses_in(line) do
    line = line |> String.replace(~r/[^\P{Cc}\t]|\p{Cf}/u, "") |> String.trim()

    case Regex.run(@named, line) do
      [_, address] -> [bare(address)]
      nil -> separated(line)
    end
  end

  defp separated(line) do
    parts =
      line
      |> String.split(~r/[\s,;]+/u)
      |> Enum.map(&bare/1)
      |> Enum.reject(&(&1 == ""))

    with_at = Enum.count(parts, &String.contains?(&1, "@"))

    # several addresses; beside a name in angle brackets, only when every part is one
    if with_at == length(parts) or (with_at > 1 and not String.contains?(line, ["<", ">"])),
      do: parts,
      else: [line]
  end

  defp bare(part),
    do: String.replace(part, Regex.compile!("\\A#{@around}|#{@around}\\z", "u"), "")

  defp counted([]), do: {:error, :empty}
  defp counted(emails) when length(emails) > @max_lines, do: {:error, :too_many}
  defp counted(emails), do: {:ok, emails}

  @doc "Invites what can be invited, in order. An error means `actor` may not invite in `network`."
  @spec create(Tejente.Shared.Actor.t(), String.t(), [String.t()]) ::
          {:ok, [created()], [refused()]} | {:error, term()}
  def create(actor, network, emails) do
    input = %{actor: actor, network: network}

    with {:ok, invitations} <- ListInvitations.run(input),
         {:ok, %{members: members}} <- ListDirectory.run(input) do
      known = %{member: addresses(members), invited: pending(invitations)}

      {created, refused} =
        emails |> Enum.map(&invite(input, &1, known)) |> Enum.split_with(&match?({:ok, _}, &1))

      {:ok, Enum.map(created, &elem(&1, 1)), Enum.map(refused, &elem(&1, 1))}
    end
  end

  @doc "Sends the batch in order, telling `page` of each as it goes; nobody need be listening."
  @spec deliver_all([{term(), created()}], pid(), String.t(), String.t()) :: :ok
  def deliver_all(batch, page, network_name, locale) do
    Enum.each(batch, fn {id, one} ->
      sent = deliver(one, network_name, locale)

      # the invitation stays pending on the members screen, where it can be sent again
      if sent.mail == :failed,
        do: Logger.warning("invitation mail not sent: #{one.invitation.id} stays pending")

      send(page, {:invitation_sent, id, sent})
    end)
  end

  # never fails and never logs the link: what could not be sent answers `:failed` with the link to copy
  defp deliver(%{invitation: invitation, token: token}, network_name, locale) do
    # a task has no language of its own
    Locale.put(locale)
    sent = InvitationLink.deliver(invitation, token.value, network_name)
    %{sent | link: Hidden.new(sent.link)}
  catch
    kind, reason ->
      what = if is_exception(reason), do: inspect(reason.__struct__), else: kind
      Logger.warning("invitation mail failed: #{what}")
      failed(invitation.email, token)
  end

  @doc "What is shown of an invitation whose e-mail did not leave."
  @spec failed(String.t(), Hidden.t()) :: sent()
  def failed(email, token),
    do: %{email: email, link: Hidden.new(InvitationLink.url(token.value)), mail: :failed}

  defp addresses(members),
    do: members |> Directory.emails() |> Map.values() |> MapSet.new(&String.downcase/1)

  defp pending(invitations),
    do: for(%{state: :pending, email: email} <- invitations, into: MapSet.new(), do: down(email))

  defp down(email), do: String.downcase(email)

  defp invite(input, email, known) do
    result =
      cond do
        not valid?(email) -> {:error, :invalid}
        MapSet.member?(known.member, down(email)) -> {:error, :member}
        MapSet.member?(known.invited, down(email)) -> {:error, :invited}
        true -> with_free_id(input, email, base_id(email), 1)
      end

    with {:error, reason} <- result, do: {:error, %{email: email, reason: reason}}
  end

  # the rule of the account that will accept it, and no punctuation a list left inside
  defp valid?(email),
    do:
      not String.match?(email, @punctuation) and String.match?(email, @domain) and
        RegisterUser.check(%{email: email}) == :ok

  defp base_id(email) do
    case email |> String.split("@") |> hd() |> Setup.slug() |> String.slice(0, 59) do
      "" -> @fallback_id
      slug -> String.trim_trailing(slug, "-")
    end
  end

  defp with_free_id(_input, _email, base, number) when number > @attempts,
    do: {:error, {:other, MemberErrors.describe(:actor_taken, %{actor_id: base})}}

  defp with_free_id(input, email, base, number) do
    id = if number == 1, do: base, else: "#{base}-#{number}"

    if id in @not_names do
      with_free_id(input, email, base, number + 1)
    else
      fields = %{email: email, actor_id: id, kind: :person, roles: [@role], admin: false}

      case CreateInvitation.run(Map.merge(input, fields)) do
        {:ok, %{invitation: invitation, token: token}} ->
          {:ok, %{email: email, invitation: invitation, token: Hidden.new(token)}}

        {:error, taken} when taken in [:actor_taken, :actor_reserved] ->
          with_free_id(input, email, base, number + 1)

        {:error, {:invalid, _, :email}} ->
          {:error, :invalid}

        {:error, error} ->
          {:error, {:other, MemberErrors.describe(error, fields)}}
      end
    end
  end
end
