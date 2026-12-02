defmodule KoraWeb.Router do
  use KoraWeb, :router

  import KoraWeb.UserAuth,
    only: [fetch_account: 2, fetch_current_user: 2, require_user: 2, redirect_if_signed_in: 2]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {KoraWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, %{"referrer-policy" => "same-origin"}
    plug KoraWeb.Plugs.Framing
    plug KoraWeb.Plugs.TenantResolver
  end

  # The entry from the host application: posted from its page, so without
  # the CSRF token of ours — the signed pass is the proof (D010).
  pipeline :application_entry do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :put_root_layout, html: {KoraWeb.Layouts, :root}
    plug :put_secure_browser_headers, %{"referrer-policy" => "same-origin"}
    plug KoraWeb.Plugs.Framing
    plug KoraWeb.Plugs.TenantResolver
  end

  # A community (tenant): its account, and the member if signed in.
  pipeline :tenant do
    plug :fetch_account
    plug :fetch_current_user
    plug KoraWeb.Locale
  end

  # A community entered only through its host application (D015): no
  # sign-in form, no invitation link — they lead back to the host.
  pipeline :entry_from_host_only do
    plug :send_to_host
  end

  defp send_to_host(conn, _opts) do
    case Application.get_env(:kora, :club_url) do
      url when is_binary(url) and url != "" ->
        if Application.get_env(:kora, :entry_from_host_only, false),
          do: conn |> Phoenix.Controller.redirect(external: url) |> halt(),
          else: conn

      _ ->
        conn
    end
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # "/" is the marketing home on the platform, the rooms in a community.
  scope "/", KoraWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/pricing", PageController, :pricing
    get "/about", PageController, :about
  end

  scope "/", KoraWeb do
    pipe_through [:application_entry, :tenant]

    post "/sso", SsoController, :create
  end

  # The host asks whether a member has unread messages, with a signed request
  # of its own (D017): no session, no cookie.
  pipeline :host_api do
    plug :accepts, ["json"]
    plug KoraWeb.Plugs.TenantResolver
  end

  scope "/api", KoraWeb do
    pipe_through :host_api

    post "/non-lus", HostApiController, :unread
    post "/depart", HostApiController, :leave
    post "/synchro", HostApiController, :sync
  end

  scope "/", KoraWeb do
    pipe_through [:browser, :tenant, :redirect_if_signed_in, :entry_from_host_only]

    get "/entrer", SessionController, :new
    post "/entrer", SessionController, :create
    get "/entrer/code", SessionController, :code
    post "/entrer/code", SessionController, :verify_code
    get "/entrer/lien/:token", SessionController, :magic_link
    post "/entrer/lien/:token", SessionController, :redeem
    get "/rejoindre/:code", JoinController, :new
    post "/rejoindre/:code", JoinController, :create
  end

  scope "/", KoraWeb do
    pipe_through [:browser, :tenant, :require_user]

    delete "/sortir", SessionController, :delete
    get "/pieces/:id", AttachmentController, :show
    get "/avatars/:id", AvatarController, :show

    live_session :community,
      on_mount: [{KoraWeb.UserAuth, :require_user}, KoraWeb.Locale, KoraWeb.NouvelleVersion],
      session: {KoraWeb.UserAuth, :live_session, []},
      layout: {KoraWeb.Layouts, :community} do
      live "/salons", RoomLive.Show, :index
      live "/salons/:id", RoomLive.Show, :show
      live "/reglages", RoomLive.Show, :settings
      live "/statistiques", RoomLive.Show, :stats
      live "/membres", RoomLive.Show, :members
      live "/salons-en-veille", RoomLive.Show, :idle
    end
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:kora, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: KoraWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
