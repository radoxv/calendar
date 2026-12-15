# Release Checklist — `radoxv/calendar`

1. Verify pinned V baseline (`.v-version` = `0.5.3`, `tools/v-commit`),
   pinned dependencies in `.github/workflows/ci.yml` (`radoxv/base@v0.2.4:base`,
   `radoxv/memory@v0.2.0:memory`, `radoxv/collections@v0.2.0:collections`,
   `radoxv/kernels@v0.3.1:kernels`, `radoxv/tasks@v0.2.0:tasks`),
   that shared CI resolves a compatible `vlint` release for schema v2 and
   verifies its archive checksum, and DRIFT pin (`tools/drift/cli-version` = `0.15.0`,
   `tools/drift/revision`).
2. Obtain owner approval on `.drift/config.toml` and both contracts in
   `.drift/contracts/calendar-*.toml` (`drift approve`). Run `make check` and
   confirm `make lsan` (0 leaks), `make lint` (0 errors/warnings),
   `make ext-probe` (0 leaks), `make test-tools` (100% pass), and
   `make drift-gate` (2/2 contracts verified, 0 survived mutants) all pass locally.
3. For release-phase DRIFT qualification, run
   `bash tools/drift/run-drift.sh release` with an owner-authenticated
   `tools/drift/cli.sha256` and verified `tools/drift/bridges/drift_v/PROVENANCE.sha256`.
4. Confirm GitHub Actions CI (`ci / ci-gate`) is green on both Linux and
   Windows (`run_windows: true`).
5. Harden repository controls:
   `tools/harden-github-repo.sh --repo radoxv/calendar --ci-check "ci / ci-gate" --topics "vlang,library,gc-none,calendar,timezone,tzif,cron,dst" --discussions`
6. Verify `v.mod` / `calendar.v` version parity (`0.1.0`) and `CHANGELOG.md`
   release entry. Never claim `calendar.rrule` availability in `v0.1.0`
   (`calendar.rrule` is deferred to `v0.2.0`).
7. Run `make package` and verify `.build/dist` contains only `SHA256SUMS` and
   `calendar-<version>.tar.gz` (0 `.drift/` entries, 0 `.sha256` sidecars),
   plus both inner and outer `SHA256SUMS` manifests, before creating the
   annotated tag `v<version>` and publishing the GitHub Release.
