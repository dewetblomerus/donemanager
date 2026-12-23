defmodule SharedRoutines.TasksTest do
  use SharedRoutines.DataCase, async: true
  use Oban.Testing, repo: SharedRoutines.Repo

  import SharedRoutines.HouseholdsFixtures
  import SharedRoutines.TasksFixtures
  import ExUnit.CaptureLog

  alias SharedRoutines.Tasks
  alias SharedRoutines.Tasks.TaskOccurrence
  alias SharedRoutines.Workers.ActivityNotificationWorker

  describe "create_task/2" do
    test "creates the task and eagerly generates its current occurrence" do
      scope = owner_scope_fixture()

      assert {:ok, task} =
               Tasks.create_task(scope, %{
                 "name" => "Spot breakfast",
                 "task_type" => "scheduled",
                 "due_time" => "08:00:00",
                 "expiration_time" => "11:00:00"
               })

      assert task.name == "Spot breakfast"
      assert task.household_id == scope.household.id

      occurrence = Tasks.current_occurrence(task)
      assert occurrence
      refute Tasks.done?(occurrence)
    end

    test "requires a name" do
      scope = owner_scope_fixture()
      assert {:error, changeset} = Tasks.create_task(scope, %{"task_type" => "timer"})
      assert "can't be blank" in errors_on(changeset).name
    end

    test "requires an explicit task type (no default)" do
      scope = owner_scope_fixture()
      assert {:error, changeset} = Tasks.create_task(scope, %{"name" => "Mystery"})
      assert "can't be blank" in errors_on(changeset).task_type
    end
  end

  describe "create_task/2 conditional validation" do
    test "a scheduled task needs due time and expiration" do
      scope = owner_scope_fixture()

      assert {:error, changeset} =
               Tasks.create_task(scope, %{"name" => "Feed", "task_type" => "scheduled"})

      assert "can't be blank" in errors_on(changeset).due_time
      assert "can't be blank" in errors_on(changeset).expiration_time
    end

    test "a scheduled task may use blank weekdays for every day" do
      scope = owner_scope_fixture()

      assert {:ok, task} =
               Tasks.create_task(scope, %{
                 "name" => "Bins",
                 "task_type" => "scheduled",
                 "due_time" => "18:00:00",
                 "expiration_time" => "20:00:00"
               })

      assert task.cadence_weekdays == []
    end

    test "a scheduled task may restrict to selected weekdays" do
      scope = owner_scope_fixture()

      assert {:ok, task} =
               Tasks.create_task(scope, %{
                 "name" => "Bins",
                 "task_type" => "scheduled",
                 "cadence_weekdays" => ["tu"],
                 "due_time" => "18:00:00",
                 "expiration_time" => "20:00:00"
               })

      assert task.cadence_weekdays == ["tu"]
    end

    test "an interval task needs an interval and ignores schedule fields" do
      scope = owner_scope_fixture()

      assert {:error, changeset} =
               Tasks.create_task(scope, %{"name" => "Dog out", "task_type" => "interval"})

      assert "can't be blank" in errors_on(changeset).interval_minutes

      assert {:ok, task} =
               Tasks.create_task(scope, %{
                 "name" => "Dog out",
                 "task_type" => "interval",
                 "interval_minutes" => "180",
                 "due_time" => "09:00:00"
               })

      assert task.interval_minutes == 180
      # Schedule-only fields are cleared for an interval task.
      assert task.due_time == nil
    end

    test "a timer task needs interval minutes and carries no cadence" do
      scope = owner_scope_fixture()

      assert {:error, changeset} =
               Tasks.create_task(scope, %{"name" => "Laundry", "task_type" => "timer"})

      assert "can't be blank" in errors_on(changeset).interval_minutes

      assert {:ok, task} =
               Tasks.create_task(scope, %{
                 "name" => "Laundry",
                 "task_type" => "timer",
                 "interval_minutes" => "60"
               })

      assert task.interval_minutes == 60
    end
  end

  describe "update_task/3" do
    test "updates a task in the scope's household" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)

      assert {:ok, updated} =
               Tasks.update_task(scope, task, %{"name" => "Spot dinner", "due_time" => "18:00"})

      assert updated.name == "Spot dinner"
      assert updated.due_time == ~T[18:00:00]
    end

    test "rejects updating a task from another household" do
      owner = owner_scope_fixture()
      task = task_fixture(owner)
      other = owner_scope_fixture()

      assert {:error, :unauthorized} = Tasks.update_task(other, task, %{"name" => "Hijack"})
    end
  end

  describe "update_task/4 rescheduling" do
    # 2026-06-01 is a Monday; the fixture household is in UTC.
    setup do
      scope = owner_scope_fixture()
      task = task_fixture(scope)
      %{scope: scope, task: task, occurrence: put_slot(task, ~D[2026-06-01])}
    end

    defp put_slot(task, date, attrs \\ %{}) do
      task
      |> Tasks.current_occurrence()
      |> TaskOccurrence.changeset(
        Map.merge(
          %{
            due_at: DateTime.new!(date, ~T[08:00:00.000000]),
            expires_at: DateTime.new!(date, ~T[11:00:00.000000])
          },
          attrs
        )
      )
      |> Repo.update!()
    end

    defp edit(scope, task, attrs, now) do
      {:ok, task} = Tasks.update_task(scope, task, attrs, now)
      Tasks.current_occurrence(task)
    end

    test "moves the open occurrence to the new times", ctx do
      updated =
        edit(
          ctx.scope,
          ctx.task,
          %{"due_time" => "09:00", "expiration_time" => "12:00"},
          ~U[2026-06-01 07:00:00Z]
        )

      assert updated.id == ctx.occurrence.id
      assert updated.due_at == ~U[2026-06-01 09:00:00.000000Z]
      assert updated.expires_at == ~U[2026-06-01 12:00:00.000000Z]
    end

    test "keeps today's slot when the new time has passed but not expired", ctx do
      updated = edit(ctx.scope, ctx.task, %{"due_time" => "08:30"}, ~U[2026-06-01 09:00:00Z])
      assert updated.due_at == ~U[2026-06-01 08:30:00.000000Z]
    end

    test "moves to the next day when the new window has closed", ctx do
      updated =
        edit(
          ctx.scope,
          ctx.task,
          %{"due_time" => "06:00", "expiration_time" => "07:00"},
          ~U[2026-06-01 09:00:00Z]
        )

      assert updated.due_at == ~U[2026-06-02 06:00:00.000000Z]
    end

    test "honors new weekdays", ctx do
      updated =
        edit(ctx.scope, ctx.task, %{"cadence_weekdays" => ["we"]}, ~U[2026-06-01 07:00:00Z])

      assert updated.due_at == ~U[2026-06-03 08:00:00.000000Z]
    end

    test "does not repeat a slot already completed that day", ctx do
      put_slot(ctx.task, ~D[2026-06-01], %{completed_at: ~U[2026-06-01 08:05:00.000000Z]})

      Repo.insert!(%TaskOccurrence{
        task_id: ctx.task.id,
        due_at: ~U[2026-06-02 08:00:00.000000Z],
        expires_at: ~U[2026-06-02 11:00:00.000000Z],
        inserted_at: DateTime.add(DateTime.utc_now(), 1, :second)
      })

      updated =
        edit(
          ctx.scope,
          ctx.task,
          %{"due_time" => "10:00", "expiration_time" => "12:00"},
          ~U[2026-06-01 09:00:00Z]
        )

      assert updated.due_at == ~U[2026-06-02 10:00:00.000000Z]
    end

    test "leaves a completed occurrence alone", ctx do
      done = put_slot(ctx.task, ~D[2026-06-01], %{completed_at: ~U[2026-06-01 08:05:00.000000Z]})

      updated = edit(ctx.scope, ctx.task, %{"due_time" => "10:00"}, ~U[2026-06-01 09:00:00Z])

      assert updated.due_at == done.due_at
    end

    test "restarts reminders only when the due time moves", ctx do
      Repo.insert!(%SharedRoutines.Notifications.NotificationDelivery{
        task_occurrence_id: ctx.occurrence.id,
        user_id: ctx.scope.user.id,
        notification_type: "reminder",
        last_sent_at: ~U[2026-06-01 08:00:00.000000Z],
        reminder_count: 1
      })

      now = ~U[2026-06-01 09:00:00Z]
      deliveries = SharedRoutines.Notifications.NotificationDelivery

      edit(ctx.scope, ctx.task, %{"expiration_time" => "12:00"}, now)
      assert Repo.aggregate(deliveries, :count) == 1

      edit(ctx.scope, Repo.reload!(ctx.task), %{"due_time" => "08:30"}, now)
      assert Repo.aggregate(deliveries, :count) == 0
    end

    test "an interval edit counts from the last completion", %{scope: scope} do
      task = task_fixture(scope, %{"task_type" => "interval", "interval_minutes" => 60})

      Repo.insert!(%TaskOccurrence{
        task_id: task.id,
        due_at: ~U[2026-06-01 06:00:00.000000Z],
        completed_at: ~U[2026-06-01 07:00:00.000000Z],
        inserted_at: DateTime.add(DateTime.utc_now(), -1, :day)
      })

      updated = edit(scope, task, %{"interval_minutes" => 180}, ~U[2026-06-01 07:30:00Z])

      assert updated.due_at == ~U[2026-06-01 10:00:00.000000Z]
    end
  end

  describe "complete_via_web/2" do
    test "completes attributed to the user, then reports duplicates" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)

      assert {:ok, :completed} = Tasks.complete_via_web(scope, task)

      occurrence = Tasks.current_occurrence(task)
      assert Tasks.done?(occurrence)
      assert occurrence.completed_by_id == scope.user.id

      assert {:ok, :duplicate} = Tasks.complete_via_web(scope, task)
      assert Tasks.done?(Tasks.current_occurrence(task))
    end

    test "rejects a user not in the task's household" do
      owner = owner_scope_fixture()
      task = task_fixture(owner)
      other = owner_scope_fixture()

      assert {:error, :unauthorized} = Tasks.complete_via_web(other, task)
    end
  end

  describe "complete_occurrence/2" do
    test "completes an open occurrence, then is a no-op when already done" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)
      occurrence = Tasks.current_occurrence(task)

      assert {:completed, occurrence} = Tasks.complete_occurrence(occurrence, scope.user.id)
      assert Tasks.done?(occurrence)
      assert occurrence.completed_by_id == scope.user.id

      assert {:duplicate, occurrence} = Tasks.complete_occurrence(occurrence, scope.user.id)
      # Still done — a duplicate attempt does not undo completion.
      assert Tasks.done?(occurrence)
    end
  end

  describe "start_timer_occurrence/1" do
    test "sets the due time in the future and does not extend an already-running timer" do
      scope = owner_scope_fixture()
      task = task_fixture(scope, %{"task_type" => "timer", "interval_minutes" => 60})
      occurrence = task |> Tasks.current_occurrence() |> Repo.preload(task: :household)

      assert {:started, started} = Tasks.start_timer_occurrence(occurrence, scope.user.id)
      refute Tasks.done?(started)
      assert DateTime.compare(started.due_at, DateTime.utc_now()) == :gt

      assert {:running, running} = Tasks.start_timer_occurrence(started, scope.user.id)
      assert DateTime.compare(running.due_at, started.due_at) == :eq
    end

    test "creates a fresh occurrence after a timer is completed" do
      scope = owner_scope_fixture()
      task = task_fixture(scope, %{"task_type" => "timer", "interval_minutes" => 60})

      occurrence =
        task
        |> Tasks.current_occurrence()
        |> TaskOccurrence.changeset(%{
          completed_at: ~U[2026-06-28 06:00:00Z],
          completed_by_id: scope.user.id
        })
        |> Repo.update!()
        |> Repo.preload(task: :household)

      assert {:completed, ^occurrence} = Tasks.start_timer_occurrence(occurrence, scope.user.id)

      fresh = Tasks.current_or_create_occurrence(task)

      assert fresh.id != occurrence.id
      refute Tasks.done?(fresh)
    end
  end

  describe "activity notifications" do
    test "a completion enqueues once" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)
      occurrence = Tasks.current_occurrence(task)

      {:completed, done} = Tasks.complete_occurrence(occurrence, scope.user.id)
      {:duplicate, _} = Tasks.complete_occurrence(done, scope.user.id)

      assert [%{args: args}] = all_enqueued(worker: ActivityNotificationWorker)

      assert args == %{
               "household_id" => scope.household.id,
               "actor_id" => scope.user.id,
               "task_name" => task.name,
               "event" => "completed"
             }
    end

    test "timer start and cancel each enqueue once" do
      scope = owner_scope_fixture()
      task = task_fixture(scope, %{"task_type" => "timer", "interval_minutes" => 60})
      occurrence = task |> Tasks.current_occurrence() |> Repo.preload(task: :household)

      {:started, started} = Tasks.start_timer_occurrence(occurrence, scope.user.id)
      {:running, _} = Tasks.start_timer_occurrence(started, scope.user.id)
      {:ok, _} = Tasks.cancel_timer_occurrence(started, scope.user.id)

      events =
        for job <- all_enqueued(worker: ActivityNotificationWorker), do: job.args["event"]

      assert Enum.sort(events) == ["timer_cancelled", "timer_started"]
    end

    test "deleting a completed timer occurrence enqueues nothing" do
      scope = owner_scope_fixture()
      task = task_fixture(scope, %{"task_type" => "timer", "interval_minutes" => 60})

      occurrence =
        task
        |> Tasks.current_occurrence()
        |> TaskOccurrence.changeset(%{completed_at: DateTime.utc_now()})
        |> Repo.update!()
        |> Repo.preload(task: :household)

      {:ok, _} = Tasks.cancel_timer_occurrence(occurrence, scope.user.id)

      refute_enqueued(worker: ActivityNotificationWorker)
    end
  end

  describe "reconcile_occurrences/1" do
    test "bootstraps an active scheduled task with no occurrence" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)
      occurrence = Tasks.current_occurrence(task)
      assert {:ok, _occurrence} = Repo.delete(occurrence)

      assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 06:00:00Z])

      occurrence = Tasks.current_occurrence(task)
      assert occurrence.task_id == task.id
      assert DateTime.compare(occurrence.due_at, ~U[2026-06-28 08:00:00Z]) == :eq
      assert DateTime.compare(occurrence.expires_at, ~U[2026-06-28 11:00:00Z]) == :eq
    end

    test "creates the next scheduled occurrence when the current one expired" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)

      task
      |> Tasks.current_occurrence()
      |> TaskOccurrence.changeset(%{
        due_at: ~U[2026-06-28 08:00:00Z],
        expires_at: ~U[2026-06-28 11:00:00Z]
      })
      |> Repo.update!()

      assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 12:00:00Z])
      assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 12:00:00Z])

      occurrences =
        from(o in TaskOccurrence, where: o.task_id == ^task.id, order_by: [asc: o.due_at])
        |> Repo.all()

      assert length(occurrences) == 2
      assert DateTime.compare(List.last(occurrences).due_at, ~U[2026-06-29 08:00:00Z]) == :eq
    end

    test "creates the next interval occurrence from the completion time" do
      scope = owner_scope_fixture()
      task = task_fixture(scope, %{"task_type" => "interval", "interval_minutes" => 180})

      task
      |> Tasks.current_occurrence()
      |> TaskOccurrence.changeset(%{completed_at: ~U[2026-06-28 06:00:00Z]})
      |> Repo.update!()

      assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 06:01:00Z])

      occurrence = Tasks.current_occurrence(task)
      assert occurrence.completed_at == nil
      assert occurrence.expires_at == nil
      assert DateTime.compare(occurrence.due_at, ~U[2026-06-28 09:00:00Z]) == :eq
    end

    test "leaves unresolved active occurrences alone" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)

      assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 06:00:00Z])

      assert Repo.aggregate(from(o in TaskOccurrence, where: o.task_id == ^task.id), :count) == 1
    end

    test "does not generate timer occurrences" do
      scope = owner_scope_fixture()
      task = task_fixture(scope, %{"task_type" => "timer", "interval_minutes" => 60})
      occurrence = Tasks.current_occurrence(task)
      assert {:ok, _occurrence} = Repo.delete(occurrence)

      assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 06:00:00Z])

      assert Tasks.current_occurrence(task) == nil
    end
  end

  describe "reconcile_occurrences/1 invariant audit" do
    test "logs a breach when a task carries more than one open occurrence" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)

      Tasks.current_occurrence(task)
      |> TaskOccurrence.changeset(%{
        due_at: ~U[2026-06-28 08:00:00Z],
        expires_at: ~U[2026-06-28 11:00:00Z]
      })
      |> Repo.update!()

      # A duplicate open slot the loop should never have left behind.
      task
      |> Ecto.build_assoc(:occurrences)
      |> TaskOccurrence.changeset(%{
        due_at: ~U[2026-06-29 08:00:00Z],
        expires_at: ~U[2026-06-29 11:00:00Z]
      })
      |> Repo.insert!()

      log =
        capture_log(fn ->
          assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 06:00:00Z])
        end)

      assert log =~ "invariant breach"
      assert log =~ "2 open occurrences"
    end

    test "does not log for a scheduled slot completed before its due time" do
      scope = owner_scope_fixture()
      task = task_fixture(scope)

      # Completed early: the next slot collides and is skipped until due_time,
      # leaving zero open occurrences — the known-benign state, not a breach.
      Tasks.current_occurrence(task)
      |> TaskOccurrence.changeset(%{
        due_at: ~U[2026-06-28 08:00:00Z],
        expires_at: ~U[2026-06-28 11:00:00Z],
        completed_at: ~U[2026-06-28 07:00:00Z]
      })
      |> Repo.update!()

      log =
        capture_log(fn ->
          assert :ok = Tasks.reconcile_occurrences(~U[2026-06-28 07:30:00Z])
        end)

      refute log =~ "invariant breach"
    end
  end

  describe "household isolation (default-deny)" do
    test "list_tasks only returns the scope household's tasks" do
      owner = owner_scope_fixture()
      task_fixture(owner)
      _other = task_fixture(owner_scope_fixture())

      assert [task] = Tasks.list_tasks(owner)
      assert task.household_id == owner.household.id
    end

    test "get_task! raises for a task in another household" do
      owner = owner_scope_fixture()
      task = task_fixture(owner)
      stranger = owner_scope_fixture()

      assert_raise Ecto.NoResultsError, fn -> Tasks.get_task!(stranger, task.id) end
    end
  end
end
