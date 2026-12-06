# ERD: Time tracking, users, and personalization

[Back to database design](../README.md)

Each employee has one work duration ("workday") per date, with breaks and an optional split of time across work
categories. Users also own their personalization: settings, saved filter presets per page, and dashboard widgets.

```mermaid
erDiagram
    USERS ||--o{ WORK_DURATIONS : "works"
    WORK_DURATIONS ||--o{ BREAKS : "has"
    WORK_DURATIONS ||--o{ WORK_DURATION_ALLOCATIONS : "split into"
    WORK_CATEGORIES ||--o{ WORK_DURATION_ALLOCATIONS : "categorizes"
    WORK_CATEGORIES |o--o{ USERS : "default for"
    USERS ||--|| USER_SETTINGS : "has"
    USERS ||--o{ FILTER_PRESETS : "saves"
    USERS ||--o{ DASHBOARD_WIDGETS : "arranges"

    USERS {
        bigint id PK
        string email UK
        boolean supervisor
        boolean admin
        boolean time_tracking_only
        int default_break_time
        bigint default_work_category_id FK
    }
    WORK_DURATIONS {
        bigint id PK
        bigint user_id FK "unique with date"
        date date
        string start_time "wall clock HH:MM"
        string end_time "wall clock HH:MM"
        int raw_duration_seconds
        int net_duration_seconds
        float paid_time_off_hours
        boolean auto_clocked_out
        boolean supervisor_approved
        boolean user_confirmed
    }
    BREAKS {
        bigint id PK
        bigint work_duration_id FK
        string start_time
        string end_time "null while on break"
        int duration_seconds
    }
    WORK_CATEGORIES {
        bigint id PK
        string value UK
    }
    WORK_DURATION_ALLOCATIONS {
        bigint id PK
        bigint work_duration_id FK "unique with work_category_id"
        bigint work_category_id FK
        int duration
    }
    USER_SETTINGS {
        bigint id PK
        bigint user_id FK "unique"
        int theme
        int rows_per_table
    }
    FILTER_PRESETS {
        bigint id PK
        bigint user_id FK
        string page_key "e.g. contacts#index"
        int position "unique per user and page"
        boolean applied_by_default "partial unique index"
        jsonb filter_params
        string sort
        string direction "CHECK asc or desc"
    }
    DASHBOARD_WIDGETS {
        bigint id PK
        bigint user_id FK
        string dashboard_key
        int position "unique per user and dashboard"
        string catalog_key
        jsonb config "validated by building the widget"
    }
```

## Why it's shaped this way

- **One workday per user per date**, enforced by a unique `(user_id, date)` index. A cron job creates each day's rows
  at 4 a.m., so there's never any doubt about which record a clock-in updates.
- **Times are wall-clock `HH:MM` strings**, because payroll cares about the time on the shop clock, not an instant in
  UTC. They're zero-padded, so they compare correctly as strings. Durations are stored in seconds and recomputed on
  every save ([time tracking](../../time-tracking/README.md)).
- **Exactly one starred preset per page**, via a partial unique index:
  `UNIQUE (user_id, page_key) WHERE applied_by_default`. A `CHECK` constraint keeps `direction` to `asc` or `desc`,
  since the value is later passed to `ORDER BY`.
- **Widget positions are unique per dashboard.** Reordering swaps two rows by parking one at position 0 first, so the
  unique index is never violated mid-swap.
