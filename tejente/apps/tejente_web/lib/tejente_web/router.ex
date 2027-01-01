defmodule TejenteWeb.Router do
  use TejenteWeb, :router
  # hex:router_imports
  import TejenteWeb.Auth, only: [fetch_current_actor: 2, keep_return: 2]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {TejenteWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    # hex:browser_plugs
    plug :fetch_current_actor
    # FM31: who opens a form signed out comes back to it after signing in
    plug :keep_return
    # I18N2: after the actor (the user's own language comes first) and the session
    plug TejenteWeb.Locale
  end

  pipeline :api do
    plug :accepts, ["json"]
    # hex:api_plugs
    # API key → agent actor; an MCP (HTTP) endpoint mounted here is identified too
    plug TejenteWeb.ApiAuth
  end

  # NI16: the doors that the script of a page calls with `accept: application/json`, as a signed in person
  pipeline :browser_json do
    plug :accepts, ["json"]
    plug :fetch_session
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_actor
    plug TejenteWeb.Locale
  end

  # PWR1, CL1: without mail configured the doors by e-mail (recovery link, sign-in code) do not exist
  pipeline :recovery do
    plug TejenteWeb.RequireMail
  end

  # NX21: a form with a password sent with no script. No session is touched and nothing is logged: the names of
  # its fields are not all among the filtered parameters.
  scope "/", TejenteWeb do
    post "/settings", PasswordFormController, :back, log: false
    post "/n/:network/settings/export", PasswordFormController, :back, log: false
  end

  scope "/password", TejenteWeb do
    pipe_through [:browser, :recovery]

    get "/recover", PasswordRecoveryController, :new
    post "/recover", PasswordRecoveryController, :create
    get "/reset", PasswordRecoveryController, :edit
    post "/reset", PasswordRecoveryController, :update
  end

  scope "/log-in/code", TejenteWeb do
    pipe_through [:browser, :recovery]

    get "/", LoginCodeController, :new
    post "/", LoginCodeController, :create
    post "/verify", LoginCodeController, :verify
  end

  scope "/", TejenteWeb do
    pipe_through :browser

    get "/", HomeController, :index
    get "/register", UserRegistrationController, :new
    post "/register", UserRegistrationController, :create
    get "/log-in", UserSessionController, :new
    post "/log-in", UserSessionController, :create
    delete "/log-out", UserSessionController, :delete
    # OR7: the first two steps of open registration, while the instance has it open
    get "/sign-up", SignUpController, :new
    post "/sign-up", SignUpController, :create
    get "/sign-up/code", SignUpController, :resume
    post "/sign-up/code", SignUpController, :code
    # ON1: the language selector of the sign-in and the onboarding
    post "/language", LanguageController, :update
    # ON15, ON18: the first administrator; a plain request, since it may sign another account in
    post "/setup/administrator", SetupController, :create
    get "/setup/administrator/code", SetupController, :resume
    post "/setup/administrator/code", SetupController, :code
    get "/legal/terms", LegalController, :terms
    get "/legal/privacy", LegalController, :privacy
    # LT16: the button of the notice
    post "/legal/accept", LegalController, :accept
    # NX10: the whole export of a network, for its administrator
    get "/n/:network/exports/:id/download", NetworkArchiveController, :show
    get "/change-password", PasswordChangeController, :new
    post "/change-password", PasswordChangeController, :create

    # Old addresses of screens that moved (UX1).
    get "/n/:network/inbox", LegacyRedirectController, :decide
    get "/n/:network/settings/api-keys", LegacyRedirectController, :connect
    get "/settings/api-keys", LegacyRedirectController, :connect_global

    # The Mapa was retired (F8a): its addresses lead to Explorar.
    get "/n/:network/map", LegacyRedirectController, :explore
    get "/n/:network/map/areas/:area", LegacyRedirectController, :explore
    get "/n/:network/map/claims/:id", LegacyRedirectController, :explore
    get "/n/:network/map/path", LegacyRedirectController, :explore

    # ON28: connecting the agent is step 1 of the welcome since the invitations come after it.
    get "/n/:network/welcome/agent", LegacyRedirectController, :welcome_agent

    # The administration moved into one hub with tabs (AH2).
    get "/n/:network/areas", LegacyRedirectController, :admin_areas
    get "/n/:network/members", LegacyRedirectController, :admin_members
    get "/n/:network/roles", LegacyRedirectController, :admin_roles
    get "/n/:network/costs", LegacyRedirectController, :admin_costs

    live_session :authenticated,
      on_mount: [
        {TejenteWeb.Auth, :require_authenticated},
        {TejenteWeb.Locale, :default}
      ] do
      live "/settings", SettingsLive
      live "/networks", NetworksLive
      # OR8, OR9: the rest of it, for the account just created
      live "/sign-up/network", SignUpLive
      live "/sign-up/mail/:network", SignUpMailLive
    end

    live_session :network,
      on_mount: [{TejenteWeb.NetScope, :network}, {TejenteWeb.Locale, :default}] do
      live "/n/:network", MenuLive
      live "/n/:network/decide", InboxLive
      # ON19: the onboarding of a network; who it is not for goes back to the network
      live "/n/:network/welcome", WelcomeAgentLive
      live "/n/:network/welcome/invite", WelcomeLive
      live "/n/:network/today", TodayLive
      live "/n/:network/explore", AskLive
      live "/n/:network/secrets", SecretsLive
      live "/n/:network/activity", ActivityLive
      live "/n/:network/connect", ConnectLive
      live "/n/:network/claims", ClaimsLive
      live "/n/:network/claims/:id", ClaimLive
      live "/n/:network/contribute", ContributeLive
      live "/n/:network/documents", DocumentsLive
      live "/n/:network/documents/:id", DocumentsLive
      live "/n/:network/work", WorkLive
      live "/n/:network/work/new", WorkFormLive
      live "/n/:network/work/:id/edit", WorkFormLive
      live "/n/:network/work/:id", WorkLive
      live "/n/:network/cases", CasesLive
      live "/n/:network/cases/:id", CasesLive
      live "/n/:network/skills", SkillsLive
      live "/n/:network/forms", FormsLive
      live "/n/:network/forms/:id", FormFillLive
      live "/n/:network/submissions/:id", SubmissionLive
      live "/n/:network/entities", EntitiesLive, :index
      live "/n/:network/entities/new", EntitiesLive, :new
      live "/n/:network/entities/:id", EntitiesLive, :show
      live "/n/:network/entities/:id/edit", EntitiesLive, :edit
      live "/n/:network/pointers", PointersLive, :index
      live "/n/:network/pointers/:id", PointersLive, :show
    end

    live_session :network_admin,
      on_mount: [
        {TejenteWeb.NetScope, :network},
        {TejenteWeb.NetScope, :admin},
        {TejenteWeb.Locale, :default}
      ] do
      live "/n/:network/admin", AdminHubLive
      live "/n/:network/admin/areas/new", AreaLive, :new
      live "/n/:network/admin/areas/:area", AreaLive, :edit
      live "/n/:network/admin/members/:actor", MemberLive
      live "/n/:network/roles/:slug", RoleLive
      live "/n/:network/settings", NetworkConfigLive
      live "/n/:network/settings/network", NetworkSettingsLive
      live "/n/:network/settings/email", NetworkMailLive
      live "/n/:network/settings/ai", NetworkAiKeyLive
      live "/n/:network/settings/export", NetworkExportLive
      live "/n/:network/settings/systems", ExternalSystemsLive, :index
      live "/n/:network/settings/systems/new", ExternalSystemsLive, :new
      live "/n/:network/settings/systems/:id", ExternalSystemsLive, :show
      live "/n/:network/members/new-account", AccountNewLive
      live "/n/:network/members/:actor/reset", PasswordResetLive
    end

    get "/invitations/:token", InvitationController, :show
    post "/invitations/:token/accept", InvitationController, :accept

    # ON3: the onboarding of the instance, only for who may create networks
    live_session :setup,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "networks.network.create"}},
        {TejenteWeb.Locale, :default}
      ] do
      live "/setup", SetupLive
    end

    # WB20: the grid menu of the platform accounts, for who may use any of its tiles
    live_session :instance_menu,
      on_mount: [
        {TejenteWeb.Auth, {:require_any_permission, TejenteWeb.InstanceScope.menu_permissions()}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin", InstanceMenuLive
    end

    # WB23: the system check after the onboarding, for who may run it there
    live_session :instance_system,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "networks.network.create"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/system", SystemCheckLive
    end

    # ML4: the settings of the instance; its mail is changed on the server
    live_session :instance_settings,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "ops.mail.read"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/settings", InstanceSettingsLive
      live "/admin/settings/email", InstanceMailLive
    end

    # OR1: whether strangers may register
    live_session :instance_registration,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "networks.registration.manage"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/settings/registration", RegistrationLive
    end

    # LT4: the terms and the privacy policy the instance publishes
    live_session :instance_legal,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "accounts.legal_texts.manage"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/settings/legal", LegalTextsLive
    end

    live_session :admin,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "networks.network.list"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/networks", AdminNetworksLive
    end

    # NI16: the import of a whole network
    live_session :instance_import,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "networks.network.import"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/networks/import", NetworkImportLive
    end

    live_session :instance_costs,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "knowledge.ai_cost.read"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/admin/ai-costs", AdminAiCostsLive
    end

    get "/admin/networks/:id/export", NetworkExportController, :show
    get "/admin/ai-costs.csv", AiCostsExportController, :show

    live_session :ops,
      on_mount: [
        {TejenteWeb.Auth, {:require_permission, "ops.outbox.manage"}},
        {TejenteWeb.Locale, :default},
        {TejenteWeb.InstanceScope, :header}
      ] do
      live "/outbox", OutboxLive
    end
  end

  # NI16: the package of a network to import, by parts
  scope "/admin/networks/imports", TejenteWeb do
    pipe_through :browser_json

    post "/", NetworkImportController, :create
    get "/:id", NetworkImportController, :show
    put "/:id/parts/:number", NetworkImportController, :part
    post "/:id/unlock", NetworkImportController, :unlock
    post "/:id/submit", NetworkImportController, :submit
  end

  scope "/api", TejenteWeb do
    pipe_through :api

    # hex:api
    get "/me", MeController, :show
  end

  scope "/", TejenteWeb do
    pipe_through :api

    get "/health-check", HealthCheckController, :show
  end

  # The OAuth door of the MCP (request 12): off unless a network is in the pilot (O10).
  pipeline :oauth_json do
    plug :accepts, ["json"]
    plug TejenteWeb.OAuth.RequirePilot
  end

  pipeline :oauth_page do
    plug :accepts, ["html"]
    plug TejenteWeb.OAuth.RequirePilot
    plug :fetch_session
    plug TejenteWeb.Locale
    plug :protect_from_forgery
  end

  scope "/", TejenteWeb.OAuth do
    pipe_through :oauth_json

    get "/.well-known/oauth-authorization-server", MetadataController, :authorization_server

    get "/.well-known/oauth-protected-resource/n/:network/mcp",
        MetadataController,
        :protected_resource

    post "/oauth/register", RegistrationController, :create
    post "/oauth/token", TokenController, :token
    post "/oauth/revoke", TokenController, :revoke
  end

  scope "/oauth", TejenteWeb.OAuth do
    pipe_through :oauth_page

    get "/authorize", AuthorizeController, :show
    post "/authorize/email", AuthorizeController, :email
    post "/authorize/pin", AuthorizeController, :pin
    post "/authorize/consent", AuthorizeController, :consent
  end

  # One-time secrets (ADR-103): the public pickup. No sign-in: the link is the way in.
  pipeline :secret_pickup do
    plug :accepts, ["html", "json"]
    plug :fetch_session
    plug TejenteWeb.Locale
    plug :protect_from_forgery
    plug TejenteWeb.SecretHeaders
  end

  scope "/s", TejenteWeb do
    pipe_through :secret_pickup

    get "/", SecretPickupController, :show
    post "/open", SecretPickupController, :open
    post "/pin", SecretPickupController, :pin
    post "/reveal", SecretPickupController, :reveal

    # Requested secrets (ADR-104): the public paste page. The link is the way in here too, and it reads nothing.
    get "/paste", SecretPasteController, :show
    post "/paste/open", SecretPasteController, :open
    post "/paste/pin", SecretPasteController, :pin
    post "/paste/submit", SecretPasteController, :submit
  end

  # Open links of forms (ADR-153): for who has no account. The link is the way in, and it reads nothing but
  # the form it sends.
  scope "/f", TejenteWeb do
    pipe_through :secret_pickup

    get "/", OpenFormController, :show
    post "/open", OpenFormController, :open
    post "/send", OpenFormController, :submit
  end

  # The link of a workflow mail (ADR-125): public, and protected as the pages above. The GET ends nothing.
  scope "/unsubscribe", TejenteWeb do
    pipe_through :secret_pickup

    get "/", UnsubscribeController, :show
    post "/open", UnsubscribeController, :open
    post "/confirm", UnsubscribeController, :confirm
  end

  # MCP (ADR-024, ADR-031): one endpoint per network, served by phantom_mcp.
  pipeline :mcp do
    plug :accepts, ["json", "sse"]
    plug TejenteWeb.ApiAuth
  end

  # Phoenix cannot `forward` to a dynamic path, so the route is a plug that hands over to Phantom.
  scope "/n/:network", TejenteWeb do
    pipe_through :mcp

    match :*, "/mcp", McpPlug, :mcp
  end
end
