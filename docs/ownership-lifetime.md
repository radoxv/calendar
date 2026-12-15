# Ownership & Lifetime — `radoxv/calendar`

All modules support both V's default GC and manual memory management under
`-gc none`, verified with GCC ASan/LSan/UBSan (`make lsan`, `0` leaks) and
`vlint` (`gc_none = true`).

## Ownership Rules by Type

| Type | Ownership model | Teardown under `-gc none` | Concurrency |
|---|---|---|---|
| `calendar.ZoneTransition` | Plain value struct (`i64`, `i32`, `i32`) | None | Immutable value |
| `calendar.ZoneTable` | Single-owner opaque handle (`&ZoneTableState` owning `name`, `release`, `digest [32]u8`, `transitions []ZoneTransition`) | Call `z.destroy()` once (idempotent) | Safe for concurrent read-only queries until `destroy()` |
| `calendar.cron.Horizon` | Plain value struct | None | Immutable value |
| `calendar.cron.BoundSchedule` | Single-owner opaque handle (`&BoundScheduleState` owning `tasks.schedule.Schedule` copied at `compile()` time) | Call `s.destroy()` once (idempotent) | Safe for concurrent `next_after()` reads until `destroy()` |
| `calendar.cron.DivergenceReport` | Plain value struct (zero heap pointers) | None | Immutable value |

## Returned Buffers & Views

- **Borrowed views (do NOT free):** `ZoneTable.name()`, `ZoneTable.release()`.
  Valid only while the owning `ZoneTable` remains live (before `destroy()`).
- **Caller-owned allocations (MUST free under `-gc none`):**
  - `ZoneTable.encode() ![]u8`: caller owns the returned `[]u8` (`unsafe { blob.free() }`).
  - `calendar.digest_hex(d) string`: caller owns the returned 64-byte string
    (`unsafe { hex.free() }`).
  - Returned `IError` values: release via `errors.destroy_error(err)`.
- **Input slices:** `new_zone_table(..., transitions)` clones `transitions`;
  `open_zone_table(data, expected_digest, ...)` copies needed metadata and
  transitions; `cron.compile(..., zone, ...)` copies horizon transitions into
  `BoundSchedule`. Callers always retain ownership of input slices and may
  destroy `ZoneTable` immediately after `cron.compile` succeeds.

## V 0.5.3 `-gc none` Compiler Notes

- **Opaque `&*State` handles (`vlang/v#33697`):** `ZoneTable` (whose state
  contains `digest [32]u8`) and `BoundSchedule` wrap their fields in private
  `&ZoneTableState` / `&BoundScheduleState` pointers so V 0.5.3 does not
  heap-promote stack values via `memdup` when `&z` or `destroy()` is used.
- **Narrow Result unwraps beside `defer` (`vlang/v#33658`):** `offset_at_utc`
  and `offset_at` return `!i32`. Under V 0.5.3 `-gc none`, avoid unwrapping
  `!i32` with `!` or `or { ... return }` directly inside a function that also
  registers `defer { z.destroy() }`; isolate the unwrap in a small helper
  without `defer` when targeting strict LSan cleanliness.
- **Error rollback atomicity:** `open_zone_table` guards intermediate
  allocations with `mut ok := false; defer { if !ok { ... } }`, and
  `cron.compile` frees temporary `DstTransition` buffers on every error path.
