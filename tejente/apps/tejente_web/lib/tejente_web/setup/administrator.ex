defmodule TejenteWeb.Setup.Administrator do
  @moduledoc """
  ON15–ON18: the first administrator of the first network, always an account other than the one of the
  instance. It goes through the ordinary invitation (create, register, accept), so names, limits and the
  admin log stay in one place; only one can be made (`first_admin`). Nothing is written while a value is
  refused, and an invitation that could not be used is withdrawn.

  With mail configured "Me" needs the code sent to its e-mail (`send_code/3`, ON37).

  `name_first_admin/3` is what `/admin/networks` offers for any network without one (AUTH22).
  """
  use Gettext, backend: TejenteWeb.Gettext

  require Logger

  alias Tejente.Accounts.Users.Application.{
    CheckPlatformAccount,
    FindUserIdByEmail,
    RegisterUser,
    RequestEmailCode,
    VerifyEmailCode
  }

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    CreateInvitation,
    UpdateMember,
    WithdrawFirstInvitation
  }

  alias Tejente.Shared.Actor
  alias TejenteWeb.{InvitationLink, Mail, Setup, Uuid}
  alias TejenteWeb.Mail.EmailCodeMail

  @role "role:admin"
  # when nothing of the name can be part of an id
  @fallback_id "admin"

  @type errors :: %{optional(:name | :email | :password | :terms | :code) => String.t()}
  @type network :: %{id: String.t(), name: String.t()}

  @doc """
  ON37: sends a code to the e-mail of "Me", judged first as when the account is created. `sent` is false when
  the mail could not be sent; the code is nowhere else. The mail goes out after the use case, in the
  language of the process.
  """
  @spec send_code(Actor.t(), String.t() | term(), String.t()) ::
          {:ok, %{email: String.t(), request_id: String.t(), sent: boolean()}}
          | {:error, errors() | :too_many_requests}
  def send_code(actor, email, ip) do
    email = text(email)

    with nil <- email_error(actor, email, :own),
         {:ok, %{request_id: id, delivery: delivery}} <-
           RequestEmailCode.run(%{email: email, ip: ip}) do
      {:ok, %{email: delivery.to, request_id: id, sent: mailed?(delivery)}}
    else
      message when is_binary(message) -> {:error, %{email: message}}
      {:error, :too_many_requests} = error -> error
      # taken meanwhile
      {:error, :email_taken} -> {:error, %{email: taken_message(email)}}
      {:error, :invalid_email} -> {:error, %{email: gettext("Write a valid e-mail.")}}
    end
  end

  # what an adapter says when it breaks may carry the message, and with it the code: only its kind is logged
  defp mailed?(delivery) do
    Mail.deliver(EmailCodeMail.build(delivery)) == :ok
  rescue
    exception ->
      Logger.warning("the code of the e-mail was not sent: #{inspect(exception.__struct__)}")
      false
  end

  @doc """
  "Me, with another account": creates the account and makes it the administrator. `params`: `name`, `email`,
  `password`, `terms` and, with mail
  configured, `request_id` and `code` (ON37), which is spent only once the rest is right. `:not_needed` when the network already has one or an open invitation;
  `:account_left` when the account was created and could not join.
  """
  @spec create_own(Actor.t(), network(), map()) ::
          {:ok, %{email: String.t(), password: String.t()}}
          | {:error, errors() | :not_needed | {:account_left, String.t()}}
  def create_own(actor, network, params) do
    name = text(params["name"])
    email = text(params["email"])
    password = params["password"]

    errors =
      %{}
      |> put(:name, name_error(name))
      |> put(:email, email_error(actor, email, :own))
      |> put(:password, password_error(password))
      |> put(:terms, terms_error(params["terms"]))

    with true <- errors == %{} || {:error, errors},
         :ok <- confirmed(email, params),
         {:ok, invitation, token} <- invitation(actor, network, name, email, true) do
      withdrawing(actor, invitation, fn ->
        register_and_join(network, name, email, password, token)
      end)
    end
  end

  @doc "\"Someone else\": invites them as administrator and sends the invitation. `params`: `name`, `email`."
  @spec invite(Actor.t(), network(), map()) ::
          {:ok, TejenteWeb.InvitationLink.sent()} | {:error, errors() | :not_needed}
  def invite(actor, network, params), do: someone_else(actor, network, params, true)

  @doc """
  AUTH22: invites the first administrator of any network without one, as `invite/3` does but whatever the
  stage of the onboarding. `:not_needed` when the network has one or an open invitation.
  """
  @spec name_first_admin(Actor.t(), network(), map()) ::
          {:ok, TejenteWeb.InvitationLink.sent()} | {:error, errors() | :not_needed}
  def name_first_admin(actor, network, params), do: someone_else(actor, network, params, false)

  # the configuration decides, never what the form says
  defp confirmed(email, params) do
    input = %{email: email, request_id: params["request_id"], code: params["code"]}

    with true <- Mail.enabled?(),
         {:error, :invalid_code} <- VerifyEmailCode.run(input) do
      {:error,
       %{
         code:
           gettext("The code is not valid. It may have expired or been used: send another one.")
       }}
    else
      _ -> :ok
    end
  end

  defp someone_else(actor, network, params, onboarding?) do
    name = text(params["name"])
    email = text(params["email"])

    errors =
      %{}
      |> put(:name, name_error(name))
      |> put(:email, email_error(actor, email, :other))

    with true <- errors == %{} || {:error, errors},
         {:ok, invitation, token} <- invitation(actor, network, name, email, onboarding?) do
      {:ok, InvitationLink.deliver_as_instance(invitation, token, network.name)}
    end
  end

  defp invitation(actor, network, name, email, onboarding?) do
    actor_id = actor_id(name)

    input = %{
      actor: actor,
      network: network.id,
      email: email,
      actor_id: actor_id,
      kind: :person,
      roles: [@role],
      admin: true,
      first_admin: onboarding?
    }

    case CreateInvitation.run(input) do
      {:ok, %{invitation: invitation, token: token}} -> {:ok, invitation, token}
      {:error, :first_admin_not_needed} -> {:error, :not_needed}
      {:error, taken} when taken in [:actor_taken, :actor_reserved] -> {:error, name_taken()}
      {:error, _} -> {:error, %{email: gettext("The invitation could not be created.")}}
    end
  end

  # AUTH22: never a name the log keeps for who is not a member
  defp actor_id(name) do
    slug = Setup.slug(name)

    cond do
      slug == "" -> @fallback_id
      Setup.reserved_id?(slug) -> slug <> "-2"
      true -> slug
    end
  end

  # an open invitation left behind would end the onboarding with no administrator
  defp withdrawing(actor, invitation, fun) do
    case fun.() do
      {:ok, _} = done ->
        done

      error ->
        withdraw(actor, invitation)
        error
    end
  catch
    kind, reason ->
      withdraw(actor, invitation)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp withdraw(actor, invitation) do
    input = %{actor: actor, network: invitation.network_id, id: invitation.id}

    with {:error, reason} <- WithdrawFirstInvitation.run(input) do
      Logger.warning("the first invitation was not withdrawn: #{inspect(reason)}")
    end
  end

  defp register_and_join(network, name, email, password, token) do
    id = Uuid.generate()

    case RegisterUser.run(%{id: id, email: email, password: password}) do
      :ok -> join(network, id, name, email, password, token)
      # taken meanwhile
      {:error, {:email_taken, _}} -> {:error, %{email: taken_message(email)}}
    end
  end

  defp join(network, id, name, email, password, token) do
    case AcceptInvitation.run(%{user_id: id, token: token}) do
      {:ok, %{actor_id: actor_id}} ->
        rename(network, id, actor_id, name)
        {:ok, %{email: email, password: password}}

      {:error, reason} ->
        Logger.warning("the first administrator could not join: #{inspect(reason)}")
        {:error, {:account_left, email}}
    end
  end

  # the invitation carries no name: the new administrator sets their own, as on the members screen
  defp rename(network, user_id, actor_id, name) do
    input = %{actor: Actor.user(user_id, []), network: network.id, actor_id: actor_id, name: name}

    with {:error, reason} <- UpdateMember.run(input) do
      Logger.warning("the name of the first administrator was not saved: #{inspect(reason)}")
    end
  end

  defp name_taken,
    do: %{name: gettext("That name is already used in this network. Write another one.")}

  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(_value), do: ""

  defp put(errors, _field, nil), do: errors
  defp put(errors, field, message), do: Map.put(errors, field, message)

  defp name_error(name) do
    case UpdateMember.check_name(name) do
      :ok -> nil
      {:error, _} -> gettext("Write a name of up to 60 characters, without “@”.")
    end
  end

  defp email_error(actor, email, who) do
    case RegisterUser.check(%{email: email}) do
      :ok -> account_error(actor, email, who)
      {:error, _} -> gettext("Write a valid e-mail.")
    end
  end

  # ON17: whoever reads this is the instance account, so the reason may be told
  defp account_error(actor, email, who) do
    case FindUserIdByEmail.run(%{actor: actor, email: email}) do
      {:ok, user_id} ->
        {:ok, platform?} = CheckPlatformAccount.run(%{actor: Actor.system(), user_id: user_id})

        cond do
          platform? ->
            gettext(
              "%{email} is an account with permissions on the whole instance: it cannot be a member of a network. Use another e-mail.",
              email: email
            )

          who == :own ->
            taken_message(email)

          true ->
            nil
        end

      {:error, {:not_found, _, _}} ->
        nil
    end
  end

  defp taken_message(email),
    do:
      gettext(
        "%{email} already has an account. Use another e-mail, or choose “Someone else” to invite it.",
        email: email
      )

  # the e-mail is judged apart: a valid one here keeps the answer about the password alone
  defp password_error(password) do
    case RegisterUser.check(%{email: "any@example.com", password: password}) do
      :ok ->
        nil

      {:error, _} ->
        gettext(
          "The password needs between 12 and 72 characters; accented letters and emoji count as more than one."
        )
    end
  end

  defp terms_error("true"), do: nil

  defp terms_error(_),
    do: gettext("Accept the terms of use and the privacy policy to create the account.")
end
