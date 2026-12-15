module calendar

import base.errors
import kernels.bytes as kbytes

const rtz_header_len = 36
const rtz_transition_len = 16
const rtz_magic_0 = u8(`R`)
const rtz_magic_1 = u8(`T`)
const rtz_magic_2 = u8(`Z`)
const rtz_magic_3 = u8(`1`)

@[inline]
fn put_u16_be(mut buf []u8, off int, v u16) {
	buf[off] = u8(v >> 8)
	buf[off + 1] = u8(v)
}

@[inline]
fn put_u32_be(mut buf []u8, off int, v u32) {
	buf[off] = u8(v >> 24)
	buf[off + 1] = u8(v >> 16)
	buf[off + 2] = u8(v >> 8)
	buf[off + 3] = u8(v)
}

@[inline]
fn put_i32_be(mut buf []u8, off int, v i32) {
	put_u32_be(mut buf, off, u32(v))
}

@[inline]
fn put_i64_be(mut buf []u8, off int, v i64) {
	u := u64(v)
	buf[off] = u8(u >> 56)
	buf[off + 1] = u8(u >> 48)
	buf[off + 2] = u8(u >> 40)
	buf[off + 3] = u8(u >> 32)
	buf[off + 4] = u8(u >> 24)
	buf[off + 5] = u8(u >> 16)
	buf[off + 6] = u8(u >> 8)
	buf[off + 7] = u8(u)
}

@[inline]
fn get_u16_be(data []u8, off int) u16 {
	return (u16(data[off]) << 8) | u16(data[off + 1])
}

@[inline]
fn get_u32_be(data []u8, off int) u32 {
	return (u32(data[off]) << 24) | (u32(data[off + 1]) << 16) | (u32(data[off + 2]) << 8) | u32(data[off + 3])
}

@[inline]
fn get_i32_be(data []u8, off int) i32 {
	return i32(get_u32_be(data, off))
}

@[inline]
fn get_i64_be(data []u8, off int) i64 {
	u := (u64(data[off]) << 56) | (u64(data[off + 1]) << 48) | (u64(data[off + 2]) << 40) | (u64(data[off + 3]) << 32) | (u64(data[off + 4]) << 24) | (u64(data[off + 5]) << 16) | (u64(data[off + 6]) << 8) | u64(data[off + 7])
	return i64(u)
}

fn write_header_and_meta(mut buf []u8, name string, release string, from_utc i64, until_utc i64, initial_offset_sec i32, tr_count u32) {
	buf[0] = rtz_magic_0
	buf[1] = rtz_magic_1
	buf[2] = rtz_magic_2
	buf[3] = rtz_magic_3
	put_u16_be(mut buf, 4, table_format_version)
	put_u16_be(mut buf, 6, u16(0))
	put_i64_be(mut buf, 8, from_utc)
	put_i64_be(mut buf, 16, until_utc)
	put_i32_be(mut buf, 24, initial_offset_sec)
	put_u16_be(mut buf, 28, u16(name.len))
	put_u16_be(mut buf, 30, u16(release.len))
	put_u32_be(mut buf, 32, tr_count)
	mut pos := rtz_header_len
	for i := 0; i < name.len; i++ {
		buf[pos] = name[i]
		pos++
	}
	for i := 0; i < release.len; i++ {
		buf[pos] = release[i]
		pos++
	}
}

fn compute_canonical_digest(name string, release string, from_utc i64, until_utc i64, initial_offset_sec i32, transitions []ZoneTransition) [32]u8 {
	mut h := kbytes.new_sha256()
	meta_len := rtz_header_len + name.len + release.len
	mut meta := []u8{len: meta_len}
	write_header_and_meta(mut meta, name, release, from_utc, until_utc, initial_offset_sec,
		u32(transitions.len))
	h.update(meta)
	unsafe { meta.free() }
	if transitions.len > 0 {
		mut rec := []u8{len: rtz_transition_len}
		for i := 0; i < transitions.len; i++ {
			tr := transitions[i]
			put_i64_be(mut rec, 0, tr.utc_sec)
			put_i32_be(mut rec, 8, tr.old_offset_sec)
			put_i32_be(mut rec, 12, tr.new_offset_sec)
			h.update(rec)
		}
		unsafe { rec.free() }
	}
	return h.finalize()
}

fn clone_ascii_slice(data []u8, start int, length int) string {
	raw := unsafe { malloc_noscan(length + 1) }
	for i := 0; i < length; i++ {
		unsafe {
			raw[i] = data[start + i]
		}
	}
	unsafe {
		raw[length] = 0
		return tos(raw, length)
	}
}

fn verify_digest_ct(actual [32]u8, expected []u8) bool {
	if expected.len != 32 {
		return false
	}
	mut diff := u8(0)
	for i := 0; i < 32; i++ {
		diff |= actual[i] ^ expected[i]
	}
	return diff == 0
}

// open_zone_table verifies the 32-byte SHA-256 expected_digest against data using
// kernels.bytes.sha256 before decoding and validating a canonical RTZ1 ZoneTable.
// Fails closed on digest mismatch (err_digest_mismatch), malformed/truncated/trailing
// bytes (err_invalid_table), excess transitions (err_limit_exceeded), or invalid
// zone metadata, horizon, or transition chain.
pub fn open_zone_table(data []u8, expected_digest []u8, max_transitions int) !ZoneTable {
	if expected_digest.len != 32 {
		return errors.new_literal(err_digest_mismatch, .invalid_input, 'expected digest must be 32 bytes')
	}
	actual := kbytes.sha256(data)
	if !verify_digest_ct(actual, expected_digest) {
		return errors.new_literal(err_digest_mismatch, .corrupt, 'zone table sha256 digest mismatch')
	}
	if max_transitions < 0 {
		return errors.new_literal(err_limit_exceeded, .invalid_input, 'max_transitions must be non-negative')
	}
	if data.len < rtz_header_len {
		return errors.new_literal(err_invalid_table, .corrupt, 'zone table truncated before header')
	}
	if data[0] != rtz_magic_0 || data[1] != rtz_magic_1 || data[2] != rtz_magic_2
		|| data[3] != rtz_magic_3 {
		return errors.new_literal(err_invalid_table, .corrupt, 'invalid zone table magic')
	}
	fmt_ver := get_u16_be(data, 4)
	if fmt_ver != table_format_version {
		return errors.new_literal(err_invalid_table, .unsupported, 'unsupported zone table format version')
	}
	flags := get_u16_be(data, 6)
	if flags != 0 {
		return errors.new_literal(err_invalid_table, .corrupt, 'non-zero reserved flags in zone table')
	}
	from_utc := get_i64_be(data, 8)
	until_utc := get_i64_be(data, 16)
	initial_offset_sec := get_i32_be(data, 24)
	name_len := int(get_u16_be(data, 28))
	release_len := int(get_u16_be(data, 30))
	tr_count_u32 := get_u32_be(data, 32)

	if name_len == 0 || name_len > max_zone_name_len {
		return errors.new_literal(err_invalid_zone, .invalid_input, 'invalid zone name length')
	}
	if release_len == 0 || release_len > max_release_len {
		return errors.new_literal(err_invalid_zone, .invalid_input, 'invalid release length')
	}
	if u64(tr_count_u32) > u64(max_transitions) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'zone table transition count exceeds max_transitions')
	}
	meta_len := rtz_header_len + name_len + release_len
	if data.len < meta_len {
		return errors.new_literal(err_invalid_table, .corrupt, 'zone table truncated in metadata')
	}
	rem_bytes := u64(data.len - meta_len)
	if rem_bytes % u64(rtz_transition_len) != 0
		|| rem_bytes / u64(rtz_transition_len) != u64(tr_count_u32) {
		return errors.new_literal(err_invalid_table, .corrupt, 'zone table length mismatch')
	}

	tr_count := int(tr_count_u32)
	mut name_str := clone_ascii_slice(data, rtz_header_len, name_len)
	mut rel_str := clone_ascii_slice(data, rtz_header_len + name_len, release_len)
	mut trs := []ZoneTransition{}
	mut ok := false
	defer {
		if !ok {
			if name_str.len > 0 {
				unsafe { name_str.free() }
			}
			if rel_str.len > 0 {
				unsafe { rel_str.free() }
			}
			if trs.cap > 0 {
				unsafe { trs.free() }
			}
		}
	}
	if tr_count > 0 {
		trs = []ZoneTransition{len: tr_count}
		mut pos := meta_len
		for i := 0; i < tr_count; i++ {
			trs[i] = ZoneTransition{
				utc_sec:        get_i64_be(data, pos)
				old_offset_sec: get_i32_be(data, pos + 8)
				new_offset_sec: get_i32_be(data, pos + 12)
			}
			pos += rtz_transition_len
		}
	}
	validate_zone_inputs(name_str, rel_str, from_utc, until_utc, initial_offset_sec, trs)!
	ok = true
	return alloc_zone_table_state(name_str, rel_str, actual, from_utc, until_utc, initial_offset_sec,
		trs)
}

// encode serializes z into the canonical RTZ1 binary representation matching
// tools/compile_zone.py bit-for-bit. Caller owns the returned []u8 and must free it
// under -gc none.
pub fn (z &ZoneTable) encode() ![]u8 {
	if z.state == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized zone table')
	}
	st := z.state
	meta_len := u64(rtz_header_len + st.name.len + st.release.len)
	tr_count := u64(st.transitions.len)
	if tr_count > (u64(max_int) - meta_len) / u64(rtz_transition_len) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'encoded zone table exceeds maximum buffer size')
	}
	total_len := int(meta_len + tr_count * u64(rtz_transition_len))
	mut out := []u8{len: total_len}
	write_header_and_meta(mut out, st.name, st.release, st.from_utc, st.until_utc, st.initial_offset_sec,
		u32(st.transitions.len))
	mut pos := int(meta_len)
	for i := 0; i < st.transitions.len; i++ {
		tr := st.transitions[i]
		put_i64_be(mut out, pos, tr.utc_sec)
		put_i32_be(mut out, pos + 8, tr.old_offset_sec)
		put_i32_be(mut out, pos + 12, tr.new_offset_sec)
		pos += rtz_transition_len
	}
	return out
}

const hex_lower = '0123456789abcdef'

// digest_hex renders a 32-byte SHA-256 digest as a 64-character lowercase ASCII hex string.
// Caller owns the returned string and must free it under -gc none.
pub fn digest_hex(d [32]u8) string {
	raw := unsafe { malloc_noscan(65) }
	for i := 0; i < 32; i++ {
		b := d[i]
		unsafe {
			raw[i * 2] = hex_lower[b >> 4]
			raw[i * 2 + 1] = hex_lower[b & 0x0f]
		}
	}
	unsafe {
		raw[64] = 0
		return tos(raw, 64)
	}
}

fn hex_nibble(b u8) int {
	if b >= `0` && b <= `9` {
		return int(b - `0`)
	}
	if b >= `a` && b <= `f` {
		return int(b - `a`) + 10
	}
	if b >= `A` && b <= `F` {
		return int(b - `A`) + 10
	}
	return -1
}

// parse_digest_hex strictly decodes a 64-character ASCII hex SHA-256 digest into [32]u8.
// Fails closed with err_digest_mismatch on invalid length or non-hex bytes.
pub fn parse_digest_hex(hex string) ![32]u8 {
	if hex.len != 64 {
		return errors.new_literal(err_digest_mismatch, .invalid_input, 'hex digest must be 64 characters')
	}
	mut out := [32]u8{}
	for i := 0; i < 32; i++ {
		hi := hex_nibble(hex[i * 2])
		lo := hex_nibble(hex[i * 2 + 1])
		if hi < 0 || lo < 0 {
			return errors.new_literal(err_digest_mismatch, .invalid_input, 'invalid hex character in digest')
		}
		out[i] = u8((hi << 4) | lo)
	}
	return out
}
