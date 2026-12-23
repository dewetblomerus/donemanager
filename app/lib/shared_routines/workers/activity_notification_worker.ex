defmodule SharedRoutines.Workers.ActivityNotificationWorker do
  @moduledoc "Tells the rest of a household about a chore change."

  # No retries: a partial failure must not re-send to everyone.
  use Oban.Worker, queue: :notifications, max_attempts: 1

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    SharedRoutines.Notifications.send_activity(
      args["household_id"],
      args["actor_id"],
      args["task_name"],
      args["event"]
    )
  end
end
