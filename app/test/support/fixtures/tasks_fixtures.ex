defmodule SharedRoutines.TasksFixtures do
  @moduledoc "Test fixtures for the Tasks context."

  alias SharedRoutines.Accounts.Scope
  alias SharedRoutines.Tasks

  @doc "Creates a task (with its eager occurrence) in the scope's household."
  def task_fixture(%Scope{} = scope, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        "name" => "Spot breakfast",
        "task_type" => "scheduled",
        "due_time" => "08:00:00",
        "expiration_time" => "11:00:00"
      })

    {:ok, task} = Tasks.create_task(scope, attrs)
    task
  end
end
