# Verification Strategy — `radoxv/calendar`

Verification separates native V unit and law suites, offline Python TZif
compiler tests, Linux `-gc none` ASan/LSan/UBSan checks, static semantic
linting, documentation and import DAG audits, isolated external consumer probes,
Windows compile checks, and owner-controlled DRIFT contract gates.

## Verification Gates

| Command | Scope | Pass criterion |
|---|---|---|
| `make check-imports` (`python3 tools/check_imports.py`) | Production `.v` files across `calendar`, `calendar.cron`, `calendar.rrule`, and `examples/` | 0 cycles, root `calendar` imports only `base.errors`/`base.clock`/`kernels.bytes`, `calendar.cron` and `calendar.rrule` add only `calendar`/`tasks.schedule`, 0 forbidden imports (`drift_v`, etc.) |
| `make check-docs` | Version parity, Markdown links, DRIFT counts, module docs, and README Quick Start | Documentation checks pass and Quick Start compiles under `-W -gc none -check` |
| `make ext-probe` | Isolated external `/tmp` consumer importing `calendar`, `calendar.cron`, and `calendar.rrule` | Compiles and **executes** cleanly under both default GC and `-gc none` + ASan/LSan/UBSan (`0` leaks) |
| `make fmt` | Root `*.v`, `cron/`, `rrule/`, `examples/` | 0 formatting diffs (`v fmt -verify`) |
| `make vet` | Root `*.v`, `cron/`, `rrule/`, `examples/` | 0 diagnostics (empty stdout/stderr) |
| `make test` (`python3 tools/test.py`) | Every `*_test.v` + `examples/**/main.v` (GC default) | All unit, boundary, negative, and law suites pass; example exits 0 |
| `make test-tools` | `tools/test_compile_zone.py` | Synthetic v2/v3 TZif fixtures (RFC 8536/9636 structural/footer/leap-second rejection + Gregorian arithmetic oracles) + system `/usr/share/zoneinfo` sampled `--verify-zoneinfo` cross-checks pass |
| `make lsan` | Every `*_test.v` and `examples/*/main.v` compiled under `-gc none` + GCC ASan/LSan/UBSan | **0 leaks** (`LSAN_OPTIONS=exitcode=23`), 0 ASan/UBSan/UAF/OOB findings |
| `make lint` | `vlint` schema v2 config and 74 semantic rules (`gc_none = true`, `v_version = "0.5.3"`) | 0 errors and **0 warnings** |
| `make drift-check` | `.drift/` config, profile, and 3 contracts | Schema/vocab/binding checks pass cleanly |
| `make drift-gate` | Local DRIFT pilot (`bridge-provenance` + `tools/drift/tests/` + fresh contract mutants) | All 34 cases `verified` and all contract mutants `killed` (green once owner-approved) |
| `make bridge-provenance` | `tools/drift/bridges/drift_v/PROVENANCE.sha256` | All vendored bridge SHA-256 digests match |

## Key Oracles & Test Categories

1. **Cross-language SHA-256 & `RTZ1` parity:** `calendar_test.v` embeds canonical
   `RTZ1` fixtures compiled offline by `tools/compile_zone.py --verify-zoneinfo`
   for `Europe/Rome` and `Australia/Lord_Howe` (2026), proving Python
   `hashlib.sha256` matches V `kernels.bytes.sha256` bit-for-bit without
   requiring `/usr/share/zoneinfo` at V test runtime (100% Windows portable).
2. **2026 civil DST acceptance oracles:**
   - `Europe/Rome` `2026-03-29 02:30` spring-forward gap (`03:30+02:00` = `01:30Z` under shift-forward; skipped under skip policy).
   - `Europe/Rome` `2026-10-25 02:30` fall-back ambiguous hour (`02:30+02:00` = `00:30Z` first occurrence; no duplicate `01:30Z` run).
   - `Australia/Lord_Howe` `2026-10-04 02:15` 30-minute spring-forward gap (`02:45+11:00` = `2026-10-03T15:45:00Z`).
3. **Fail-closed negative & boundary coverage:** zero values, corrupted/short
   digests, truncated/trailing/bad-magic/bad-version/non-zero-flag `RTZ1` bytes,
   excess transitions, unsorted/discontinuous/zero-delta/out-of-horizon
   transitions, non-minute offsets, `after < from_utc`, candidate `== until_utc`,
   negative Unix epochs, year `0000`, leap century `2096 -> 2104`, and
   `max_candidates = 1` interrupting both matching and impossible (`0 0 30 2 *`)
   cron expressions.
4. **Two-edition divergence:** `first_divergence` verified across 100
   occurrences for exact divergence index, agreement, horizon exhaustion, and
   asymmetric horizon expiration.
5. **Memory safety under `-gc none`:** explicit `vlang/v#33697` LSan probe on
   `ZoneTable` carrying `digest [32]u8` across Result returns, error paths,
   file-backed temp round-trip (`os.temp_dir()` + `${os.path_separator}`), and
   idempotent `destroy()`.

## ThreadSanitizer (`make tsan` / `make check-ci`)

- `make tsan` compiles and executes `calendar_test.v cron/cron_test.v rrule/rrule_test.v` under `-gc none -cc gcc -fsanitize=thread` (with `setarch "$(uname -m)" -R` and `TSAN_OPTIONS=halt_on_error=1:second_deadlock_stack=1`) exercising concurrent `spawn` workers with `0` data races.
- `make check-ci` runs `make check` followed by `make tsan` (matching Linux CI `run_tsan: true`).
