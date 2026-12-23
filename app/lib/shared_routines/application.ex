defmodule SharedRoutines.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    SharedRoutines.Encrypted.Binary.validate_config!()

    children = [
      SharedRoutinesWeb.Telemetry,
      SharedRoutines.Repo,
      {Oban, Application.fetch_env!(:shared_routines, Oban)},
      {DNSCluster, query: Application.get_env(:shared_routines, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: SharedRoutines.PubSub},
      # Start a worker by calling: SharedRoutines.Worker.start_link(arg)
      # {SharedRoutines.Worker, arg},
      # Start to serve requests, typically the last entry
      SharedRoutinesWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: SharedRoutines.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SharedRoutinesWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
