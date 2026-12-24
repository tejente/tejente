defmodule Tejente.Networks.Settings.Domain.MailSettings do
  @moduledoc """
  The mail a network sends with instead of the one of the instance (ML5, ADR-118): Resend or an SMTP server,
  always encrypted. Pure: the secret (SMTP password or API key) is only ever held here already encrypted, and
  `change/4` says whether the stored one is kept or a new one is to be encrypted.

  A stored secret is kept only while it goes to the same place: a change of provider, server, port or user
  without writing it again is refused, so it is never sent to another server.
  """

  @providers ~w(smtp resend)
  @encryptions ~w(starttls tls)
  @host ~r/\A[A-Za-z0-9._-]+\z/
  @control ~r/[\x00-\x1f\x7f]/

  @type t :: %__MODULE__{
          network_id: String.t(),
          provider: String.t(),
          from: String.t(),
          host: String.t() | nil,
          port: pos_integer() | nil,
          encryption: String.t() | nil,
          username: String.t() | nil,
          secret: binary() | nil,
          failed_at: DateTime.t() | nil,
          failure: String.t() | nil,
          updated_at: DateTime.t() | nil
        }

  defstruct [
    :network_id,
    :provider,
    :from,
    :host,
    :port,
    :encryption,
    :username,
    :secret,
    :failed_at,
    :failure,
    :updated_at
  ]

  @typedoc "What becomes of the secret: none, the stored one, or `plain` to be encrypted."
  @type secret_change :: :none | :keep | {:replace, String.t()}

  @type field :: :provider | :from | :host | :port | :encryption | :username | :secret_required

  @doc "The providers a network may choose."
  def providers, do: @providers

  @doc """
  The settings `attrs` ask for (`provider`, `from`, `host`, `port`, `encryption`, `username`, `secret`),
  over the `current` ones (or `nil`). `readable?` says whether the stored secret can still be read.
  """
  @spec change(t() | nil, String.t(), map(), boolean()) ::
          {:ok, t(), secret_change()} | {:error, field()}
  def change(current, network_id, attrs, readable?) do
    with {:ok, provider} <- one_of(attrs[:provider], @providers, :provider),
         {:ok, from} <- line(attrs[:from], 320, :from),
         {:ok, server} <- server(provider, attrs),
         settings =
           struct!(
             __MODULE__,
             Map.merge(server, %{network_id: network_id, provider: provider, from: from})
           ),
         {:ok, secret} <- secret(current, settings, attrs[:secret], readable?) do
      {:ok, settings, secret}
    end
  end

  defp server("resend", _attrs), do: {:ok, %{}}

  defp server("smtp", attrs) do
    with {:ok, host} <- host(attrs[:host]),
         {:ok, port} <- port(attrs[:port]),
         {:ok, encryption} <- one_of(attrs[:encryption], @encryptions, :encryption),
         {:ok, username} <- optional_line(attrs[:username], 255, :username) do
      {:ok, %{host: host, port: port, encryption: encryption, username: username}}
    end
  end

  defp secret(_current, %{provider: "smtp", username: nil}, plain, _readable?) do
    # user and password together or neither
    if blank?(plain), do: {:ok, :none}, else: {:error, :username}
  end

  defp secret(current, settings, plain, readable?) do
    cond do
      not blank?(plain) ->
        if valid_secret?(plain), do: {:ok, {:replace, plain}}, else: {:error, :secret_required}

      readable? and same_place?(current, settings) ->
        {:ok, :keep}

      true ->
        {:error, :secret_required}
    end
  end

  defp same_place?(%__MODULE__{secret: secret} = current, settings) when is_binary(secret) do
    Enum.all?(
      [:provider, :host, :port, :username],
      &(Map.fetch!(current, &1) == Map.fetch!(settings, &1))
    )
  end

  defp same_place?(_current, _settings), do: false

  defp valid_secret?(plain),
    do: is_binary(plain) and byte_size(plain) <= 1024 and not Regex.match?(@control, plain)

  defp blank?(value), do: value in [nil, ""]

  defp one_of(value, allowed, field),
    do: if(value in allowed, do: {:ok, value}, else: {:error, field})

  defp host(value) do
    with {:ok, host} <- line(value, 253, :host),
         true <- Regex.match?(@host, host) || {:error, :host},
         do: {:ok, String.downcase(host)}
  end

  defp port(port) when is_integer(port) and port in 1..65_535, do: {:ok, port}

  defp port(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {port, ""} -> port(port)
      _ -> {:error, :port}
    end
  end

  defp port(_), do: {:error, :port}

  defp line(value, max, field) when is_binary(value) do
    value = String.trim(value)

    if value != "" and String.length(value) <= max and not Regex.match?(@control, value),
      do: {:ok, value},
      else: {:error, field}
  end

  defp line(_value, _max, field), do: {:error, field}

  defp optional_line(value, max, field) do
    if is_nil(value) or (is_binary(value) and String.trim(value) == ""),
      do: {:ok, nil},
      else: line(value, max, field)
  end
end
