# Architecture & Import DAG — `radoxv/calendar`

`radoxv/calendar` separates offline timezone compilation, immutable runtime
timezone lookup, and horizon-bounded civil scheduling (`calendar.cron` and
`calendar.rrule`) into cleanly isolated layers with zero reliance on ambient OS
timezone state.

## Layer Overview

```text
  Offline (build/deploy time)           Runtime (V library, GC & -gc none)
  ---------------------------           ----------------------------------
  RFC 8536 TZif v2/v3/v4                radoxv/base (errors, clock)
           │                            radoxv/kernels (bytes.sha256)
           ▼                                       │
  tools/compile_zone.py                            ▼
  (--verify-zoneinfo) ──► RTZ1 bytes ──► calendar (root: ZoneTable, RTZ1 codec)
                          + SHA-256            │            │
                                               │            │  radoxv/tasks (schedule)
                                               ▼            ▼            │
                                        calendar.cron   calendar.rrule ◄─┘
                                     (BoundSchedule,   (Rule, ExDateSet,
                                      first_divergence)  BoundRule)
```

## Strict Acyclic Import DAG

Enforced automatically by `python3 tools/check_imports.py` (`make check-imports`):

| Production module | Source files | Allowed imports | Forbidden |
|---|---|---|---|
| `calendar` | `calendar.v`, `zone.v`, `format.v` | `base.errors`, `base.clock`, `kernels.bytes` | `tasks`, `memory`, `collections`, `drift_v`, ambient OS/filesystem `vlib` |
| `calendar.cron` | `cron/cron.v` | `calendar`, `base.errors`, `base.clock`, `tasks.schedule` | `calendar.rrule`, `drift_v`, `codec`, `flow`, `storage`, `wire`, `security`, ambient OS `vlib` |
| `calendar.rrule` | `rrule/rrule.v` | `calendar`, `base.errors`, `base.clock`, `tasks.schedule` | `calendar.cron`, `drift_v`, `codec`, `flow`, `storage`, `wire`, `security`, ambient OS `vlib` |

Key architectural properties:

1. **Zero `tasks` dependency in root `calendar`:** consumers that only need
   verified timezone offset resolution (`ZoneTable`) do not pull in concurrency,
   timers, or cron/recurrence evaluation.
2. **Zero runtime filesystem/env access:** compiled `RTZ1` payloads carry exact
   zone metadata, horizon bounds `[from_utc, until_utc)`, and validated
   transitions; `open_zone_table` verifies the full 32-byte SHA-256 digest using
   `kernels.bytes.sha256` before accepting any field.
3. **Self-contained schedules & rules:** both `calendar.cron.compile` and
   `calendar.rrule.compile` / `compile_with_exdates` copy validated horizon
   transitions (and sorted `EXDATE` sets for `BoundRule`) into single-owner
   handles. Destroying the source `ZoneTable` or `ExDateSet` afterward leaves
   `BoundSchedule` and `BoundRule` completely valid.
4. **Decoupled cron vs RFC 5545 semantics:** `calendar.cron` and
   `calendar.rrule` are independent siblings on `calendar` + `tasks.schedule`
   so RFC 5545 nonexistent-date skipping stays cleanly separated from cron
   evaluation while sharing the exact same `DstPolicy` enum.
