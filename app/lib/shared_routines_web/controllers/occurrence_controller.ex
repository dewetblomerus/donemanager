defmodule SharedRoutinesWeb.OccurrenceController do
  @moduledoc """
  The occurrence action and its inert show page.

  `GET /occurrences/:id/execute` performs the task-type action and renders the
  page. Scheduled/interval occurrences are completed; timer occurrences start
  their countdown due time.
  `GET /occurrences/:id` is the inert show. Both authorize the user by household
  membership via `Tasks.get_occurrence!/2`. See architecture/database.md.
  """

  use SharedRoutinesWeb, :controller

  alias SharedRoutines.Tasks
  alias SharedRoutines.Tasks.TaskOccurrence

  def execute(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    occurrence = Tasks.get_occurrence!(scope, id)
    {outcome, occurrence} = execute_occurrence(occurrence, scope.user.id)

    conn
    |> render(:show, occurrence: occurrence, outcome: outcome, current_user_id: scope.user.id)
  end

  def show(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    occurrence = Tasks.get_occurrence!(scope, id)
    render(conn, :show, occurrence: occurrence, outcome: nil, current_user_id: scope.user.id)
  end

  def complete(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    occurrence = Tasks.get_occurrence!(scope, id)
    {outcome, occurrence} = Tasks.complete_occurrence(occurrence, scope.user.id)

    render(conn, :show, occurrence: occurrence, outcome: outcome, current_user_id: scope.user.id)
  end

  def cancel_timer(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope
    occurrence = Tasks.get_occurrence!(scope, id)
    {:ok, _occurrence} = Tasks.cancel_timer_occurrence(occurrence, scope.user.id)

    conn
    |> put_flash(:info, "Timer cancelled.")
    |> redirect(to: ~p"/tasks/#{occurrence.task}")
  end

  defp execute_occurrence(%{task: %{task_type: "timer"}} = occurrence, user_id),
    do: Tasks.start_timer_occurrence(occurrence, user_id)

  # A scheduled slot whose window has passed must not be completed on a late tap
  # (e.g. tapping yesterday's reminder), which would falsely read "done" and risk
  # double-doing today's occurrence. Render the expired state instead.
  defp execute_occurrence(occurrence, user_id) do
    if TaskOccurrence.expired?(occurrence) do
      {:expired, occurrence}
    else
      Tasks.complete_occurrence(occurrence, user_id)
    end
  end
end
