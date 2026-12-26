defmodule TejenteWeb.Locale do
  @moduledoc """
  I18N2, I18N3: the language of a request, in the browser (plug) and in LiveView (`on_mount`).

  Order of resolution: the language the signed-in user chose, the one kept in the session, the
  `Accept-Language` header, the default. A value that is not supported never fails: it falls to the next.
  The result is put in Gettext for the process, kept in the session and assigned as `:locale`.

  A language a visitor **chooses** (ON1, `choose/2`) is also kept apart from the one merely resolved from the
  browser, so that only a choice is saved in the account at sign-in (ON2).

  Supported languages are configuration: `config :tejente_web, locales: ["en", "es"],
  default_locale: "en"`. Adding one is adding `priv/gettext/<locale>/` and its code to the list.
  """
  @behaviour Plug

  import Plug.Conn

  alias Tejente.Accounts.Users.Application.{ChangeLocale, FindLocale}
  alias Tejente.Shared.Actor

  @session_key "locale"
  @choice_key "locale_choice"
  @backend TejenteWeb.Gettext

  # The name of a language in itself, for the selector; a code that is not here is shown as it is,
  # or named in `config :tejente_web, locale_names: %{"xx" => "Xxxx"}`.
  @names %{
    "en" => "English",
    "es" => "Español",
    "fr" => "Français",
    "it" => "Italiano",
    "de" => "Deutsch",
    "pt" => "Português",
    "ca" => "Català",
    "eu" => "Euskara",
    "gl" => "Galego"
  }

  # ------------------------------------------------------------------ configuration

  @doc "The supported language codes, in the order of the configuration."
  @spec supported() :: [String.t()]
  def supported, do: Application.get_env(:tejente_web, :locales, ["en", "es"])

  @doc "The language used when nothing else applies."
  @spec default() :: String.t()
  def default do
    configured = Application.get_env(:tejente_web, :default_locale, "en")
    if configured in supported(), do: configured, else: hd(supported())
  end

  @doc "`[{code, name in itself}]` of the supported languages, for the selector."
  @spec options() :: [{String.t(), String.t()}]
  def options do
    names = Map.merge(@names, Application.get_env(:tejente_web, :locale_names, %{}))
    for code <- supported(), do: {code, Map.get(names, code, code)}
  end

  @doc "The supported code that `value` names (`es-ES` is `es`), or `nil`."
  @spec supported_code(term()) :: String.t() | nil
  def supported_code(value) when is_binary(value) do
    value = value |> String.trim() |> String.downcase()
    primary = value |> String.split("-", parts: 2) |> hd()
    Enum.find(supported(), &(String.downcase(&1) == value)) || primary_match(primary)
  end

  def supported_code(_), do: nil

  defp primary_match(primary), do: Enum.find(supported(), &(String.downcase(&1) == primary))

  # ------------------------------------------------------------------ resolution

  @doc """
  The first supported language of the chain: `user` (the choice of the account), `session`, then the
  `accept_language` header; the default when none is.
  """
  @spec resolve(String.t() | nil, String.t() | nil, String.t() | nil) :: String.t()
  def resolve(user, session, accept_language) do
    supported_code(user) || supported_code(session) || from_header(accept_language) || default()
  end

  @doc "The supported language a header asks for first (by quality), or `nil`."
  @spec from_header(String.t() | nil) :: String.t() | nil
  def from_header(header) when is_binary(header) do
    header
    |> String.split(",", trim: true)
    |> Enum.with_index()
    |> Enum.map(fn {part, index} -> {tag_and_quality(part), index} end)
    |> Enum.filter(fn {{tag, quality}, _} -> tag not in ["", "*"] and quality > 0 end)
    |> Enum.sort_by(fn {{_tag, quality}, index} -> {-quality, index} end)
    |> Enum.find_value(fn {{tag, _quality}, _} -> supported_code(tag) end)
  end

  def from_header(_), do: nil

  defp tag_and_quality(part) do
    [tag | params] = part |> String.split(";") |> Enum.map(&String.trim/1)

    quality =
      Enum.find_value(params, 1.0, fn
        "q=" <> q ->
          case Float.parse(q) do
            {value, _} -> value
            :error -> 0.0
          end

        _ ->
          nil
      end)

    {tag, quality}
  end

  @doc "Puts `locale` in Gettext for this process."
  @spec put(String.t()) :: String.t()
  def put(locale) do
    Gettext.put_locale(@backend, locale)
    locale
  end

  # ------------------------------------------------------------------ choice

  @doc """
  The person chose `value` in the selector (ON1): saved in the account when signed in, else kept in the
  session until they sign in. A language that is not supported changes nothing.
  """
  @spec choose(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def choose(conn, value) do
    case supported_code(value) do
      nil ->
        conn

      code ->
        conn = put_session(conn, @session_key, code)

        case conn.assigns.current_actor do
          %Actor{kind: :user} = actor ->
            :ok = ChangeLocale.run(%{actor: actor, locale: code})
            delete_session(conn, @choice_key)

          _visitor ->
            put_session(conn, @choice_key, code)
        end
    end
  end

  @doc """
  ON15: the language of this page is chosen for whoever signs in next in this browser, as `save_choice/2`
  does: the account just created takes it.
  """
  @spec carry(Plug.Conn.t()) :: Plug.Conn.t()
  def carry(conn), do: put_session(conn, @choice_key, conn.assigns.locale)

  @doc "At sign-in (ON2): what the visitor chose becomes the language of the account."
  @spec save_choice(Plug.Conn.t(), Actor.t()) :: Plug.Conn.t()
  def save_choice(conn, %Actor{kind: :user} = actor) do
    case supported_code(get_session(conn, @choice_key)) do
      nil ->
        conn

      code ->
        :ok = ChangeLocale.run(%{actor: actor, locale: code})
        conn |> put_session(@session_key, code) |> delete_session(@choice_key)
    end
  end

  def save_choice(conn, _actor), do: conn

  @doc """
  A new, empty session (against fixation) that keeps what was chosen or resolved as language: signing in must
  not lose it.
  """
  @spec renew_session(Plug.Conn.t()) :: Plug.Conn.t()
  def renew_session(conn) do
    kept =
      for key <- [@session_key, @choice_key], value = get_session(conn, key), do: {key, value}

    conn = conn |> configure_session(renew: true) |> clear_session()
    Enum.reduce(kept, conn, fn {key, value}, conn -> put_session(conn, key, value) end)
  end

  # ------------------------------------------------------------------ plug

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    actor = conn.assigns[:current_actor]
    header = conn |> get_req_header("accept-language") |> List.first()
    locale = resolve(user_locale(actor), get_session(conn, @session_key), header)
    put(locale)

    conn
    |> then(fn conn ->
      if get_session(conn, @session_key) == locale,
        do: conn,
        else: put_session(conn, @session_key, locale)
    end)
    |> assign(:locale, locale)
  end

  # ------------------------------------------------------------------ LiveView

  @doc """
  `on_mount {TejenteWeb.Locale, :default}`: the language of the LiveView process, from the user
  (when the hook of authentication already assigned one) and the session the plug filled.
  """
  def on_mount(:default, _params, session, socket) do
    actor = socket.assigns[:current_actor]
    locale = resolve(user_locale(actor), session[@session_key], nil)
    put(locale)
    {:cont, Phoenix.Component.assign(socket, :locale, locale)}
  end

  defp user_locale(%Actor{kind: :user} = actor) do
    {:ok, locale} = FindLocale.run(%{actor: actor})
    locale
  end

  defp user_locale(_), do: nil
end
