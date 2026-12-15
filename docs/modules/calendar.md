# Module `calendar`

Import: `import calendar`
Source: `calendar.v`, `zone.v`, `format.v`
Error codes: `262000..262099`
Runtime dependencies: `base.errors`, `base.clock`, `kernels.bytes` (zero dependency on `tasks`).

## Responsibility

Immutable, SHA-256 verified civil timezone transition tables (`ZoneTable`) valid
over an explicit half-open UTC interval `[from_utc, until_utc)`, with `O(log T)`
binary-search UTC offset lookup and a canonical big-endian binary wire format
(`RTZ1`) emitted offline by [`tools/compile_zone.py`](../../tools/compile_zone.py)
(distributed in the repository `tools/` directory separately from the V runtime
source archive).

## Error Codes

| Constant | Code | `base.errors.Code` | Trigger |
|---|---|---|---|
| `err_invalid_zone` | `262001` | `.invalid_input` | Empty/overlong/non-token `name` or `release`, offset outside `[-86400, +86400]`, or `in_zone` offset outside RFC 3339 `-1439..+1439` minutes |
| `err_zone_expired` | `262002` | `.not_found` | Query instant `t_utc < from_utc` or `t_utc >= until_utc` |
| `err_invalid_horizon` | `262003` | `.invalid_input` | `from_utc >= until_utc` or bounds outside `[min_horizon_utc, max_horizon_utc]` |
| `err_invalid_transition` | `262004` | `.invalid_input` | Transition outside `[from_utc, until_utc)`, offset out of bounds, discontinuous `old_offset_sec`, zero-delta jump, or unsorted/duplicate `utc_sec` |
| `err_digest_mismatch` | `262005` | `.corrupt` / `.invalid_input` | `expected_digest.len != 32`, SHA-256 mismatch on `open_zone_table`, or invalid 64-char hex in `parse_digest_hex` |
| `err_limit_exceeded` | `262006` | `.limit_exceeded` / `.invalid_input` | `transition_count > max_transitions`, `max_transitions < 0`, or buffer size overflow |
| `err_uninitialized` | `262007` | `.invalid_input` | Operation on zero-value or destroyed `ZoneTable` |
| `err_non_minute_offset` | `262008` | `.invalid_input` | `in_zone` encounters an offset in seconds not divisible by 60 (e.g. historical LMT) |
| `err_invalid_table` | `262009` | `.corrupt` / `.unsupported` | Truncated/trailing `RTZ1` bytes, invalid magic, unsupported format version, or non-zero reserved flags |
| `err_invalid_input` | `262010` | `.invalid_input` | Invalid/unset `base.clock.Timestamp` passed to `offset_at` / `in_zone` |

## Public API

```v
pub const version = '0.1.0'
pub const min_offset_sec = i32(-86400)
pub const max_offset_sec = i32(86400)
pub const min_horizon_utc = min_i64 + i64(86400)
pub const max_horizon_utc = max_i64 - i64(86400)
pub const max_zone_name_len = 255
pub const max_release_len = 64
pub const table_format_version = u16(1)

pub struct ZoneTransition {
pub:
	utc_sec        i64
	old_offset_sec i32
	new_offset_sec i32
}

pub struct ZoneTable { ... } // opaque single-owner handle; call destroy() under -gc none
```

- `new_zone_table(name string, release string, from_utc i64, until_utc i64, initial_offset_sec i32, transitions []ZoneTransition) !ZoneTable`
- `open_zone_table(data []u8, expected_digest []u8, max_transitions int) !ZoneTable`
- `(z &ZoneTable) encode() ![]u8` (caller owns returned `[]u8`)
- `(z &ZoneTable) offset_at_utc(t_utc i64) !i32` (`O(log T)` binary search)
- `(z &ZoneTable) offset_at(t clock.Timestamp) !i32`
- `(z &ZoneTable) in_zone(t clock.Timestamp) !clock.Timestamp`
- `(z &ZoneTable) is_in_horizon(t_utc i64) bool`
- `(z &ZoneTable) is_initialized() bool`
- `(z &ZoneTable) name() string` / `(z &ZoneTable) release() string` (borrowed views)
- `(z &ZoneTable) digest() [32]u8`
- `(z &ZoneTable) from_utc() i64` / `(z &ZoneTable) until_utc() i64` / `(z &ZoneTable) initial_offset_sec() i32`
- `(z &ZoneTable) transition_count() int` / `(z &ZoneTable) transition_at(index int) ?ZoneTransition`
- `(mut z ZoneTable) destroy()` (idempotent)
- `digest_hex(d [32]u8) string` (caller owns returned string) / `parse_digest_hex(hex string) ![32]u8`

## Canonical `RTZ1` Binary Format

All multi-byte integers are big-endian (two's complement for signed values):

| Offset | Size | Type | Description |
|---|---|---|---|
| `0` | 4 | `[4]u8` | Magic `'RTZ1'` |
| `4` | 2 | `u16` | Format version (`1`) |
| `6` | 2 | `u16` | Reserved flags (`0`, fail closed if non-zero) |
| `8` | 8 | `i64` | `from_utc` (inclusive horizon lower bound) |
| `16` | 8 | `i64` | `until_utc` (exclusive horizon upper bound) |
| `24` | 4 | `i32` | `initial_offset_sec` (offset immediately prior to first transition) |
| `28` | 2 | `u16` | `name_len` (`1..255`) |
| `30` | 2 | `u16` | `release_len` (`1..64`) |
| `32` | 4 | `u32` | `transition_count` |
| `36` | `name_len` | ASCII | Zone name (`0x21..0x7e`) |
| `36 + name_len` | `release_len` | ASCII | tzdb release edition (`0x21..0x7e`) |
| `36 + name_len + release_len` | `16 * transition_count` | records | Each record: `utc_sec (i64)`, `old_offset_sec (i32)`, `new_offset_sec (i32)` |

The table digest is the FIPS 180-4 SHA-256 over the exact complete `RTZ1` byte
sequence. `open_zone_table` verifies this digest in constant time before parsing
any header or transition record.
