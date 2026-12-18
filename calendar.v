// Module calendar provides explicit-lifetime, SHA-256 verified civil timezone
// tables (ZoneTable) with bounded half-open [from_utc, until_utc) horizons and
// O(log T) UTC offset lookup, without consulting ambient OS timezone state.
// Runtime dependencies: base.errors, base.clock, kernels.bytes.
module calendar

// Library version (must match v.mod).
pub const version = '0.2.0'

// Local stable error codes for root module calendar (262000..262099).
pub const err_invalid_zone = 262001
pub const err_zone_expired = 262002
pub const err_invalid_horizon = 262003
pub const err_invalid_transition = 262004
pub const err_digest_mismatch = 262005
pub const err_limit_exceeded = 262006
pub const err_uninitialized = 262007
pub const err_non_minute_offset = 262008
pub const err_invalid_table = 262009
pub const err_invalid_input = 262010

// Canonical bounds for ZoneTable validation and binary encoding.
pub const min_offset_sec = i32(-86400)
pub const max_offset_sec = i32(86400)
pub const min_horizon_utc = min_i64 + i64(86400)
pub const max_horizon_utc = max_i64 - i64(86400)
pub const max_zone_name_len = 255
pub const max_release_len = 64
pub const table_format_version = u16(1)
