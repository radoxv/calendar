# calendar

[![CI](https://img.shields.io/github/actions/workflow/status/radoxv/calendar/ci.yml?branch=main&label=CI&style=flat-square)](https://github.com/radoxv/calendar/actions/workflows/ci.yml)
![V 0.5.3](https://img.shields.io/badge/V-0.5.3-5D87BF?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-455A64?style=flat-square)](LICENSE)
[![Sponsor](https://img.shields.io/badge/sponsor-rad--ox-EA4AAA?style=flat-square&logo=githubsponsors)](https://github.com/sponsors/rad-ox)

Explicit-lifetime civil timezone tables and horizon-bounded calendar scheduling
for V (`V 0.5.3`).

- **No ambient OS timezone state:** `ZoneTable` loads deterministic, SHA-256
  verified `RTZ1` binary payloads compiled offline from RFC 8536 TZif files
  (`tools/compile_zone.py`) and serves `O(log T)` UTC offset queries.
- **Fail-closed horizons, DST policies & RFC 5545 recurrences:** `calendar.cron`
  and `calendar.rrule` reject zero/unset inputs, non-minute offsets, timestamps
  or candidates at or past `until_utc`, and unbounded scans via explicit
  `Horizon` limits; `calendar.rrule` ignores nonexistent calendar dates per RFC
  5545 while keeping DST wall-time policies cleanly separated.
- **GC and `-gc none`:** root `calendar` depends only on `base` and `kernels`;
  `calendar.cron` and `calendar.rrule` add `tasks.schedule`; Linux CI verifies
  0 leaks under ASan/LSan/UBSan.

## Installation

Add `calendar` and its direct dependencies to your `v.mod` (exact tested refs
live in [`.github/workflows/ci.yml`](.github/workflows/ci.yml)):

```v
Module {
	name: 'my_app'
	version: '0.1.0'
	dependencies: [
		'https://github.com/radoxv/calendar',
		'https://github.com/radoxv/tasks',
		'https://github.com/radoxv/kernels',
		'https://github.com/radoxv/base',
	]
}
```

Or install into `VMODULES`:

```sh
v install https://github.com/radoxv/base
v install https://github.com/radoxv/memory
v install https://github.com/radoxv/collections
v install https://github.com/radoxv/kernels
v install https://github.com/radoxv/tasks
v install https://github.com/radoxv/calendar
```

For verified multi-module installation from pinned release tarballs, see the
[organization distribution guide](https://github.com/radoxv/.github/blob/main/README.md#ecosystem-bill-of-materials-bom-and-clean-room-smoke-test).

## Quick Start

Verify a compiled `ZoneTable`, resolve a 2026 `Europe/Rome` spring-forward gap
with `calendar.cron`, and check edition agreement:

```v
module main

import base.clock as bclock
import base.errors
import calendar
import calendar.cron

fn run() ! {
	from_utc := i64(1767225600) // 2026-01-01T00:00:00Z
	until_utc := i64(1798761600) // 2027-01-01T00:00:00Z
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = calendar.ZoneTransition{
		utc_sec:        1774746000 // 2026-03-29T01:00:00Z (CET -> CEST)
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	trs[1] = calendar.ZoneTransition{
		utc_sec:        1792890000 // 2026-10-25T01:00:00Z (CEST -> CET)
		old_offset_sec: 7200
		new_offset_sec: 3600
	}

	mut rome := calendar.new_zone_table('Europe/Rome', '2026a', from_utc, until_utc, 3600,
		trs)!
	defer {
		rome.destroy()
	}
	blob := rome.encode()!
	defer {
		unsafe { blob.free() }
	}
	dig := rome.digest()
	mut expected := []u8{len: 32}
	defer {
		unsafe { expected.free() }
	}
	for i in 0 .. 32 {
		expected[i] = dig[i]
	}

	mut verified := calendar.open_zone_table(blob, expected, 8)!
	defer {
		verified.destroy()
	}

	h := cron.Horizon{
		from_utc:        from_utc
		until_utc:       until_utc
		max_transitions: 8
		max_candidates:  400
	}
	mut sched := cron.compile('30 2 29 3 *', &verified, h, .shift_forward_and_first_ambiguous)!
	defer {
		sched.destroy()
	}
	after := bclock.parse('2026-03-29T00:00:00Z')!
	next_ts := sched.next_after(after)!
	assert next_ts.unix_seconds() == 1774747800 && next_ts.offset_minutes() == 120
}

fn main() {
	run() or {
		errors.destroy_error(err)
		eprintln('calendar quick start failed')
		exit(1)
	}
}
```

See [`examples/basic/main.v`](examples/basic/main.v) for spring-forward gap
shifting, fall-back ambiguous occurrence selection, two-edition divergence
detection, and RFC 5545 monthly recurrence (`31 Jan -> 31 Mar` + `EXDATE`)
(verified leak-free with `make lsan`).

## Modules

| Module | Import | Summary |
| :--- | :--- | :--- |
| [Calendar](docs/modules/calendar.md) | `import calendar` | SHA-256 verified `ZoneTable`, `ZoneTransition`, canonical `RTZ1` codec, `O(log T)` `offset_at_utc`, `in_zone` |
| [Cron](docs/modules/cron.md) | `import calendar.cron` | `Horizon`, `BoundSchedule`, `compile`, bounded `next_after`, two-edition `first_divergence` |
| [RRule](docs/modules/rrule.md) | `import calendar.rrule` | Strict RFC 5545 monthly `Rule`, `ExDateSet`, `BoundRule`, horizon-bounded `first`/`next_after` with nonexistent-date skipping and explicit DST policy |

Offline TZif compilation lives in [`tools/compile_zone.py`](tools/compile_zone.py)
in the repository `tools/` directory (separate from the V runtime source archive
produced by `make package`; Python 3 standard library only, POSIX non-leap
RFC 8536 / RFC 9636 TZif v2/v3/v4, optional sampled `--verify-zoneinfo`
cross-check).

## Documentation

- [Architecture & Import DAG](docs/architecture.md) · [API Design](docs/api-design.md)
- [Ownership & Lifetime](docs/ownership-lifetime.md) · [Mathematical Laws](docs/laws.md)
- [Behaviour Contracts (DRIFT)](docs/contract.md) · [Testing](docs/testing.md) · [Governance](docs/governance.md) · [Evidence](docs/evidence.md) · [Release Checklist](docs/release.md)

## Verification & Development

Pins live in [`.v-version`](.v-version), [`tools/v-commit`](tools/v-commit),
[`vlint.toml`](vlint.toml), [`tools/drift/cli-version`](tools/drift/cli-version),
and [`.github/workflows/ci.yml`](.github/workflows/ci.yml) (3 contracts / 34
cases). Install `base`, `memory`, `collections`, `kernels`, and `tasks` in
`~/.vmodules` or as sibling checkouts.

```sh
V_C_ERROR_BUG_REPORT_DISABLED=1 make check   # full local verification gate
make package                                  # reproducible source archive and SHA256SUMS in .build/dist
```

<details>
<summary>Individual verification targets</summary>

```sh
make check-imports     # enforce acyclic DAG (root: base+kernels; cron/rrule: +tasks.schedule)
make check-docs        # version parity, Markdown links, DRIFT counts, Quick Start check
make ext-probe         # isolated external VMODULES consumer build (GC default and -gc none LSan)
make fmt               # check V formatting
make vet               # reject any v vet diagnostic
make test              # run native unit/law suites + example (GC default)
make test-tools        # run Python unittest suite for tools/compile_zone.py
make lsan              # run suites + example under -gc none + ASan/LSan/UBSan
make tsan              # run concurrent suites under -gc none + GCC ThreadSanitizer
make check-ci          # full local verification gate + ThreadSanitizer
make lint              # run vlint against vlint.toml
make drift-check       # validate .drift/ config, profile, and 3 contracts
make drift-gate        # run bridge suite + contract mutants + drift gate
make bridge-provenance # verify SHA-256 digests of vendored tools/drift/bridges/drift_v
```

</details>

Shared CI in [`radoxv/.github`](https://github.com/radoxv/.github) runs docs
checks, native Linux/Windows tests, Linux ASan/LSan/UBSan checks, `vlint`, and
DRIFT schema validation. The mutation-backed DRIFT gate runs locally and on
protected releases.

## Community & Support

- [Contributing](https://github.com/radoxv/.github/blob/main/CONTRIBUTING.md) · [Code of Conduct](https://github.com/radoxv/.github/blob/main/CODE_OF_CONDUCT.md)
- [Support](https://github.com/radoxv/.github/blob/main/SUPPORT.md) · [Security reporting](.github/SECURITY.md) · [Changelog](CHANGELOG.md)
- Sponsor development on GitHub Sponsors: [rad-ox](https://github.com/sponsors/rad-ox)

## License

MIT — see [`LICENSE`](LICENSE).
