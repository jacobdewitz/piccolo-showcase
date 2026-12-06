# Employee time tracking

[Back to overview](../README.md)

I built Piccolo's time tracking system. Employees clock in and out (and on and off breaks) from a shared time-clock
page or their own device. They review and confirm their hours, can edit times, break totals, or net hours directly,
and log paid time off and how their time split across work categories. Supervisors review a pay-period grid of every
employee's hours and approve a day or a whole week at once.

- [Data model](#data-model)
- [One pipeline for every change](#one-pipeline-for-every-change)
- [Clocking in and out](#clocking-in-and-out)
- [Editing totals directly](#editing-totals-directly)
- [Scheduled jobs](#scheduled-jobs)
- [Supervisor approval](#supervisor-approval)
- [Code](#code)

## Data model

```mermaid
erDiagram
    USERS ||--o{ WORK_DURATIONS : "one per date"
    WORK_DURATIONS ||--o{ BREAKS : has
    WORK_DURATIONS ||--o{ WORK_DURATION_ALLOCATIONS : "split into"
    WORK_CATEGORIES ||--o{ WORK_DURATION_ALLOCATIONS : categorizes
```

- A **work duration** is one employee's workday: wall-clock `start_time` and `end_time` (`HH:MM`), stored raw and net
  durations in seconds, PTO hours and category, and the `user_confirmed`, `supervisor_approved`, and
  `auto_clocked_out` flags. `UNIQUE (user_id, date)` guarantees one per day.
- **Breaks** are only ever changed *through* their workday (`autosave: true`, `inverse_of`), so break edits are
  validated and saved in the same transaction as the totals that depend on them.
- Times are wall-clock strings on purpose. Payroll cares about what the shop clock said, the workday never crosses
  midnight, and zero-padded `HH:MM` strings compare correctly as strings.

More in the [ERD](../database/erd/time-tracking-and-users.md).

## One pipeline for every change

A workday's numbers can change in many ways: a clock-in or clock-out, starting or ending a break, editing the clock-in
or clock-out time, editing total break minutes, editing net hours, or an auto clock-out. Rather than giving each of
those its own calculation path that could drift from the others, **every** change runs through one ordered
`before_validation` pipeline, so the stored durations always match what was validated:

```ruby
# Every change to the times or breaks goes through this one pipeline before validation, so the stored durations
# always match what gets validated and saved
before_validation :handle_times, unless: :marked_for_destruction?

def handle_times
  set_times_from_strings # set clock in and clock out times from user time inputs
  normalize_clock_times # 'HH:MM' for this record and its breaks
  correct_am_pm_mix_up # if the clock out time is before clock in time, flip whichever one was just changed
  apply_total_break_duration # user set the total break time directly, so adjust the breaks to match
  apply_net_duration_parts # user set the net duration directly, so derive the clock out time from it
  end_breaks_at_clock_out # clocking out ends any break still in progress
  calculate_duration_from_times # final raw/net durations from the times and breaks
end
```

The order matters. For example, the AM/PM correction runs before any duration math: if someone types a clock-out of
`4:30` after a `8:00` clock-in, the time that was *just changed* flips to `16:30`, but only if that puts the times
back in order. Validations (such as positive time values and break durations) run after the pipeline, so they
catch bad data no matter which way it came in.

## Clocking in and out

```mermaid
stateDiagram-v2
    [*] --> NotStarted: 4 a.m. CreateWorkdayJob
    NotStarted --> ClockedIn: clock_in!
    ClockedIn --> OnBreak: start_break!
    OnBreak --> ClockedIn: end_break!
    ClockedIn --> ClockedOut: clock_out!
    OnBreak --> ClockedOut: clock_out! ends the break
    ClockedOut --> ClockedIn: clock_in! adds a break for the gap
    ClockedIn --> ClockedOut: 10 p.m. auto_clock_out! is flagged
```

Clocking back in after clocking out turns the gap into a break, so net hours stay correct without anyone doing math:

```ruby
def clock_in!
  return if currently_clocked_in?

  now = current_clock_time
  if not_started?
    self.start_time = now
  else
    # Clocking back in, so add a break for the time they were clocked out. If they had set their clock out time to
    # later in the day, we can't know how long they were actually out, so no break.
    breaks.build(start_time: end_time, end_time: now) if end_time < now
    self.end_time = nil
    self.raw_duration_seconds = nil
    self.net_duration_seconds = nil
  end
  save
end
```

## Editing totals directly

Many employees think in totals ("I took 45 minutes of breaks", "I worked 7h 30m"), not timestamps, so the table lets
them edit totals and the model works backwards:

- **Total break minutes.** Lengthening extends the first finished break, or creates a standard break if there are
  none. Shortening trims the *latest* breaks first and removes any that reach zero. Breaks in progress are never
  touched.
- **Net hours and minutes.** The clock-out time is derived from the clock-in time, plus the net time, plus breaks.
  A manual net-hours edit also clears the auto-clock-out flag, since a person has now vouched for the hours.

See [code/work_duration_excerpt.rb](code/work_duration_excerpt.rb).

## Scheduled jobs

| Job | Cron | Why |
|---|---|---|
| `CreateWorkdayJob` | `0 4 * * *` | Creates each tracked employee's workday before the first shift, so clock-ins only ever update an existing row |
| `ClockOutAllUsersJob` | `0 22 * * *` | Anyone who forgot to clock out is clocked out and flagged `auto_clocked_out`. The flag shows as a row highlight for the employee and supervisor to fix |

Both are idempotent: the unique `(user_id, date)` index makes creating a workday twice impossible, and
`clock_out!` does nothing for someone who isn't clocked in.

## Supervisor approval

The supervisor view is a pay-period grid: dates down the side, one column of editable cells per employee, filterable
by work category. It's rendered by the same [presenter DSL](../presenter-dsl/README.md) as everything else, from a
separate `:supervisor_hours_view` section.

- **Preloading only what's on screen.** Work durations are preloaded with a scope limited to the visible date range,
  using `ActiveRecord::Associations::Preloader`.
- **Approve a week in one request.** An "approve this week" row is inserted after each pay week by a presenter custom
  display option. It runs one `update_all` and returns a Turbo Stream that replaces every affected row.
- **One edit updates five regions of the page.** Editing a cell returns a single Turbo Stream response that replaces
  the table row, the employee's clock status, break status, net time today, and the supervisor grid row, so every view
  of that workday stays in sync without a reload.
- **Permission-aware strong params.** `supervisor_approved` is stripped from the permitted params unless the user has
  the hours-edit permission, so an employee can't approve their own hours, even with a hand-crafted request:

  ```ruby
  # only correctly privileged users can approve work hours
  def allowed_params
    current_user&.work_hours_edit_permission? ? super : super - [:supervisor_approved]
  end
  ```

- **Approved rows lock.** A presenter flag marks approved rows with `cell_options: { disabled: true }`, which disables
  their inline inputs.

## Code

| File | What to look at |
|---|---|
| [code/work_duration_excerpt.rb](code/work_duration_excerpt.rb) | The pipeline, clocking, break and net-time back-calculation, AM/PM correction |

The model has 58 tests ([testing](../testing/README.md)).
