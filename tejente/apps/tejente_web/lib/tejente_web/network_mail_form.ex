defmodule TejenteWeb.NetworkMailForm do
  @moduledoc """
  The mail of a network as a form (ML6): its fields, the test that goes before saving and why it was not saved. Two
  pages use it: the settings of a network (`NetworkMailLive`) and the last step of open registration (OR9).
  """
  use TejenteWeb, :html

  alias Tejente.Networks.Settings.Application.SaveNetworkMail
  alias TejenteWeb.Cajetin
  alias TejenteWeb.Mail.{NetworkMail, Smtp, TestLimit, TestMail}

  @tests_per_hour 10
  @fields ~w(provider from host port encryption username)

  @spec blank(String.t()) :: map()
  def blank(provider \\ "smtp"),
    do: %{
      "provider" => provider,
      "from" => "",
      "host" => "",
      "port" => "587",
      "encryption" => "starttls",
      "username" => ""
    }

  @doc "The form of the mail a network has, or a blank one."
  @spec of(map() | nil) :: map()
  def of(nil), do: blank()

  def of(mail) do
    blank = blank()

    Map.new(@fields, fn field ->
      value = Map.get(mail, String.to_existing_atom(field))
      {field, if(value, do: to_string(value), else: blank[field])}
    end)
  end

  @spec written(map(), map()) :: map()
  def written(form, params), do: Map.merge(form, Map.take(params, @fields))

  @doc """
  The function that sends the test and saves, to run off the page, or what is wrong before trying. `to`: `actor`,
  `network`, `network_name` and `recipient`. The message is written here, in the language of the page.
  """
  @spec saving(map(), map(), String.t()) ::
          {:ok, (-> :ok | {:error, term()})} | {:error, String.t()}
  def saving(%{network: network} = to, form, secret) do
    case Smtp.Message.sender(String.trim(form["from"])) do
      {:ok, _} ->
        message = TestMail.build(to.recipient, {:network, to.network_name})

        input =
          form
          |> Map.new(fn {key, value} -> {String.to_existing_atom(key), value} end)
          |> Map.merge(%{
            actor: to.actor,
            network: network,
            test: fn delivery -> test(network, delivery, message) end
          })

        hidden = fn -> secret end
        {:ok, fn -> save(input, hidden) end}

      :error ->
        {:error, describe({:invalid, nil, :from}, form)}
    end
  end

  # nothing of what fails here may reach a crash report, which would carry the secret
  defp save(input, secret) do
    SaveNetworkMail.run(Map.put(input, :secret, secret.()))
  rescue
    _ -> {:error, :failed}
  end

  defp test(network, delivery, message) do
    now = System.monotonic_time(:second)

    case TestLimit.take({:network_mail, network}, now, @tests_per_hour) do
      :ok -> NetworkMail.check_delivery(delivery, message)
      {:error, seconds} -> {:error, {:limited, div(seconds + 59, 60)}}
    end
  end

  @doc "Why it was not saved."
  @spec describe(term(), map()) :: String.t()
  def describe({:invalid, _, :from}, _),
    do: gettext("The sender is not valid: address@domain or Name <address@domain>.")

  def describe({:invalid, _, :host}, _),
    do: gettext("The server is not valid: only its name, with no scheme or port.")

  def describe({:invalid, _, :port}, _), do: gettext("The port is not valid.")

  def describe({:invalid, _, :username}, _),
    do: gettext("The user and the password go together: write both or neither.")

  def describe({:invalid, _, :secret_required}, %{"provider" => "resend"}),
    do: gettext("Write the API key.")

  def describe({:invalid, _, :secret_required}, _),
    do:
      gettext(
        "Write the password: it is asked again when the server, the port or the user changes."
      )

  def describe({:invalid, _, _field}, _),
    do: gettext("That value is not among the ones that can be chosen.")

  def describe({:test_failed, {:limited, minutes}}, _),
    do:
      ngettext(
        "Too many tests: at most 10 an hour in a network. Wait %{count} minute.",
        "Too many tests: at most 10 an hour in a network. Wait %{count} minutes.",
        minutes
      )

  def describe({:test_failed, reason}, form),
    do:
      gettext("Nothing has been saved. %{reason}",
        reason: reason(reason, form["provider"])
      )

  def describe({:forbidden, _}, _),
    do: gettext("You are not allowed to administer this network.")

  def describe({:network_suspended, _}, _), do: gettext("The network is suspended: read only.")
  def describe({:network_deleted, _}, _), do: gettext("The network no longer exists.")
  def describe(_other, _), do: gettext("It could not be saved.")

  @doc "Why a mail failed: the reasons of ML3 and ML6, with no text of the server."
  @spec reason(atom(), String.t()) :: String.t()
  def reason(:refused_port, _),
    do: gettext("Only the ports 465, 587 and 2525 can be used.")

  def reason(:refused_address, _),
    do: gettext("That server is not on the public internet, so it cannot be used.")

  def reason(:cannot_connect, _),
    do: gettext("Cannot connect. Check the server and the port.")

  def reason(:encryption, _),
    do:
      gettext(
        "The connection could not be encrypted. Check the encryption, the port and that the certificate is valid for the name of the server."
      )

  def reason(:credentials_refused, "resend"),
    do:
      gettext("The key was refused. Check it and that the sender's domain is verified in Resend.")

  def reason(:credentials_refused, _), do: gettext("The user or the password was refused.")

  def reason(:sender_or_recipient_refused, _),
    do: gettext("The sender or your address was refused.")

  def reason(:timeout, _), do: gettext("The server did not answer in time.")

  def reason(:unreadable, _),
    do: gettext("The stored password or key cannot be read any more: write it again.")

  def reason(_other, _), do: gettext("It failed for another reason.")

  @doc "The fields. `version` changes to empty the secret; `stored` is the mail the network has."
  attr :form, :map, required: true
  attr :version, :integer, default: 0
  attr :stored, :map, default: nil

  def fields(assigns) do
    ~H"""
    <div class="cj-field">
      <label for="mail_provider">{gettext("Provider")}</label>
      <select id="mail_provider" name="mail[provider]">
        <option value="smtp" selected={@form["provider"] == "smtp"}>SMTP</option>
        <option value="resend" selected={@form["provider"] == "resend"}>Resend</option>
      </select>
    </div>
    <Cajetin.field
      id="mail_from"
      name="mail[from]"
      label={gettext("Sender")}
      value={@form["from"]}
      placeholder="Estudio <red@example.com>"
      maxlength="320"
    />
    <%= if @form["provider"] == "smtp" do %>
      <Cajetin.field
        id="mail_host"
        name="mail[host]"
        label={gettext("Server")}
        value={@form["host"]}
        placeholder="smtp.example.com"
        maxlength="253"
      />
      <div class="cj-field">
        <label for="mail_port">{gettext("Port")}</label>
        <input
          type="text"
          inputmode="numeric"
          id="mail_port"
          name="mail[port]"
          value={@form["port"]}
          maxlength="5"
        />
        <span class="cj-label">{gettext("465, 587 or 2525.")}</span>
      </div>
      <div class="cj-field">
        <label for="mail_encryption">{gettext("Encryption")}</label>
        <select id="mail_encryption" name="mail[encryption]">
          <option value="starttls" selected={@form["encryption"] == "starttls"}>
            STARTTLS
          </option>
          <option value="tls" selected={@form["encryption"] == "tls"}>
            {gettext("TLS from the start")}
          </option>
        </select>
      </div>
      <Cajetin.field
        id="mail_username"
        name="mail[username]"
        label={gettext("User")}
        value={@form["username"]}
        maxlength="255"
        autocomplete="off"
      />
    <% end %>
    <div class="cj-field">
      <label for={"mail_secret_#{@version}"}>
        {if @form["provider"] == "resend", do: gettext("API key"), else: gettext("Password")}
      </label>
      <input
        type="password"
        id={"mail_secret_#{@version}"}
        name="mail[secret_value]"
        autocomplete="new-password"
        maxlength="1024"
        phx-update="ignore"
      />
      <span :if={@stored && @stored.secret? && !@stored.unreadable?} class="cj-label">
        {gettext("Stored. Leave it empty to keep it.")}
      </span>
    </div>
    """
  end
end
