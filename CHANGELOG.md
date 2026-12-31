# Changelog

User-visible changes, newest release first.

## [Unreleased]

- Add a fail-closed Linux CI gate requiring 85% line coverage per instrumented library source file.

- **Tooling:** enable all 96 `gc-none-v053` lint rules, pin DRIFT CLI `0.19.0`, and update shared CI and release workflows to `v1.0.11`, using the shared vlint pin.


- **Tooling (`vlint.toml`):** enable `vlint 0.3.6` rules `mem-spawn-stack-addr-leak = "error"` (`vlang/v#35004`) and `mem-uninit-voidptr-hazard = "warn"` (76/76 rules).
- **CI & Concurrency (`calendar_test.v`, `Makefile`, `.github/workflows/ci.yml`, `docs/testing.md`, `README.md`):** add multi-threaded `spawn` ThreadSanitizer tests under `-gc none`, add `make tsan` and `make check-ci`, and enable `run_tsan: true` in CI.
## 0.2.0

### Added

- `calendar.rrule` (`rrule/rrule.v`, error codes `262201..262207`): strict, fail-closed RFC 5545 monthly recurrence rule parser (`FREQ=MONTHLY`, `INTERVAL`, `COUNT`, `BYMONTHDAY`), validated `CivilDate` and single-owner `-gc none` `ExDateSet` (`VALUE=DATE-TIME` instants and `VALUE=DATE` civil dates), and horizon-bounded `BoundRule` (`compile`, `compile_with_exdates`, `first`, `next_after`, idempotent `destroy`) bound to `calendar.ZoneTable` and explicit `tasks.schedule.DstPolicy`. Silently ignores nonexistent calendar dates per RFC 5545 Section 3.3.10 (verified on `31 Jan -> 31 Mar -> 31 May` across `Europe/Rome` DST, leap vs non-leap `BYMONTHDAY=29`, and century `2100`), keeps cron shift-forward policy cleanly separated from calendar nonexistence, enforces `[from_utc, until_utc)` and `max_candidates` without returning unconfirmed provisional matches, and ships full unit/law suites plus `.drift/contracts/calendar-rrule.toml` (12 cases, 68 mutants killed, owner-approved).
- Documentation, example, and packaging coverage for `calendar.rrule` (`docs/modules/rrule.md`, `examples/basic/main.v`, `tools/check_imports.py`, `Makefile` `ext-probe` / `fmt` / `vet`, and `v.mod` / `calendar.v` prepared for `0.2.0`).

### Changed

- Tooling pins updated: `tools/drift/cli-version` bumped from `0.15.0` to `0.16.2`; `vlint.toml` updated to 74 active rules (`build-prod-lto-perf = "warn"`, `mem-unsafe-mut-alias-hazard = "error"`, plus `rrule/**/*.v` path coverage).

## 0.1.1
### Fixed

- `calendar.cron`: `compile` now computes exact reachable local-time lower bounds across the full `max_offset_span_sec` predecessor lookback (without breaking early on intermediate non-straddling transitions or spuriously retaining distant predecessors) and retains bounded successor transitions past `until_utc` (counted toward `h.max_transitions`) for `.shift_forward_and_first_ambiguous` so shortening a horizon cannot emit phantom gap-shifted runs; `first_divergence` now compiles both editions before testing `after` against `[from_utc, until_utc)` so error precedence matches `compile`.
- `tools/compile_zone.py`: replaced flat yearly POSIX TZ event sorting with horizon-independent 14-prototype Gregorian hemisphere classification and merged interval schedules (handling overlapping/touching v3 permanent-DST/permanent-STD rules and failing closed on crossing-order rules); rejected `-00` unspecified local time strictly by designation across both TZif types and POSIX footers without fabricating a transition when `from_utc` begins right after `-00`; verified footer `isdst` consistency against the final explicit transition; enforced v2 unsigned transition times, ASCII-only POSIX parsing, and `CompileError` wrapping across encoding, decoding, and `--verify-zoneinfo`; fixed `MIN_POSIX_RULE_YEAR` (`-9999`) boundary lookup, exact 1000-year expansion limit, and RTZ1 `u32` transition-count guard.

## 0.1.0

Initial open-source release under the MIT License.

- `calendar` (root module): SHA-256 verified immutable `ZoneTable` over explicit half-open `[from_utc, until_utc)` UTC horizons, `ZoneTransition` chain validation (strictly sorted, continuous offsets, non-zero jump, bounded within `[-86400, +86400]`), deterministic canonical `RTZ1` binary codec (`encode` / `open_zone_table`) using zero-allocation `kernels.bytes.sha256`, `O(log T)` binary-search `offset_at_utc`, `offset_at`, `in_zone` (rejecting non-minute offsets), and `digest_hex` / `parse_digest_hex`.
- `calendar.cron`: explicit `Horizon` (`from_utc`, `until_utc`, `max_transitions`, `max_candidates`), owned `BoundSchedule` (`compile`, `next_after`, idempotent `destroy`), fail-closed validation of `.unset` policies, `.fixed_offset` with active transitions, excess transitions, non-minute offsets, and half-open `[from_utc, until_utc)` boundaries, bounded day-probe and minute-candidate search delegating to `tasks.schedule.Schedule.next_after_bounded`, and two-edition `first_divergence` reporting (`.agreed`, `.horizon_exhausted`, `.diverged`).
- `tools/compile_zone.py`: stdlib-only, mechanism-only offline RFC 8536 TZif v2/v3/v4 compiler with full POSIX TZ footer expansion (Northern/Southern hemisphere, 30/45-minute offsets, negative DST, permanent DST v3 rules) and `--verify-zoneinfo` cross-checking `from_utc`, `until_utc - 1`, every transition `t - 1` and `t`, and interval midpoints against Python `zoneinfo.ZoneInfo`.
- Verification & governance: strict acyclic DAG enforced by `tools/check_imports.py`, dual GC / `-gc none` (`make lsan` 0 leaks, `vlint` schema v2 with 0 errors/warnings), isolated external `VMODULES` `make ext-probe`, Windows `-check` portability, and 2 DRIFT behaviour contracts (22 cases, 104 contract mutants).
- Scope note: `calendar.rrule` (RFC 5545 recurrence rules, including monthly `31 Jan -> 31 Mar` handling) is explicitly scheduled for `v0.2.0`.
