# AGENTS.md — radoxv/calendar

V 0.5.3 explicit-lifetime civil timezone and bounded calendar scheduling
library (pin: `tools/v-commit`). Supports default GC and `-gc none`.
`calendar.v`, `zone.v`, and `format.v` form the root module `calendar`;
`cron/cron.v` is the `calendar.cron` submodule; `rrule/rrule.v` is the
`calendar.rrule` submodule; `tools/compile_zone.py` is the offline RFC 8536
TZif v2/v3/v4 compiler.

## Read by task

- **Orient:** start with `README.md`, the target module, and nearby tests. Do
  not bulk-read `docs/` or all contracts.
- **Public API:** read `docs/api-design.md` and `docs/modules/<module>.md`.
- **Ownership & `-gc none`:** read `docs/ownership-lifetime.md`.
- **Covered behaviour:** read only the affected `.drift/contracts/calendar-*.toml`
  (`calendar-core.toml` for root, `calendar-cron.toml` for `calendar.cron`,
  `calendar-rrule.toml` for `calendar.rrule`) and `docs/contract.md`.
- **V compiler or `vlib` bugs:** follow the
  [upstream V guide](https://github.com/radoxv/.github/blob/main/docs/upstream-v.md).

## Hard invariants

- **Strict acyclic DAG:** root `calendar` imports ONLY `base.errors`,
  `base.clock`, and `kernels.bytes` (zero dependency on `tasks` or `vlib`
  runtime). Submodules `calendar.cron` and `calendar.rrule` import ONLY
  `calendar`, `base.errors`, `base.clock`, and `tasks.schedule` (and never
  import each other). `drift_v` is strictly forbidden in production. Run
  `make check-imports`.
- **Error-code range:** all local error codes live exclusively inside
  `262000..263999` (`calendar`: `262001..262010`; `calendar.cron`:
  `262101..262106`; `calendar.rrule`: `262201..262207`) with zero overlap.
- **Fail-closed integrity & horizons:** verify the 32-byte SHA-256 digest via
  `kernels.bytes.sha256` before decoding `RTZ1` payloads; enforce half-open
  `[from_utc, until_utc)` bounds everywhere (`t < from_utc` or `t >= until_utc`
  returns `err_zone_expired`); reject `.unset` `DstPolicy`, `.fixed_offset`
  when active transitions exist in horizon, non-minute offsets
  (`err_non_minute_offset`), and unbounded cron/rrule searches (`max_candidates`).
- **Offline TZif only & `-gc none` safety:** production V code never consults
  `/usr/share/zoneinfo` or OS timezone environment variables. Keep `ZoneTable`,
  `BoundSchedule`, `ExDateSet`, and `BoundRule` backed by single-owner opaque
  `&*State` handles with idempotent `destroy()` to avoid V 0.5.3 `memdup`
  receiver promotion (`vlang/v#33697`). Release `IError` via
  `errors.destroy_error(err)` and avoid narrow `!i32` unwraps beside `defer`
  (`vlang/v#33658`). Set `V_C_ERROR_BUG_REPORT_DISABLED=1`.
- **Evidence integrity:** never weaken checks or oracles, preserve negative
  cases, never fabricate or replay proof, never edit trust roots or workflows
  without explicit owner approval, and never run `drift approve` on the owner's
  behalf.
- **Changelog & review:** update `CHANGELOG.md` under `## [Unreleased]` for
  code, build, and contract PRs (or apply `skip-changelog`). On green code PRs,
  consider [Countergreen](https://github.com/rad-ox/countergreen) before merge.
  Use [Assertide](https://github.com/rad-ox/assertide) to check scoped claims
  against their evidence.

## Verify

- Targeted: `make check-imports`, `make check-docs`, `make ext-probe`,
  `make fmt`, `make vet`, `make test`, `make test-tools`, `make lsan`,
  `make lint`.
- Full: `make check` adds `drift-check`, `drift-gate` with fresh mutants, and
  `bridge-provenance`.
