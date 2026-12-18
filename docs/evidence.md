# Evidence and Reproducibility — `radoxv/calendar`

`tools/drift/run-drift.sh` allocates a fresh `.drift-work/run.*` directory per
invocation after validating the owner-pinned DRIFT CLI digest and the vendored
V bridge (`tools/drift/bridges/drift_v/PROVENANCE.sha256`). Resolved views,
the mutant plan, proof shards, native output, toolchain/commit metadata, and
exit code remain isolated under that run directory on both success and failure.
Never mix shards across invocations.

For authenticated DRIFT CLI installation, verify the upstream release binary
independently, then write its SHA-256 hex digest to `tools/drift/cli.sha256`.
`tools/verify_drift.py` verifies the local executable against
`tools/drift/cli.sha256` and `tools/drift/cli-version` before running. Never
derive the trusted digest from an unverified download, and never commit private
signing keys.

`bash tools/drift/run-drift.sh pilot` runs the ordinary local gate.
`bash tools/drift/run-drift.sh release` requests the explicit upstream release
phase (`--phase release`). Neither establishes trusted CI provenance or
independent black-box acceptance by itself.

Local verification covers all three production modules and the offline TZif compiler:
- `make check-imports` (strict DAG: `calendar` -> `base` + `kernels`; `calendar.cron` and `calendar.rrule` -> + `tasks.schedule`)
- `make check-docs` (version parity, links, module doc coverage, Quick Start compile-check)
- `make ext-probe` (isolated external `VMODULES` consumer compile + execution under GC and `-gc none` + LSan)
- `make fmt`, `make vet`, `make test`, `make test-tools` (all V unit/law suites, example, and Python TZif compiler tests)
- `make lsan` (0 leaks under `-gc none` + GCC ASan/LSan/UBSan across all tests and examples)
- `make lint` (`vlint` schema v2 with 74 active semantic rules, `gc_none = true`, 0 errors and warnings)
- `make bridge-provenance`, `make drift-check`, and `make drift-gate` (3 contracts / 34 verified cases with fresh contract mutants, `3/3 green` once owner-approved).
