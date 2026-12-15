# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.1.x` | Yes |

## Reporting a Vulnerability

Do not disclose vulnerabilities in public issues, discussions, or pull requests.
Use one of these private channels:

1. [GitHub Private Vulnerability Reporting](https://github.com/radoxv/calendar/security/advisories/new).
2. Email `rad-ox@users.noreply.github.com` with `[SECURITY] calendar` in the subject.

Include the affected version, OS and architecture, V version (`v version`),
a minimal reproduction, and the impact and conditions needed to trigger it.

## Security Model and Verification

- **Minimal acyclic dependencies.** Root `calendar` depends exclusively on
  `radoxv/base` (`base.errors`, `base.clock`) and `radoxv/kernels`
  (`kernels.bytes` for zero-allocation FIPS 180-4 SHA-256). Submodule
  `calendar.cron` adds `radoxv/tasks` (`tasks.schedule`). Enforced by
  `python3 tools/check_imports.py`.
- **Fail-closed integrity and bounds.** `open_zone_table` verifies the full
  32-byte SHA-256 digest before accepting any table header or transition record,
  rejects truncated/trailing/malformed bytes, inverted or out-of-range horizons,
  unsorted/discontinuous/zero-jump transitions, and excess transition counts.
  `calendar.cron` rejects uninitialized tables, `.unset` policies, `.fixed_offset`
  on horizons with active transitions, non-minute offsets, timestamps outside
  `[from_utc, until_utc)`, and unbounded searches (`max_candidates`).
- **Offline compilation without ambient OS timezone state.** Production V code
  never reads `/usr/share/zoneinfo` or OS timezone environment variables;
  compiled `ZoneTable` payloads are self-contained and verified by explicit
  digest.
- **Manual-memory safety.** `make lsan` compiles and runs every module test
  suite and example under `-gc none` with ASan, LSan, and UBSan (`0` leaks),
  and `vlint` enforces all semantic build, FFI, and memory rules in `vlint.toml`.
- **Offline verification.** The Makefile exports
  `V_C_ERROR_BUG_REPORT_DISABLED=1` so V compiler checks do not send compile
  snippets externally. `make bridge-provenance` checks the vendored MIT DRIFT V
  bridge against `tools/drift/bridges/drift_v/PROVENANCE.sha256`.
