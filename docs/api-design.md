# API Design — `radoxv/calendar`

`radoxv/calendar` follows the `radoxv` explicit-lifetime, fail-closed,
mechanism-separated-from-policy API conventions.

## Design Principles

1. **Fail-closed zero values & explicit configuration:**
   - Zero-value `ZoneTable{}`, `BoundSchedule{}`, `Rule{}`, `ExDateSet{}`, and
     `BoundRule{}` reject every operation with `err_uninitialized` (or report
     `is_valid() == false` for pure value `Rule{}`).
   - `Horizon` requires explicit `from_utc < until_utc`, `max_transitions >= 1`,
     and `max_candidates >= 1`; zero or negative bounds fail closed.
   - `tasks.schedule.DstPolicy.unset` is always rejected; `.fixed_offset` is
     rejected whenever active transitions exist inside `[h.from_utc, h.until_utc)`.
   - `open_zone_table` requires an explicit 32-byte `expected_digest` and an
     explicit `max_transitions >= 0` cap; no hidden digest bypass or default cap
     exists.
   - `calendar.rrule.parse` fails closed on unimplemented RFC 5545 parts
     (`err_unsupported_part`) and malformed/conflicting inputs
     (`err_invalid_rule`), while keeping RFC 5545 nonexistent-date skipping
     cleanly separated from `DstPolicy` wall-time gap handling.
2. **Half-open horizons `[from_utc, until_utc)`:**
   - Every validity interval is strictly half-open: `from_utc` is inclusive,
     `until_utc` is exclusive.
   - `ZoneTable.offset_at_utc`, `BoundSchedule.next_after`, `BoundRule.first`,
     and `BoundRule.next_after` reject `t < from_utc` and `t >= until_utc`
     (including any computed next occurrence with `cand_utc == until_utc`) with
     `calendar.err_zone_expired` (`262002`).
3. **Explicit precision boundary (seconds vs minutes):**
   - `ZoneTable` stores and queries exact signed second offsets in
     `[-86400, +86400]` (preserving historical Local Mean Time tables).
   - Civil timestamp conversion (`ZoneTable.in_zone`), civil cron compilation
     (`calendar.cron.compile`), and civil recurrence compilation
     (`calendar.rrule.compile` / `compile_with_exdates`) explicitly reject any
     active offset not divisible by 60 seconds with
     `calendar.err_non_minute_offset` (`262008`) instead of silently truncating
     seconds.
4. **Stable allocated error codes (`262000..263999`):**
   - Root `calendar`: `262001..262010`
   - Submodule `calendar.cron`: `262101..262106` (propagating shared
     `calendar.err_zone_expired`, `calendar.err_invalid_horizon`,
     `calendar.err_uninitialized`, `calendar.err_non_minute_offset`, and
     `calendar.err_invalid_zone` directly without duplicating codes).
   - Submodule `calendar.rrule`: `262201..262207` (likewise propagating shared
     `calendar` error codes directly without re-coding).
   - Callers must branch on numeric codes (`errors.code_of(err)`) or semantic
     categories (`errors.category_of(err)`), never on diagnostic text.
5. **Mechanism separated from policy in offline tooling:**
   - `tools/compile_zone.py` accepts every input (`--tzif`, `--zone`,
     `--release`, `--from-utc`, `--until-utc`, `--out`) explicitly via CLI flags
     with zero embedded timezone paths or horizon defaults.
