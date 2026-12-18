# Module `calendar.cron`

Import: `import calendar.cron`
Source: `cron/cron.v`
Error codes: `262100..262199` (propagating shared `calendar` codes `262001..262008` where applicable)
Runtime dependencies: `calendar`, `base.errors`, `base.clock`, `tasks.schedule`.

## Responsibility

Binds strict 5-field civil cron expressions (`tasks.schedule`) to a SHA-256
verified `calendar.ZoneTable` over an explicit half-open `Horizon`
`[from_utc, until_utc)` with fail-closed transition caps, bounded search
budgets, explicit `DstPolicy`, and two-edition `first_divergence` comparison.

> **RFC 5545 recurrences:** Monthly recurrence rules (`FREQ=MONTHLY`,
> `INTERVAL`, `COUNT`, `BYMONTHDAY`, `EXDATE`) live in the sibling submodule
> [`calendar.rrule`](rrule.md) so RFC 5545 nonexistent-date skipping stays
> cleanly separated from cron scheduling.

## Error Codes

| Constant | Code | `base.errors.Code` | Trigger |
|---|---|---|---|
| `err_invalid_schedule` | `262101` | `.invalid_input` | Malformed 5-field cron expression or `.unset` `DstPolicy` |
| `err_uninitialized` | `262102` | `.invalid_input` | `next_after` on zero-value or destroyed `BoundSchedule` |
| `err_invalid_input` | `262103` | `.invalid_input` | Invalid `base.clock.Timestamp` or `max_occurrences <= 0` in `first_divergence` |
| `err_limit_exceeded` | `262104` | `.limit_exceeded` | Retained transitions (in-horizon plus straddling boundary context) exceed `h.max_transitions`, or `h.max_candidates` search budget exhausted before confirming the earliest occurrence |
| `err_no_next_run` | `262105` | `.not_found` | No matching civil occurrence exists across the 400-year Gregorian range (reached when the horizon spans >= 400 years and `h.max_candidates` exceeds the 400-year day bound) |
| `err_policy_mismatch` | `262106` | `.invalid_input` | `schedule.DstPolicy.fixed_offset` supplied for a horizon that contains active DST transitions |

Propagated from root `calendar` without re-coding:
- `calendar.err_invalid_zone` (`262001`): active offset outside RFC 3339 `-1439..+1439` minutes.
- `calendar.err_zone_expired` (`262002`): `t < from_utc`, `t >= until_utc`, or computed candidate `>= until_utc` (including `cand_utc == until_utc`).
- `calendar.err_invalid_horizon` (`262003`): `from_utc >= until_utc`, `max_transitions <= 0`, `max_candidates <= 0`, or horizon outside `[zone.from_utc, zone.until_utc]`.
- `calendar.err_uninitialized` (`262007`): uninitialized `ZoneTable` passed to `compile` or `first_divergence`.
- `calendar.err_non_minute_offset` (`262008`): initial or active transition offset in horizon not divisible by 60 seconds.

## Public API

```v
pub struct Horizon {
pub:
	from_utc        i64
	until_utc       i64
	max_transitions int // >= 1
	max_candidates  int // >= 1
}

pub struct BoundSchedule { ... } // owns copied transitions; independent of source ZoneTable

pub enum DivergenceStatus {
	unset
	agreed
	horizon_exhausted
	diverged
}

pub struct DivergenceReport {
pub:
	status           DivergenceStatus
	checked_count    int
	divergence_index int // 0-based occurrence index when status == .diverged, else -1
	has_a            bool
	a_timestamp      clock.Timestamp
	has_b            bool
	b_timestamp      clock.Timestamp
	a_expired        bool
	b_expired        bool
}
```

- `compile(expr string, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundSchedule`
- `(s &BoundSchedule) next_after(t clock.Timestamp) !clock.Timestamp`
- `(s &BoundSchedule) is_initialized() bool` / `(s &BoundSchedule) horizon() Horizon` / `(s &BoundSchedule) policy() schedule.DstPolicy`
- `(mut s BoundSchedule) destroy()` (idempotent)
- `first_divergence(expr string, a &calendar.ZoneTable, b &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy, after clock.Timestamp, max_occurrences int) !DivergenceReport`

## Hard Invariants

1. **Owned transition snapshot:** `compile` extracts a contiguous transition
   slice covering `[h.from_utc, h.until_utc)` plus, for DST policies, bounded
   predecessor context (any preceding transitions within `max_offset_span_sec`
   and their intervening transitions needed to preserve continuous chains when
   a preceding offset jump or overlap straddles `h.from_utc`) and, for
   `.shift_forward_and_first_ambiguous`, bounded successor context at or after
   `h.until_utc` whose post-transition local window overlaps an in-horizon
   spring-forward gap. It enforces `retained_count <= h.max_transitions`,
   validates that every retained offset is divisible by 60 seconds and within
   `[-1439, +1439]` minutes, and copies them into `BoundSchedule`. Destroying
   `ZoneTable` afterward never leaves dangling borrows. Note that a `ZoneTable`
   carries no history outside its own `[zone.from_utc, zone.until_utc)` bounds,
   so callers compiling sub-horizons near a DST boundary should supply a
   `ZoneTable` with sufficient margin before `h.from_utc` and after
   `h.until_utc`.
2. **Strict single-search work bounding (`max_candidates`):** `next_after` makes
   a single delegated call to `tasks.schedule.Schedule.next_after_bounded` with
   `max_day_probes = min(horizon_day_cap, h.max_candidates)` and
   `max_candidates = h.max_candidates`, never exceeding the caller's work budget
   with hidden retries. Sparse schedules (for example an annual cron from
   January) must configure `h.max_candidates` at least as large as the civil-day
   gap to the next match (e.g. `>= 400` for a 1-year horizon). Impossible
   expressions like `0 0 30 2 *` with `max_candidates = 1` fail immediately with
   `err_limit_exceeded`. When `horizon_day_cap < h.max_candidates` and
   `h.max_candidates` strictly exceeds the proven upper bound on non-terminating
   minute evaluations (`2 * offset_span_min + total_gap_min + 2`), day-cap
   exhaustion is classified as `calendar.err_zone_expired`; otherwise budget
   exhaustion fails closed with `err_limit_exceeded`.
3. **Half-open horizon rejection:** Any query `t < from_utc` or `t >= until_utc`,
   as well as any computed occurrence with `cand_utc >= until_utc` (including
   exact equality `cand_utc == until_utc`), fails closed with
   `calendar.err_zone_expired` (`262002`).
4. **Two-edition diffing (`first_divergence`):** Advances both compiled
   schedules synchronously from `after` up to `max_occurrences`, reporting the
   exact 0-based `divergence_index` on the first instant mismatch, offset
   mismatch, or asymmetric horizon expiration, `.horizon_exhausted` when both
   editions agree until exhausting the horizon, or `.agreed` when all
   `max_occurrences` match.
