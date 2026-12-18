# Behaviour Contracts (DRIFT) — `radoxv/calendar`

DRIFT schema 0.3 is the authoritative behaviour contract layer for
`radoxv/calendar`. Configuration lives in `.drift/config.toml`, the typed domain
profile in `.drift/profiles/calendar-api@1.toml`, and 3 per-surface contracts in
`.drift/contracts/calendar-*.toml`. README and `docs/` explain design intent;
owner-approved DRIFT contracts define verified behaviour.

## Contract Inventory

| Contract ID | Surface | `bind.code` scope | Cases |
|---|---|---|---|
| `calendar-core` | `calendar` | `calendar.v`, `zone.v`, `format.v`, `calendar_test.v`, `calendar_laws_test.v` | 10 |
| `calendar-cron` | `calendar.cron` | `cron/**` | 12 |
| `calendar-rrule` | `calendar.rrule` | `rrule/**` | 12 |

Code ownership globs are strictly disjoint across the three contracts (3
contracts / 34 cases total).

## Assurance Rules

- **No self-approval:** `.drift/config.toml` and `.drift/contracts/calendar-*.toml`
  are drafted without `[approval]` blocks; only the repository owner runs
  `drift approve`.
- **Real SUT execution:** Every driver in `tools/drift/tests/calendar_*_drift_test.v`
  imports the real production modules (`import calendar`, `import calendar.cron`),
  executes real operations against fresh instances and canonical `RTZ1` vectors,
  and records observed outputs, numeric error codes, and `base.errors.Code`
  category names.
- **Scoped claims:** `verified` proves observed expectations against the
  configured profile and driver; `killed` proves contract-mutant sensitivity,
  not full implementation mutation coverage.
- **No DRIFT in production:** `drift_v` is strictly forbidden from production
  modules by `python3 tools/check_imports.py`.
