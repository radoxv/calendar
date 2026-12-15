# Changelog

User-visible changes, newest release first.

## [Unreleased]

## 0.1.0

Initial open-source release under the MIT License.

- `calendar` (root module): SHA-256 verified immutable `ZoneTable` over explicit half-open `[from_utc, until_utc)` UTC horizons, `ZoneTransition` chain validation (strictly sorted, continuous offsets, non-zero jump, bounded within `[-86400, +86400]`), deterministic canonical `RTZ1` binary codec (`encode` / `open_zone_table`) using zero-allocation `kernels.bytes.sha256`, `O(log T)` binary-search `offset_at_utc`, `offset_at`, `in_zone` (rejecting non-minute offsets), and `digest_hex` / `parse_digest_hex`.
- `calendar.cron`: explicit `Horizon` (`from_utc`, `until_utc`, `max_transitions`, `max_candidates`), owned `BoundSchedule` (`compile`, `next_after`, idempotent `destroy`), fail-closed validation of `.unset` policies, `.fixed_offset` with active transitions, excess transitions, non-minute offsets, and half-open `[from_utc, until_utc)` boundaries, bounded day-probe and minute-candidate search delegating to `tasks.schedule.Schedule.next_after_bounded`, and two-edition `first_divergence` reporting (`.agreed`, `.horizon_exhausted`, `.diverged`).
- `tools/compile_zone.py`: stdlib-only, mechanism-only offline RFC 8536 TZif v2/v3/v4 compiler with full POSIX TZ footer expansion (Northern/Southern hemisphere, 30/45-minute offsets, negative DST, permanent DST v3 rules) and `--verify-zoneinfo` cross-checking `from_utc`, `until_utc - 1`, every transition `t - 1` and `t`, and interval midpoints against Python `zoneinfo.ZoneInfo`.
- Verification & governance: strict acyclic DAG enforced by `tools/check_imports.py`, dual GC / `-gc none` (`make lsan` 0 leaks, `vlint` schema v2 with 0 errors/warnings), isolated external `VMODULES` `make ext-probe`, Windows `-check` portability, and 2 DRIFT behaviour contracts (22 cases, 104 contract mutants).
- Scope note: `calendar.rrule` (RFC 5545 recurrence rules, including monthly `31 Jan -> 31 Mar` handling) is explicitly scheduled for `v0.2.0`.
