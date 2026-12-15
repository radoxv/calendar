# Architecture & Import DAG — `radoxv/calendar`

`radoxv/calendar` separates offline timezone compilation, immutable runtime
timezone lookup, and horizon-bounded civil cron evaluation into three cleanly
isolated layers with zero reliance on ambient OS timezone state.

## Layer Overview

```text
  Offline (build/deploy time)           Runtime (V library, GC & -gc none)
  ---------------------------           ----------------------------------
  RFC 8536 TZif v2/v3/v4                radoxv/base (errors, clock)
           │                            radoxv/kernels (bytes.sha256)
           ▼                                       │
  tools/compile_zone.py                            ▼
  (--verify-zoneinfo) ──► RTZ1 bytes ──► calendar (root: ZoneTable, RTZ1 codec)
                          + SHA-256                │
                                                   │   radoxv/tasks (schedule)
                                                   ▼          │
                                             calendar.cron ◄──┘
                                      (Horizon, BoundSchedule, first_divergence)
```

## Strict Acyclic Import DAG

Enforced automatically by `python3 tools/check_imports.py` (`make check-imports`):

| Production module | Source files | Allowed imports | Forbidden |
|---|---|---|---|
| `calendar` | `calendar.v`, `zone.v`, `format.v` | `base.errors`, `base.clock`, `kernels.bytes` | `tasks`, `memory`, `collections`, `drift_v`, ambient OS/filesystem `vlib` |
| `calendar.cron` | `cron/cron.v` | `calendar`, `base.errors`, `base.clock`, `tasks.schedule` | `drift_v`, `codec`, `flow`, `storage`, `wire`, `security`, ambient OS `vlib` |

Key architectural properties:

1. **Zero `tasks` dependency in root `calendar`:** consumers that only need
   verified timezone offset resolution (`ZoneTable`) do not pull in concurrency,
   timers, or cron evaluation.
2. **Zero runtime filesystem/env access:** compiled `RTZ1` payloads carry exact
   zone metadata, horizon bounds `[from_utc, until_utc)`, and validated
   transitions; `open_zone_table` verifies the full 32-byte SHA-256 digest using
   `kernels.bytes.sha256` before accepting any field.
3. **Self-contained `BoundSchedule`:** `calendar.cron.compile` slices and
   validates the active transitions for `[h.from_utc, h.until_utc)` (including
   any single transition immediately straddling `h.from_utc`) and copies them
   into `tasks.schedule.Schedule`. Destroying the source `ZoneTable` afterward
   leaves `BoundSchedule` completely valid.
4. **Deferred surface (`v0.2.0`):** RFC 5545 recurrence rules (`calendar.rrule`)
   are intentionally excluded from `v0.1.0` so the timezone and cron foundations
   freeze cleanly first.
