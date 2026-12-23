# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :shared_routines,
  ecto_repos: [SharedRoutines.Repo],
  generators: [timestamp_type: :utc_datetime_usec, binary_id: true]

# IANA time zone data (pure Elixir, no runtime fetch) so UTC instants can be
# rendered in a household's local wall-clock time. See architecture/decisions.md.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# UUIDv7 primary/foreign keys, and `timestamptz` columns for all migrations.
# Schema fields stay `:utc_datetime_usec` so Ecto enforces UTC with microsecond
# precision. See architecture/database.md and architecture/decisions.md.
config :shared_routines, SharedRoutines.Repo,
  migration_primary_key: [type: :uuid],
  migration_foreign_key: [type: :uuid],
  migration_timestamps: [type: :timestamptz]

config :shared_routines, Oban,
  repo: SharedRoutines.Repo,
  queues: [reconcile: 1, notifications: 1],
  # The every-minute cron job otherwise piles up forever.
  pruner: [max_age: {7, :days}],
  plugins: [
    {Oban.Plugins.Cron, crontab: [{"* * * * *", SharedRoutines.Workers.TaskReconcileWorker}]}
  ]

# Phoenix Scopes: household isolation keyed on household_id (architecture/decisions.md).
config :shared_routines, :scopes,
  user: [
    default: true,
    module: SharedRoutines.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:household, :id],
    schema_key: :household_id,
    schema_type: :binary_id,
    schema_table: :households,
    test_data_fixture: SharedRoutines.HouseholdsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

# Auth0 via Ueberauth. client_id/domain are per-env (dev.exs/prod.exs);
# client_secret comes from AUTH0_CLIENT_SECRET in runtime.exs.
config :ueberauth, Ueberauth,
  providers: [
    auth0: {Ueberauth.Strategy.Auth0, []}
  ]

# Configure the endpoint
config :shared_routines, SharedRoutinesWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SharedRoutinesWeb.ErrorHTML, json: SharedRoutinesWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: SharedRoutines.PubSub,
  live_view: [signing_salt: "rM/JMQ+O"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :shared_routines, SharedRoutines.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  shared_routines: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  shared_routines: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Hide secrets in Phoenix request logging and error reports.
config :phoenix, :filter_parameters, ["access_token"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
