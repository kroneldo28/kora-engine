# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :kora,
  ecto_repos: [Kora.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :kora, KoraWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: KoraWeb.ErrorHTML, json: KoraWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Kora.PubSub,
  live_view: [signing_salt: "kJeEXodv"]

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :kora, Kora.Mailer, adapter: Swoosh.Adapters.Local

# Community (D009). Overridden in runtime.exs for production.
config :kora,
  mail_from: {"Kora", "kora@localhost"},
  mail_reply_to: nil,
  uploads_dir: Path.expand("../priv/uploads", __DIR__),
  default_account_slug: nil,
  join_hint: nil,
  legal: [],
  # Entry from the host application (D010)
  sso_secret: nil,
  frame_ancestors: [],
  host_name: nil,
  room_url: nil,
  club_url: nil,
  avatar_hosts: [],
  host_url: nil,
  entry_from_host_only: false

# Day separators are drawn in Europe/Berlin, where the members live (D012).
# The time zone data ships with the release: no download at runtime.
config :elixir, :time_zone_database, Tzdata.TimeZoneDatabase
config :tzdata, :autoupdate, :disabled
config :kora, :time_zone, "Europe/Berlin"

# L'interface parle la langue du membre (D033) : le français est la source
# (les msgid sont le texte français) et la langue par défaut.
config :kora, KoraWeb.Gettext, default_locale: "fr", locales: ~w(fr en de it)

# Le nombre de membres d'un salon (D029) : l'équipe le voit toujours ; les
# membres le verront quand le club comptera au moins ce nombre de membres hors
# équipe. `nil` : réservé à l'équipe. Un petit nombre exposé désignerait
# presque les personnes (D015).
config :kora, :effectif_visible_a_partir_de, nil

# One-time tokens travel in paths and forms: keep them out of the logs.
config :phoenix, :filter_parameters, ["password", "token", "code", "email"]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  kora: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.12",
  kora: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configure Oban (background jobs)
config :kora, Oban,
  repo: Kora.Repo,
  plugins: [
    Oban.Plugins.Pruner,
    # The daily digest (D014), at 18:00 where the members live.
    {Oban.Plugins.Cron,
     crontab: [
       {"0 18 * * *", Kora.Workers.DailyDigest},
       # Months of grace and idle rooms (D015)
       {"30 3 * * *", Kora.Workers.Housekeeping}
     ],
     timezone: "Europe/Berlin"}
  ],
  queues: [default: 10, mailers: 20, webhooks: 5, notifications: 10]

# Configure Sentry (error monitoring)
# DSN is set in runtime.exs for prod only; when nil, Sentry won't send events
config :sentry,
  # Finch rather than hackney: see Kora.SentryClient
  client: Kora.SentryClient,
  environment_name: config_env(),
  enable_source_code_context: true,
  root_source_code_paths: [File.cwd!()]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
