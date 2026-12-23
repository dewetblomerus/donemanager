# Scheduling

How occurrences are generated and reminders sent. `TaskReconcileWorker` runs from
Oban cron every minute: generate first, then remind, so a freshly due occurrence
is reminded on the same tick.

The loop derives all work from Postgres state, not from a delta. A crash, restart
or skipped tick is repaired by the next run.

## The invariant

> An active `scheduled` or `interval` task has one open occurrence. When it
> resolves, create the next.

An occurrence is **resolved** when `completed_at` is set or `expires_at` has
passed. There is no status column, and future occurrences are never
pre-generated.

`scheduled` tasks require `expiration_time`: a missed slot resolves by expiring,
so it cannot block the next one. `interval` occurrences never expire and stay
overdue until completed.

## Generate

For each active `scheduled` or `interval` task, look at the latest occurrence. If
there is none, or it is resolved, insert the next:

| Type | No occurrence yet | After a resolved one |
|---|---|---|
| `scheduled` | next slot | next slot |
| `interval` | due now | `completed_at` + `interval_minutes` |

A **slot** is the next `due_time` on an allowed `cadence_weekdays` day (empty
means every day), in `households.timezone`. `expires_at` follows the
midnight-crossing rule in [database.md](database.md).

The `(task_id, due_at)` unique index makes the insert safe to repeat.

Each task is then checked against the invariant, and a breach is logged as
`reconcile invariant breach`. One case is expected and not logged: a `scheduled`
task completed before its `due_time` computes the same slot again, so the next
occurrence appears only once `due_time` passes.

## Remind

For each occurrence of an active task (**all** types) that is due, not completed
and not expired, notify every household member with a `pushover_user_key`.

- The first reminder sends at once. It repeats every
  `tasks.reminder_interval_minutes`; null means only once.
- `notification_deliveries` holds one row per `(occurrence, user, "reminder")`,
  updated on each send. It is what prevents duplicates.
- A failed send is recorded too (`last_status = "error"`), so it is not retried
  until the interval passes, or ever if the interval is null.
- Quiet hours lower the priority to `-1` (silent) but still send.
- The "Mark done" link opens `GET /occurrences/{id}/execute` for that occurrence.
  An expired occurrence is not completed by a late tap.

## Outside the loop

- **Task creation** inserts the first occurrence straight away.
- **Timers** are created and cancelled by user action. The loop only reminds them.
- **Link taps** never create a `scheduled` or `interval` occurrence. A missing one
  is logged, so generation gaps stay visible.
- **Completing from the web** creates an occurrence if a task has none.
- **Display status** is derived from the household-local clock by `TaskStatus`;
  see [flows.md](flows.md).

## The job

- Queue `reconcile`, one slot. The worker is `unique` over incomplete states, so
  a slow run causes later ticks to be skipped instead of piling up.
- `max_attempts: 1`: a failed run is not retried, the next tick covers it.
- Finished jobs are pruned after 7 days.

Oban was chosen over an in-process timer; see [decisions.md](decisions.md).

## Editing a task

Changing the type or schedule reschedules the open occurrence. Resolved ones are
never rewritten.

- `scheduled`: the first allowed date whose window is still open and was not
  already resolved. A time already past is used only for the date the open
  occurrence was already on.
- `interval`: `interval_minutes` after the last completion, or due now if never
  completed.
- `timer`: a running countdown keeps its time.

If the due time moves, reminders for that occurrence start over.
