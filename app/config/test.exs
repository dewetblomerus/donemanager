import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :shared_routines, SharedRoutines.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "shared_routines_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :shared_routines, SharedRoutinesWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "IAlJAu9m2ZSrok0jvuNJEirhYXt/hSYUMOfh10Y6qucmsWTX6M3LbLcTnzLXwjoK",
  server: false

# In test we don't send emails
config :shared_routines, SharedRoutines.Mailer, adapter: Swoosh.Adapters.Test

config :shared_routines, Oban, testing: :manual

# Fixed (non-secret) at-rest encryption key for tests.
config :shared_routines, SharedRoutines.Encrypted,
  keys: %{1 => Base.decode64!("9cN/8mYah2y89RvKRuImVec3xImGxX/avhr7Z8kW19s=")},
  primary: 1

# Stub Pushover transport; no real network calls in tests.
config :shared_routines, SharedRoutines.Pushover,
  app_token: "test-token",
  plug: {Req.Test, SharedRoutines.Pushover}

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
