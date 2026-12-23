defmodule SharedRoutines.Repo do
  use Ecto.Repo,
    otp_app: :shared_routines,
    adapter: Ecto.Adapters.Postgres
end
