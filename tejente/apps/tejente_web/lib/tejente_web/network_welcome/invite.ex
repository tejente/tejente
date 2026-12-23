defmodule TejenteWeb.NetworkWelcome.Invite do
  @moduledoc """
  ON23–ON25: the e-mails typed in the onboarding of a network, turned into invitations of the role Member.
  Every invitation goes through `CreateInvitation`, which authorizes it. What is said of a refused line is
  what the administrator already sees on the members screen (who is in, who is invited); nothing is said of
  a platform account (AUTH21), which is invited like any other.
  """
  require Logger

  alias Tejente.Accounts.Users.Application.RegisterUser

  alias Tejente.Networks.Memberships.Application.{
    CreateInvitation,
    ListDirectory,
    ListInvitations
  }

  alias TejenteWeb.{Directory, InvitationLink, Locale, MemberErrors, Setup}

  @max_lines 20
  # twenty addresses as long as an address may be, and their line breaks
  @max_text 5_200
  @max_email 254
  @role "role:member"
  # when nothing of the address can be part of an id
  @fallback_id "member"
  # the names the log and the permissions give to who is not a member
  @not_names ~w(system instance-admin)
  # how many numbers a taken id is tried with
  @attempts 100

  @type reason :: :invalid | :member | :invited | {:other, String.t()}
  @type refused :: %{email: String.t(), reason: reason()}
  @type created :: %{email: String.t(), invitation: map(), token: String.t()}

  def max_lines, do: @max_lines
  def max_text, do: @max_text

  @doc "The addresses of a text, one per line, each once whatever its case and the spaces around."
  @spec lines(String.t()) :: {:ok, [String.t()]} | {:error, :empty | :too_long | :too_many}
  def lines(text) do
    if String.length(text) > @max_text do
      {:error, :too_long}
    else
      text
      |> String.split(~r/\R/u)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq_by(&String.downcase/1)
      |> counted()
    end
  end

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

  @doc """
  Sends the e-mail of one invitation. Never fails and never logs the link: what could not be sent answers
  `:failed` with the link to copy.
  """
  @spec deliver(created(), String.t(), String.t()) :: InvitationLink.sent()
  def deliver(%{invitation: invitation, token: token}, network_name, locale) do
    # a task has no language of its own
    Locale.put(locale)
    InvitationLink.deliver(invitation, token, network_name)
  catch
    kind, reason ->
      what = if is_exception(reason), do: inspect(reason.__struct__), else: kind
      Logger.warning("invitation mail not sent: #{what}")
      failed(invitation.email, token)
  end

  @doc "What is shown of an invitation whose e-mail did not leave."
  @spec failed(String.t(), String.t()) :: InvitationLink.sent()
  def failed(email, token), do: %{email: email, link: InvitationLink.url(token), mail: :failed}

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

  # the rule of the account that will accept it
  defp valid?(email),
    do: byte_size(email) <= @max_email and RegisterUser.check(%{email: email}) == :ok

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
          {:ok, %{email: email, invitation: invitation, token: token}}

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
