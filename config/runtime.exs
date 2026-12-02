import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/kora start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :kora, KoraWeb.Endpoint, server: true
end

config :kora, KoraWeb.Endpoint, http: [port: String.to_integer(System.get_env("PORT", "4000"))]

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :kora, Kora.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  # Community (D009)
  config :kora,
    default_account_slug: System.get_env("KORA_ACCOUNT"),
    # Qui souhaite la bienvenue aux nouveaux membres (D030) : l'adresse d'un
    # administrateur du club — Aminata, puis le concierge (F23).
    bienvenue_de: System.get_env("KORA_WELCOME_FROM"),
    uploads_dir: System.get_env("KORA_UPLOADS_DIR", "/data/uploads"),
    mail_from: {System.get_env("MAIL_FROM_NAME", "Kora"), System.fetch_env!("MAIL_FROM_ADDRESS")},
    mail_reply_to: System.get_env("MAIL_REPLY_TO"),
    join_hint: System.get_env("KORA_JOIN_HINT"),
    sso_secret: System.get_env("KORA_SSO_SECRET"),
    frame_ancestors: String.split(System.get_env("KORA_FRAME_ANCESTORS", ""), " ", trim: true),
    host_name: System.get_env("KORA_HOST_NAME"),
    host_url: System.get_env("KORA_HOST_URL"),
    entry_from_host_only: System.get_env("KORA_ENTRY_FROM_HOST_ONLY") in ~w(true 1),
    room_url: System.get_env("KORA_ROOM_URL"),
    club_url: System.get_env("KORA_CLUB_URL"),
    # Heartbeat of the evening e-mail (Patrimoware DEC-064); unset, no ping.
    heartbeats: %{digest: System.get_env("KORA_HEARTBEAT_URL_DIGEST")},
    avatar_hosts: String.split(System.get_env("KORA_AVATAR_HOSTS", ""), " ", trim: true),
    # Instance Baraza de Kwemou (D031) : le lieu se nomme autrement que « le club »,
    # et un membre sort d'un salon tout de suite, sans e-mail (la rencontre est finie
    # ou la famille s'est désistée : rien à corriger de son côté).
    wording: [
      place_in: System.get_env("KORA_PLACE_IN", "au club"),
      open_label: System.get_env("KORA_OPEN_LABEL", "Ouvrir le club"),
      admin_label: System.get_env("KORA_ADMIN_LABEL", "admin du club"),
      the_place: System.get_env("KORA_THE_PLACE", "le club"),
      of_the_place: System.get_env("KORA_OF_THE_PLACE", "du club"),
      # Le nom d'un salon (D032) : « kibaraza » chez Kwemou, masculin comme « salon ».
      room: System.get_env("KORA_ROOM_WORD", "salon"),
      rooms: System.get_env("KORA_ROOMS_WORD", "salons")
    ],
    leaving_grace_days: String.to_integer(System.get_env("KORA_LEAVING_GRACE_DAYS", "30")),
    # Le teint des émojis de personnes et de mains pour qui n'en a pas choisi
    # (D037) : none | medium | medium_dark | dark. Vide : le jaune (Patrimoware) ;
    # Baraza : medium_dark.
    default_skin_tone: System.get_env("KORA_DEFAULT_SKIN_TONE"),
    # Le bouton d'émojis de la saisie, aussi sur téléphone (D038) : « true » pour
    # Baraza, où le clavier du téléphone ne donne pas les teints voulus.
    # Vide : masqué sur téléphone comme avant (Patrimoware, D012).
    phone_emoji_button: System.get_env("KORA_PHONE_EMOJI_BUTTON") == "true",
    # Combien de jours un salon archivé par l'hôte reste lisible par ses membres
    # (D034) ; ensuite il est retiré : plus personne n'y a accès, rien n'est
    # effacé. Vide : lisible pour toujours (Patrimoware). Kwemou : 730, deux ans.
    archive_readable_days:
      (case System.get_env("KORA_ARCHIVE_READABLE_DAYS", "") do
         "" -> nil
         days -> String.to_integer(days)
       end),
    legal:
      [
        impressum: System.get_env("KORA_IMPRESSUM_URL"),
        datenschutz: System.get_env("KORA_DATENSCHUTZ_URL")
      ]
      |> Enum.reject(fn {_, v} -> is_nil(v) end)

  config :kora, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :kora, KoraWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :kora, KoraWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :kora, KoraWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :kora, Kora.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.

  # Configure Sentry DSN for production
  if sentry_dsn = System.get_env("SENTRY_DSN") do
    config :sentry, dsn: sentry_dsn
  end

  # Configure mailer for production (Resend). Without a key the app still
  # starts, and every sending fails visibly instead of vanishing.
  if resend_api_key = System.get_env("RESEND_API_KEY") do
    config :kora, Kora.Mailer,
      adapter: Swoosh.Adapters.Resend,
      api_key: resend_api_key

    config :swoosh, :api_client, Swoosh.ApiClient.Req
  else
    config :kora, Kora.Mailer, adapter: Kora.Mailer.NotConfigured
  end
end
