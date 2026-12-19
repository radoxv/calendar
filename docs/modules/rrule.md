# Module `calendar.rrule`

Import: `import calendar.rrule`
Source: `rrule/rrule.v`
Error codes: `262200..262299` (propagating shared `calendar` codes `262001..262008` where applicable)
Runtime dependencies: `calendar`, `base.errors`, `base.clock`, `tasks.schedule`.

## Responsibility

Parses and evaluates a strict, fail-closed RFC 5545 monthly recurrence profile
bound to a SHA-256 verified `calendar.ZoneTable` over an explicit half-open
`Horizon` `[from_utc, until_utc)`, explicit `tasks.schedule.DstPolicy`, and
explicit-lifetime `ExDateSet` exclusions under both GC and `-gc none`.

Nonexistent calendar dates (such as February 31, April 31, or February 29 in a
non-leap year) are **silently ignored** per RFC 5545 Section 3.3.10 and are
never shifted forward onto another calendar date. DST local wall-time gaps and
fall-back ambiguities remain cleanly separated and are resolved solely by
`DstPolicy` over `calendar.ZoneTable`.

## Supported RFC 5545 Profile

Canonical uppercase `RECUR` value strings without an `RRULE:` property prefix
and without whitespace, control bytes, or non-ASCII characters (max length
`max_rule_len = 512` bytes):

- **`FREQ=MONTHLY`** (required).
- **`INTERVAL`** (optional, integer `>= 1` up to `max_i32`, default `1`).
- **`COUNT`** (optional, integer `>= 1` up to `max_i32`; conflicts with `UNTIL`).
- **`BYMONTHDAY`** (optional, comma-separated positive days `1..31`, optional
  leading `+`, normalized sorted and deduplicated via bitmask; omitted
  `BYMONTHDAY` defaults to `dtstart`'s local civil day-of-month).
- **`EXDATE`** (supplied via `ExDateSet`, supporting both `VALUE=DATE-TIME`
  exact UTC instants at 1-second resolution and `VALUE=DATE` Gregorian local
  civil dates).

Every syntactically valid unimplemented RFC 5545 part (`DAILY`, `WEEKLY`,
`YEARLY`, `HOURLY`, `MINUTELY`, `SECONDLY`, `UNTIL`, `BYDAY`, `WKST`,
`BYMONTH`, `BYYEARDAY`, `BYWEEKNO`, `BYHOUR`, `BYMINUTE`, `BYSECOND`,
`BYSETPOS`, and negative `BYMONTHDAY` `-1..-31`) fails closed with
`err_unsupported_part` (`.unsupported`). Value syntax and RFC 5545 numeric
ranges for those recognized parts are validated before classifying as
unsupported: malformed values (such as `BYMONTH=13`, `BYHOUR=24`, `WKST=XX`,
`BYDAY=BOGUS`, or `UNTIL=NOTADATE`), unknown keys, duplicate keys,
`COUNT`+`UNTIL` conflicts, malformed syntax, out-of-range integers, overflows,
whitespace, and NUL/control bytes fail closed with `err_invalid_rule`
(`.invalid_input`).

## Error Codes

| Constant | Code | `base.errors.Code` | Trigger |
|---|---|---|---|
| `err_invalid_rule` | `262201` | `.invalid_input` | Malformed RRULE syntax, missing/invalid `FREQ`, duplicate keys, unknown keys, malformed value for a recognized unimplemented RFC 5545 part, `COUNT`+`UNTIL` conflict, invalid/overflow `INTERVAL`/`COUNT`/`BYMONTHDAY`, control/NUL/whitespace bytes, or `.unset` `DstPolicy` |
| `err_unsupported_part` | `262202` | `.unsupported` | Valid unimplemented RFC 5545 part (`DAILY`/`WEEKLY`/`YEARLY`/`HOURLY`/`MINUTELY`/`SECONDLY`, `BYDAY`, `WKST`, `UNTIL`, `BYMONTH`, `BYYEARDAY`, `BYWEEKNO`, `BYHOUR`, `BYMINUTE`, `BYSECOND`, `BYSETPOS`, negative `BYMONTHDAY` `-1..-31`) |
| `err_uninitialized` | `262203` | `.invalid_input` | Operation on zero-value or destroyed `BoundRule` or `ExDateSet` |
| `err_invalid_input` | `262204` | `.invalid_input` | Invalid/unset `clock.Timestamp`, subsecond `dtstart` or `EXDATE` instant, `dtstart` local year outside `0000..9999`, or invalid `CivilDate` |
| `err_limit_exceeded` | `262205` | `.limit_exceeded` | Rule length `> max_rule_len`, EXDATE count `> max_exdates`, retained transitions `> h.max_transitions`, or `h.max_candidates` search budget exhausted before confirming the earliest occurrence |
| `err_exhausted` | `262206` | `.not_found` | Recurrence series reached `COUNT` (including when remaining counted occurrences were excluded by `EXDATE`) or exhausted Gregorian year `9999` |
| `err_policy_mismatch` | `262207` | `.invalid_input` | `schedule.DstPolicy.fixed_offset` supplied for a horizon containing active DST transitions |

Propagated from root `calendar` without re-coding:
- `calendar.err_invalid_zone` (`262001`): active offset outside RFC 3339 `-1439..+1439` minutes.
- `calendar.err_zone_expired` (`262002`): `dtstart` or `after` outside `[from_utc, until_utc)`, computed candidate `>= until_utc` (including `cand_utc == until_utc`), or no occurrence inside `[from_utc, until_utc)`.
- `calendar.err_invalid_horizon` (`262003`): `from_utc >= until_utc`, `max_transitions <= 0`, `max_candidates <= 0`, or horizon outside `[zone.from_utc, zone.until_utc]`.
- `calendar.err_uninitialized` (`262007`): uninitialized `ZoneTable` passed to `compile` or `compile_with_exdates`.
- `calendar.err_non_minute_offset` (`262008`): initial or active transition offset in horizon not divisible by 60 seconds.

## Public API

```v
pub const max_rule_len = 512
pub const max_exdates = 65536

pub enum Frequency {
	unset
	monthly
}

pub struct CivilDate {
pub:
	year  int
	month int
	day   int
}

pub struct Rule { ... } // pure value type (0 heap allocs); zero value has frequency() == .unset

pub struct Horizon {
pub:
	from_utc        i64
	until_utc       i64
	max_transitions int // >= 1
	max_candidates  int // >= 1
}

pub struct ExDateSet { ... } // single-owner opaque handle; call destroy() idempotently
pub struct BoundRule { ... } // owns copied transitions & EXDATEs; independent of ZoneTable/ExDateSet
```

- `parse(expr string) !Rule`
- `(r Rule) is_valid() bool` / `frequency() Frequency` / `interval() int` / `has_count() bool` / `count() int` / `has_bymonthday() bool` / `matches_monthday(day int) bool` / `bymonthday_count() int` / `bymonthdays() []int` (caller owns returned `[]int`)
- `is_valid_civil_date(d CivilDate) bool` / `parse_civil_date(text string) !CivilDate`
- `new_exdate_set(instants []clock.Timestamp, civil_dates []CivilDate) !ExDateSet`
- `(e &ExDateSet) is_initialized() bool` / `instant_count() int` / `civil_date_count() int` / `len() int` / `contains_instant(t clock.Timestamp) bool` / `contains_civil_date(d CivilDate) bool` / `(mut e ExDateSet) destroy()`
- `compile(expr string, dtstart clock.Timestamp, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundRule`
- `compile_with_exdates(expr string, dtstart clock.Timestamp, exdates &ExDateSet, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundRule`
- `(r &BoundRule) is_initialized() bool` / `rule() Rule` / `dtstart() clock.Timestamp` / `horizon() Horizon` / `policy() schedule.DstPolicy`
- `(r &BoundRule) first() !clock.Timestamp` / `(r &BoundRule) next_after(after clock.Timestamp) !clock.Timestamp`
- `(mut r BoundRule) destroy()` (idempotent)

## Hard Invariants

1. **RFC 5545 nonexistent-date skipping vs DST policy separation:**
   Nonexistent calendar dates (`Feb 31`, `Apr 31`, non-leap `Feb 29`) are
   ignored and never counted toward `COUNT`. For example, `FREQ=MONTHLY;BYMONTHDAY=31`
   starting `2026-01-31T09:00:00+01:00` in `Europe/Rome` advances directly to
   `2026-03-31T09:00:00+02:00` (preserving local wall time across the March 29
   DST spring-forward) and then `2026-05-31T09:00:00+02:00`. Nonexistent local
   DST wall times (e.g. `Europe/Rome` `2026-03-29 02:30` or `Australia/Lord_Howe`
   `2026-10-04 02:15`) are handled strictly by `DstPolicy`: skipped (and not
   counted toward `COUNT`) under `.skip_nonexistent_and_first_ambiguous`, or
   shifted forward by the transition delta under `.shift_forward_and_first_ambiguous`.
2. **RFC 5545 Section 3.8.5.3 `DTSTART`, `COUNT`, deduplication, & `EXDATE` semantics:**
   - **Synchronized and ambiguous `DTSTART`:** When `BYMONTHDAY` is omitted (or
     contains `dtstart`'s local civil day), `dtstart` itself is preserved with
     its exact verified UTC instant and active zone offset — including when
     `dtstart` falls in the second occurrence of a fall-back ambiguous local
     hour. When `BYMONTHDAY` is specified and does not contain `dtstart`'s local
     civil day (unsynchronized `DTSTART`), occurrences are generated strictly
     from `BYMONTHDAY` candidates at or after `dtstart`'s local civil time
     (`dtstart` is neither injected nor counted).
   - **Distinct UTC instants & `COUNT`:** Nominal civil candidates strictly
     preceding `dtstart`'s local civil time are never resolved or counted; an
     ambiguous fall-back candidate whose earliest in-coverage UTC mapping
     precedes `dtstart` is skipped rather than resolved to its second occurrence.
     In-coverage resolved occurrences whose local civil year falls outside
     Gregorian `0000..9999` (e.g. a `9999-12-31` spring-forward shifting into
     local year `10000`) are skipped so every emitted timestamp is RFC
     3339-formattable and `CivilDate`-representable; out-of-coverage resolutions
     at or past `zone.until_utc()` fail closed with `calendar.err_zone_expired`
     instead of using extrapolated offsets to release `COUNT` positions. Distinct
     consecutive civil days that resolve to the exact same UTC instant under a
     24-hour spring-forward jump (such as `Pacific/Apia` `2011-12-30`) are
     deduplicated before `COUNT` accounting.
   - **`EXDATE` set-difference:** `COUNT` limits the distinct occurrences
     generated by the `RRULE` itself (excluding ignored nonexistent dates and
     skipped DST gaps). `EXDATE` exclusions are subtracted from that generated
     set and do not extend `COUNT` to later months. `VALUE=DATE-TIME` entries
     match exact resolved UTC instants; `VALUE=DATE` civil entries match the
     occurrence's **resolved** local civil date in `ZoneTable` (so excluding the
     local date of any emitted timestamp always excludes that timestamp,
     including across midnight-crossing DST shifts).
3. **Owned transition and EXDATE snapshots:**
   `compile` / `compile_with_exdates` retain the horizon transition slice plus
   bounded predecessor and successor boundary context for both DST policies
   (`.shift_forward_and_first_ambiguous` and
   `.skip_nonexistent_and_first_ambiguous`, counted against `h.max_transitions`)
   and copy sorted, deduplicated `EXDATE` entries into `BoundRule`. Destroying
   `ZoneTable` or `ExDateSet` afterward leaves `BoundRule` completely valid.
4. **Strict `max_candidates` bounding without provisional-best leaks:**
   Every `(month, day)` candidate probe at or after `dtstart`'s local civil time
   (including nonexistent calendar dates) consumes one unit of
   `h.max_candidates`. For rules without `COUNT`, `next_after` fast-forwards in
   `O(1)` to the earliest candidate month reachable from `after`. For
   `COUNT`-bounded rules, stateless `next_after` walks from `dtstart` to
   preserve exact `COUNT` accounting on an immutable, concurrent-safe
   `BoundRule`, so callers iterating a `COUNT` series must size
   `h.max_candidates` to cover all `(month, day)` probes from `dtstart` through
   the queried occurrence. Out-of-horizon candidates (`cand_utc >= until_utc`)
   are never admitted as provisional bests; under extreme offset jumps where a
   later calendar day could resolve to an earlier UTC instant, `BoundRule` holds
   a confirmation window `local_sec >= best_utc + max_off_sec` and fails closed
   with `err_limit_exceeded` if `h.max_candidates` is exhausted before
   confirmation.
5. **Half-open horizon enforcement:**
   `dtstart`, `after`, and every emitted occurrence must satisfy
   `from_utc <= t < until_utc`. Any boundary violation, candidate with
   `cand_utc >= until_utc` (including `cand_utc == until_utc`), or terminal
   `COUNT` occurrence landing at or past `until_utc` (even if also present in
   `EXDATE`) fails closed with `calendar.err_zone_expired` (`262002`).

## `COUNT` Sizing & Measured Enumeration Cost

Because `BoundRule` is immutable and concurrent-safe without mutable cursor
state, `next_after(after)` on a `COUNT`-bounded rule restarts candidate
accounting from `dtstart` so exact `COUNT` limits (excluding nonexistent
calendar dates and skipped DST gaps, before `EXDATE` subtraction) are preserved
under arbitrary callers.

### Sizing `Horizon.max_candidates` for `COUNT` rules

Every `(month, day)` candidate probe at or after `dtstart`'s local civil time
(including nonexistent dates such as Feb 31) consumes one unit of
`max_candidates`. For a monthly rule with interval `I` and `D` active days in
`BYMONTHDAY` (where `D = 1` when omitted), enumerating up to the `k`-th
occurrence after `M` elapsed months from `dtstart` requires:

```text
max_candidates >= (M / I + 1) * D + 2
```

Notice that for long-lived `COUNT` series, the probe count grows linearly with
elapsed months from `dtstart`. Size `max_candidates` for the full intended
lifetime of the rule (not just a single step) to avoid late `err_limit_exceeded`
(`262205`) rejections as the series ages. For unbounded rules (no `COUNT`),
`next_after` jumps directly to the candidate month in `O(1)` and requires only
a small constant budget.

### Measured enumeration cost (`-prod -gc none -cc gcc`)

Full enumeration from `first()` through `err_exhausted` on `UTC` (`fixed_offset`,
`2000-01-31T09:00:00Z`, 1,600-year horizon, Linux x86_64, V 0.5.3):

| Rule | Occurrences (`N`) | Horizon span | Total time | Avg / step | Notes |
|---|---:|---|---:|---:|---|
| `FREQ=MONTHLY;BYMONTHDAY=15;COUNT=100` | 100 | 8.3 years | 0.453 ms | 4.53 µs | Negligible for typical civil schedules |
| `FREQ=MONTHLY;BYMONTHDAY=15;COUNT=1000` | 1,000 | 83.3 years | 58.37 ms | 58.37 µs | Quadratic rescan from `dtstart` |
| `FREQ=MONTHLY;BYMONTHDAY=31;COUNT=1000` | 1,000 | ~143 years | 65.11 ms | 65.11 µs | Skips nonexistent 31st dates |
| `FREQ=MONTHLY;BYMONTHDAY=15;COUNT=10000` | 10,000 | 833.3 years | 5,029.2 ms | 502.9 µs | Exceeds realistic civil DST tables |
| `FREQ=MONTHLY;BYMONTHDAY=15` (no `COUNT`) | 1,203 | 100 years | 0.358 ms | 0.30 µs | `O(1)` jump per step |

A stateful cursor API remains intentionally deferred until a real consumer
needs multi-thousand-occurrence `COUNT` enumeration inside a verified civil
horizon.
