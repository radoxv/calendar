## Summary & linked issue

<!-- Explain what changed and why. Link related issues (e.g. Fixes #123) and call out any intentional behaviour changes. -->

## Affected surface

- [ ] `calendar` (root module: `ZoneTable`, `ZoneTransition`, canonical `RTZ1` binary codec, SHA-256 verification, `O(log T)` `offset_at_utc`)
- [ ] `calendar.cron` (`Horizon`, `BoundSchedule`, `compile`, `next_after`, `first_divergence`)
- [ ] Offline TZif compiler (`tools/compile_zone.py`, `tools/test_compile_zone.py`)
- [ ] Build, Tools & CI (`Makefile`, `tools/`, `.github/`)
- [ ] DRIFT Contracts (`.drift/`, `tools/drift/tests/`)
- [ ] Documentation (`*.md`, `docs/`)

## Engineering & Compatibility Checklist

- [ ] Root `calendar` depends only on `base.errors`, `base.clock`, and `kernels.bytes`; `calendar.cron` adds only `calendar` and `tasks.schedule` (`make check-imports`).
- [ ] Public verbs, error codes (`262000..263999`), and ownership follow the [API design guidelines](https://github.com/radoxv/calendar/blob/main/docs/api-design.md).
- [ ] Fail-closed defaults (`.unset`, zero values), SHA-256 verification before decode, half-open `[from_utc, until_utc)` horizon bounds, non-minute offset rejection, and `max_candidates` search bounding preserved.
- [ ] Manual-memory safety under `-gc none` verified (`make lsan` passes with 0 leaks on Linux).
- [ ] `v fmt -verify`, `v vet`, and `vlint` produce no diagnostics.
- [ ] Docs and DRIFT contracts updated where behaviour changed (no weakened tests or unapproved contract edits).
- [ ] *(Recommended on green PRs)* Test-adequacy review considered with [Countergreen](https://github.com/rad-ox/countergreen) before merge.

Report suspected vulnerabilities privately per the [security policy](https://github.com/radoxv/calendar/blob/main/.github/SECURITY.md).

## Local validation

```bash
make check-imports
make check-docs
make ext-probe
make fmt
make vet
make test
make lsan
make bridge-provenance
# When DRIFT and vlint are available:
make check
```

## License

- [ ] I confirm that this contribution is submitted under the MIT License as set out in [`LICENSE`](https://github.com/radoxv/calendar/blob/main/LICENSE) and the [organization contribution guide](https://github.com/radoxv/.github/blob/main/CONTRIBUTING.md).
