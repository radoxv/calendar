module calendar

import base.clock as bclock
import base.errors
import kernels.bytes as kbytes
import os

// Canonical RTZ1 byte vectors produced offline by tools/compile_zone.py --verify-zoneinfo
// from real RFC 8536 TZif files for 2026-01-01T00:00:00Z..2027-01-01T00:00:00Z.
const rome_2026_rtz1 = [
	u8(82),
	84,
	90,
	49,
	0,
	1,
	0,
	0,
	0,
	0,
	0,
	0,
	105,
	85,
	185,
	0,
	0,
	0,
	0,
	0,
	107,
	54,
	236,
	128,
	0,
	0,
	14,
	16,
	0,
	11,
	0,
	5,
	0,
	0,
	0,
	2,
	69,
	117,
	114,
	111,
	112,
	101,
	47,
	82,
	111,
	109,
	101,
	50,
	48,
	50,
	54,
	97,
	0,
	0,
	0,
	0,
	105,
	200,
	121,
	144,
	0,
	0,
	14,
	16,
	0,
	0,
	28,
	32,
	0,
	0,
	0,
	0,
	106,
	221,
	84,
	144,
	0,
	0,
	28,
	32,
	0,
	0,
	14,
	16,
]!

const rome_2026_sha256 = '89ab5d144eabcd7258e133f16af2b6a382bcaa07b71c12ca5260defad0b45e06'

const lord_howe_2026_rtz1 = [
	u8(82),
	84,
	90,
	49,
	0,
	1,
	0,
	0,
	0,
	0,
	0,
	0,
	105,
	85,
	185,
	0,
	0,
	0,
	0,
	0,
	107,
	54,
	236,
	128,
	0,
	0,
	154,
	176,
	0,
	19,
	0,
	5,
	0,
	0,
	0,
	2,
	65,
	117,
	115,
	116,
	114,
	97,
	108,
	105,
	97,
	47,
	76,
	111,
	114,
	100,
	95,
	72,
	111,
	119,
	101,
	50,
	48,
	50,
	54,
	97,
	0,
	0,
	0,
	0,
	105,
	209,
	39,
	112,
	0,
	0,
	154,
	176,
	0,
	0,
	147,
	168,
	0,
	0,
	0,
	0,
	106,
	193,
	31,
	120,
	0,
	0,
	147,
	168,
	0,
	0,
	154,
	176,
]!

const lord_howe_2026_sha256 = 'c71669194de5ed7954bffe8a4e5ebfd960909a0f1489c753ab9f45050ff58673'

fn digest_to_owned_slice(d [32]u8) []u8 {
	mut out := []u8{len: 32}
	for i := 0; i < 32; i++ {
		out[i] = d[i]
	}
	return out
}

fn must_offset_utc(z &ZoneTable, t_utc i64) i32 {
	return z.offset_at_utc(t_utc) or {
		errors.destroy_error(err)
		assert false
		return 0
	}
}

fn must_in_zone_rfc3339(z &ZoneTable, t bclock.Timestamp) string {
	loc := z.in_zone(t) or {
		errors.destroy_error(err)
		assert false
		return ''
	}
	assert loc.equals_instant(t)
	assert loc.offset_minutes() == 120
	return loc.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return ''
	}
}

fn copy_rome_fixture() []u8 {
	arr := rome_2026_rtz1
	mut out := []u8{len: arr.len}
	for i := 0; i < arr.len; i++ {
		out[i] = arr[i]
	}
	return out
}

fn copy_lord_howe_fixture() []u8 {
	arr := lord_howe_2026_rtz1
	mut out := []u8{len: arr.len}
	for i := 0; i < arr.len; i++ {
		out[i] = arr[i]
	}
	return out
}

fn test_version_constant() {
	assert version == '0.2.0'
}

fn test_zero_value_zone_table_fail_closed() {
	mut z := ZoneTable{}
	assert !z.is_initialized()
	assert z.name() == ''
	assert z.release() == ''
	assert z.from_utc() == 0
	assert z.until_utc() == 0
	assert z.initial_offset_sec() == 0
	assert z.transition_count() == 0
	assert z.transition_at(0) == none
	assert !z.is_in_horizon(0)
	d := z.digest()
	for i := 0; i < 32; i++ {
		assert d[i] == 0
	}

	if _ := z.offset_at_utc(0) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	ts := bclock.new_timestamp(0, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := z.offset_at(ts) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := z.in_zone(ts) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := z.encode() {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	// Idempotent destroy on zero value.
	z.destroy()
	z.destroy()
}

fn test_open_zone_table_cross_language_fixtures() {
	rome_bytes := copy_rome_fixture()
	defer {
		unsafe { rome_bytes.free() }
	}
	rome_dig := parse_digest_hex(rome_2026_sha256) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rome_dig_slice := digest_to_owned_slice(rome_dig)
	defer {
		unsafe { rome_dig_slice.free() }
	}

	mut rome := open_zone_table(rome_bytes, rome_dig_slice, 4) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	assert rome.is_initialized()
	assert rome.name() == 'Europe/Rome'
	assert rome.release() == '2026a'
	assert rome.from_utc() == 1767225600
	assert rome.until_utc() == 1798761600
	assert rome.initial_offset_sec() == 3600
	assert rome.transition_count() == 2

	hex := digest_hex(rome.digest())
	defer {
		unsafe { hex.free() }
	}
	assert hex == rome_2026_sha256

	// Verify exact t-1 and t offsets for both 2026 Rome transitions.
	assert must_offset_utc(&rome, 1767225600) == 3600
	assert must_offset_utc(&rome, 1774745999) == 3600
	assert must_offset_utc(&rome, 1774746000) == 7200
	assert must_offset_utc(&rome, 1792889999) == 7200
	assert must_offset_utc(&rome, 1792890000) == 3600
	assert must_offset_utc(&rome, 1798761599) == 3600

	// Half-open [from_utc, until_utc) boundary expiration.
	assert !rome.is_in_horizon(1767225599)
	assert rome.is_in_horizon(1767225600)
	assert rome.is_in_horizon(1798761599)
	assert !rome.is_in_horizon(1798761600)
	if _ := rome.offset_at_utc(1767225599) {
		assert false
	} else {
		assert errors.code_of(err) == err_zone_expired
		errors.destroy_error(err)
	}
	if _ := rome.offset_at_utc(1798761600) {
		assert false
	} else {
		assert errors.code_of(err) == err_zone_expired
		errors.destroy_error(err)
	}

	// Verify Australia/Lord_Howe 2026 fixture (30-min Southern Hemisphere DST).
	lh_bytes := copy_lord_howe_fixture()
	defer {
		unsafe { lh_bytes.free() }
	}
	lh_dig := parse_digest_hex(lord_howe_2026_sha256) or {
		errors.destroy_error(err)
		assert false
		return
	}
	lh_dig_slice := digest_to_owned_slice(lh_dig)
	defer {
		unsafe { lh_dig_slice.free() }
	}
	mut lh := open_zone_table(lh_bytes, lh_dig_slice, 4) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		lh.destroy()
	}
	assert lh.name() == 'Australia/Lord_Howe'
	assert lh.initial_offset_sec() == 39600
	assert must_offset_utc(&lh, 1791041399) == 37800
	assert must_offset_utc(&lh, 1791041400) == 39600
}

fn test_new_zone_table_validation_rejects_invalid_inputs() {
	empty := []ZoneTransition{}

	// Invalid zone name / release.
	if mut z := new_zone_table('', '2026a', 0, 100, 0, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}
	if mut z := new_zone_table('Europe Rome', '2026a', 0, 100, 0, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}
	if mut z := new_zone_table('UTC', '', 0, 100, 0, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	// Empty / inverted / extreme horizons.
	if mut z := new_zone_table('UTC', '2026a', 100, 100, 0, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_horizon
		errors.destroy_error(err)
	}
	if mut z := new_zone_table('UTC', '2026a', 200, 100, 0, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_horizon
		errors.destroy_error(err)
	}
	if mut z := new_zone_table('UTC', '2026a', min_i64, 100, 0, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_horizon
		errors.destroy_error(err)
	}

	// Out-of-range initial offset.
	if mut z := new_zone_table('UTC', '2026a', 0, 100, 86401, empty) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	// Transition outside horizon (< from_utc and == until_utc).
	mut tr1 := []ZoneTransition{len: 1}
	defer {
		unsafe { tr1.free() }
	}
	tr1[0] = ZoneTransition{
		utc_sec:        99
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	if mut z := new_zone_table('Test/Z', '2026a', 100, 200, 0, tr1) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}
	tr1[0] = ZoneTransition{
		utc_sec:        200
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	if mut z := new_zone_table('Test/Z', '2026a', 100, 200, 0, tr1) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}

	// Zero-delta transition.
	tr1[0] = ZoneTransition{
		utc_sec:        150
		old_offset_sec: 3600
		new_offset_sec: 3600
	}
	if mut z := new_zone_table('Test/Z', '2026a', 100, 200, 3600, tr1) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}

	// Discontinuous old_offset_sec.
	tr1[0] = ZoneTransition{
		utc_sec:        150
		old_offset_sec: 7200
		new_offset_sec: 3600
	}
	if mut z := new_zone_table('Test/Z', '2026a', 100, 200, 3600, tr1) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}

	// Unsorted / duplicate transition timestamps.
	mut tr2 := []ZoneTransition{len: 2}
	defer {
		unsafe { tr2.free() }
	}
	tr2[0] = ZoneTransition{
		utc_sec:        150
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	tr2[1] = ZoneTransition{
		utc_sec:        150
		old_offset_sec: 3600
		new_offset_sec: 0
	}
	if mut z := new_zone_table('Test/Z', '2026a', 100, 200, 0, tr2) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}
	tr2[1] = ZoneTransition{
		utc_sec:        140
		old_offset_sec: 3600
		new_offset_sec: 0
	}
	if mut z := new_zone_table('Test/Z', '2026a', 100, 200, 0, tr2) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}
}

fn test_open_zone_table_fail_closed_digest_limits_and_corruption() {
	mut blob := copy_rome_fixture()
	defer {
		unsafe { blob.free() }
	}
	dig := parse_digest_hex(rome_2026_sha256) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut dig_slice := digest_to_owned_slice(dig)
	defer {
		unsafe { dig_slice.free() }
	}

	// Wrong digest length.
	mut short_dig := []u8{len: 16}
	defer {
		unsafe { short_dig.free() }
	}
	if mut z := open_zone_table(blob, short_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		errors.destroy_error(err)
	}

	// Single-bit corrupted digest.
	dig_slice[31] ^= u8(1)
	if mut z := open_zone_table(blob, dig_slice, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		assert errors.category_of(err) == .corrupt
		errors.destroy_error(err)
	}
	dig_slice[31] ^= u8(1)

	// Single-bit corrupted payload.
	blob[0] ^= u8(1)
	if mut z := open_zone_table(blob, dig_slice, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		errors.destroy_error(err)
	}
	blob[0] ^= u8(1)

	// Excess transitions and negative max_transitions.
	if mut z := open_zone_table(blob, dig_slice, 1) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
	if mut z := open_zone_table(blob, dig_slice, -1) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Malformed payload with matching digest: bad magic, bad version, non-zero flags, trailing byte.
	mut bad_magic := copy_rome_fixture()
	defer {
		unsafe { bad_magic.free() }
	}
	bad_magic[0] = `X`
	bm_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_magic))
	defer {
		unsafe { bm_dig.free() }
	}
	if mut z := open_zone_table(bad_magic, bm_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	mut bad_ver := copy_rome_fixture()
	defer {
		unsafe { bad_ver.free() }
	}
	bad_ver[5] = 2
	bv_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_ver))
	defer {
		unsafe { bv_dig.free() }
	}
	if mut z := open_zone_table(bad_ver, bv_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	mut bad_flags := copy_rome_fixture()
	defer {
		unsafe { bad_flags.free() }
	}
	bad_flags[7] = 1
	bf_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_flags))
	defer {
		unsafe { bf_dig.free() }
	}
	if mut z := open_zone_table(bad_flags, bf_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	mut trailing := []u8{len: blob.len + 1}
	defer {
		unsafe { trailing.free() }
	}
	for i := 0; i < blob.len; i++ {
		trailing[i] = blob[i]
	}
	trailing[blob.len] = 0
	tr_dig := digest_to_owned_slice(compute_raw_sha256_for_test(trailing))
	defer {
		unsafe { tr_dig.free() }
	}
	if mut z := open_zone_table(trailing, tr_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	// Matching-digest truncated header, truncated metadata, partial transition record,
	// and structurally valid header with invalid decoded transition chain.
	mut trunc_hdr := []u8{len: 20}
	defer {
		unsafe { trunc_hdr.free() }
	}
	for i := 0; i < 20; i++ {
		trunc_hdr[i] = blob[i]
	}
	th_dig := digest_to_owned_slice(compute_raw_sha256_for_test(trunc_hdr))
	defer {
		unsafe { th_dig.free() }
	}
	if mut z := open_zone_table(trunc_hdr, th_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	mut trunc_meta := []u8{len: 40}
	defer {
		unsafe { trunc_meta.free() }
	}
	for i := 0; i < 40; i++ {
		trunc_meta[i] = blob[i]
	}
	tm_dig := digest_to_owned_slice(compute_raw_sha256_for_test(trunc_meta))
	defer {
		unsafe { tm_dig.free() }
	}
	if mut z := open_zone_table(trunc_meta, tm_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	mut partial_rec := []u8{len: blob.len - 4}
	defer {
		unsafe { partial_rec.free() }
	}
	for i := 0; i < partial_rec.len; i++ {
		partial_rec[i] = blob[i]
	}
	pr_dig := digest_to_owned_slice(compute_raw_sha256_for_test(partial_rec))
	defer {
		unsafe { pr_dig.free() }
	}
	if mut z := open_zone_table(partial_rec, pr_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	// Valid digest over corrupted transition old_offset_sec -> rejected after decode with clean rollback.
	mut bad_chain := copy_rome_fixture()
	defer {
		unsafe { bad_chain.free() }
	}
	// First transition old_offset_sec lives at offset 36 + 11 + 5 + 8 = 60..64.
	bad_chain[63] ^= u8(0x01)
	bc_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_chain))
	defer {
		unsafe { bc_dig.free() }
	}
	if mut z := open_zone_table(bad_chain, bc_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_transition
		errors.destroy_error(err)
	}
}

fn test_extreme_horizon_and_in_zone_offset_boundaries() {
	empty := []ZoneTransition{}
	// Exact min_horizon_utc and max_horizon_utc endpoints succeed.
	mut z_ext := new_zone_table('Test/Extreme', '2026a', min_horizon_utc, max_horizon_utc,
		0, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_ext.destroy()
	}
	assert z_ext.is_in_horizon(min_horizon_utc)
	assert z_ext.is_in_horizon(max_horizon_utc - 1)
	assert !z_ext.is_in_horizon(min_horizon_utc - 1)
	assert !z_ext.is_in_horizon(max_horizon_utc)
	assert must_offset_utc(&z_ext, min_horizon_utc) == 0
	assert must_offset_utc(&z_ext, max_horizon_utc - 1) == 0

	// in_zone accepts +/-1439 minutes (+/-86340s) and rejects +/-1440 minutes (+/-86400s).
	ts := bclock.new_timestamp(0, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut z_max_ok := new_zone_table('Test/P1439', '2026a', -100, 100, 86340, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_max_ok.destroy()
	}
	p_ok := z_max_ok.in_zone(ts) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert p_ok.offset_minutes() == 1439

	mut z_min_ok := new_zone_table('Test/M1439', '2026a', -100, 100, -86340, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_min_ok.destroy()
	}
	m_ok := z_min_ok.in_zone(ts) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert m_ok.offset_minutes() == -1439

	mut z_over := new_zone_table('Test/P1440', '2026a', -100, 100, 86400, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_over.destroy()
	}
	if _ := z_over.in_zone(ts) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}
}

fn compute_raw_sha256_for_test(data []u8) [32]u8 {
	return kbytes.sha256(data)
}

fn test_transition_at_from_utc_and_negative_epochs() {
	mut trs := []ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	// Transition exactly at from_utc (negative Unix epoch) and another at negative epoch.
	trs[0] = ZoneTransition{
		utc_sec:        -86400
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	trs[1] = ZoneTransition{
		utc_sec:        -3600
		old_offset_sec: 3600
		new_offset_sec: -18000
	}
	mut z := new_zone_table('Test/Neg', '1970a', -86400, 86400, 0, trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z.destroy()
	}
	assert must_offset_utc(&z, -86400) == 3600
	assert must_offset_utc(&z, -3601) == 3600
	assert must_offset_utc(&z, -3600) == -18000
	assert must_offset_utc(&z, 0) == -18000
}

fn test_in_zone_and_non_minute_offset() {
	empty := []ZoneTransition{}
	mut lmt := new_zone_table('Europe/Rome', '1893a', -2500000000, -2400000000, 2998, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		lmt.destroy()
	}
	assert must_offset_utc(&lmt, -2450000000) == 2998
	ts := bclock.new_timestamp(-2450000000, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := lmt.in_zone(ts) {
		assert false
	} else {
		assert errors.code_of(err) == err_non_minute_offset
		errors.destroy_error(err)
	}
	if _ := lmt.offset_at(bclock.Timestamp{}) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_input
		errors.destroy_error(err)
	}

	// Minute-aligned zone succeeds in_zone.
	rome_bytes := copy_rome_fixture()
	defer {
		unsafe { rome_bytes.free() }
	}
	rome_dig := parse_digest_hex(rome_2026_sha256) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rome_dig_slice := digest_to_owned_slice(rome_dig)
	defer {
		unsafe { rome_dig_slice.free() }
	}
	mut rome := open_zone_table(rome_bytes, rome_dig_slice, 4) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	summer_utc := bclock.parse('2026-07-01T12:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	rendered := must_in_zone_rfc3339(&rome, summer_utc)
	defer {
		unsafe { rendered.free() }
	}
	assert rendered == '2026-07-01T14:00:00+02:00'
}

fn test_digest_hex_helpers() {
	d := parse_digest_hex(rome_2026_sha256) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rendered := digest_hex(d)
	defer {
		unsafe { rendered.free() }
	}
	assert rendered == rome_2026_sha256
	if _ := parse_digest_hex('abcd') {
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		errors.destroy_error(err)
	}
	if _ := parse_digest_hex('zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz') {
		assert false
	} else {
		assert errors.code_of(err) == err_digest_mismatch
		errors.destroy_error(err)
	}
}

fn build_zone_returning_result(fail bool) !ZoneTable {
	mut trs := []ZoneTransition{len: 1}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	if fail {
		return new_zone_table('', '2026a', 1767225600, 1798761600, 3600, trs)
	}
	return new_zone_table('Europe/Rome', '2026a', 1767225600, 1798761600, 3600, trs)
}

// Explicit LSan probe for vlang/v#33697: ZoneTable carrying digest [32]u8 across
// Result returns, error paths, file persistence, and idempotent destroy().
fn test_lsan_probe_zone_table_digest_and_file_roundtrip() {
	if mut bad := build_zone_returning_result(true) {
		bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	mut z := build_zone_returning_result(false) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z.destroy()
	}
	d := z.digest()
	assert d[0] != 0 || d[1] != 0
	blob := z.encode() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { blob.free() }
	}
	dig_slice := digest_to_owned_slice(d)
	defer {
		unsafe { dig_slice.free() }
	}

	// File-backed round-trip using os.temp_dir() + os.path_separator (never os.join_path).
	tmp_dir := os.temp_dir()
	defer {
		unsafe { tmp_dir.free() }
	}
	pid := os.getpid()
	file_path := '${tmp_dir}${os.path_separator}radoxv_calendar_rtz1_${pid}.bin'
	defer {
		os.rm(file_path) or { errors.destroy_error(err) }
		unsafe { file_path.free() }
	}
	os.write_file_array(file_path, blob) or {
		errors.destroy_error(err)
		assert false
		return
	}
	loaded := os.read_bytes(file_path) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { loaded.free() }
	}
	mut z2 := open_zone_table(loaded, dig_slice, 4) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert z2.digest() == d
	assert z2.name() == 'Europe/Rome'
	z2.destroy()
	z2.destroy()
}

fn test_defensive_boundaries_rtz1_metadata_and_rfc3339_in_zone() {
	// 1. Extreme min_horizon_utc / max_horizon_utc RTZ1 encode + open_zone_table round-trip (signed i64 bit-exact).
	mut trs := []ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = ZoneTransition{
		utc_sec:        min_horizon_utc
		old_offset_sec: -86400
		new_offset_sec: 86340
	}
	trs[1] = ZoneTransition{
		utc_sec:        max_horizon_utc - 1
		old_offset_sec: 86340
		new_offset_sec: -86340
	}
	mut z_ext := new_zone_table('Test/Signed64', '2026a', min_horizon_utc, max_horizon_utc,
		-86400, trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_ext.destroy()
	}
	ext_blob := z_ext.encode() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { ext_blob.free() }
	}
	ext_dig := digest_to_owned_slice(z_ext.digest())
	defer {
		unsafe { ext_dig.free() }
	}
	mut z_ext2 := open_zone_table(ext_blob, ext_dig, 2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_ext2.destroy()
	}
	assert z_ext2.from_utc() == min_horizon_utc
	assert z_ext2.until_utc() == max_horizon_utc
	assert z_ext2.initial_offset_sec() == -86400
	assert must_offset_utc(&z_ext2, min_horizon_utc) == 86340
	assert must_offset_utc(&z_ext2, max_horizon_utc - 1) == -86340

	// 2. Empty payload with matching SHA-256 fails closed with err_invalid_table.
	empty_bytes := []u8{}
	empty_dig := digest_to_owned_slice(compute_raw_sha256_for_test(empty_bytes))
	defer {
		unsafe { empty_dig.free() }
	}
	if mut z := open_zone_table(empty_bytes, empty_dig, 0) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_table
		errors.destroy_error(err)
	}

	// 3. Matching-digest corrupted name_len==0, release_len==0, and embedded NUL/non-ASCII in name (LSan rollback).
	mut bad_nlen := copy_rome_fixture()
	defer {
		unsafe { bad_nlen.free() }
	}
	bad_nlen[28] = 0
	bad_nlen[29] = 0
	bn_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_nlen))
	defer {
		unsafe { bn_dig.free() }
	}
	if mut z := open_zone_table(bad_nlen, bn_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	mut bad_rlen := copy_rome_fixture()
	defer {
		unsafe { bad_rlen.free() }
	}
	bad_rlen[30] = 0
	bad_rlen[31] = 0
	br_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_rlen))
	defer {
		unsafe { br_dig.free() }
	}
	if mut z := open_zone_table(bad_rlen, br_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	mut bad_nul_name := copy_rome_fixture()
	defer {
		unsafe { bad_nul_name.free() }
	}
	// Replace byte inside zone name ('Europe/Rome' starts at offset 36) with NUL -> exercises defer free rollback.
	bad_nul_name[40] = 0
	bnul_dig := digest_to_owned_slice(compute_raw_sha256_for_test(bad_nul_name))
	defer {
		unsafe { bnul_dig.free() }
	}
	if mut z := open_zone_table(bad_nul_name, bnul_dig, 4) {
		z.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	// 4. Invalid leap second rejected by base.clock.parse with 0 error leak; negative non-minute and -86400s rejected by in_zone.
	if _ := bclock.parse('2026-06-30T23:59:60Z') {
		assert false
	} else {
		errors.destroy_error(err)
	}
	ts_unk := bclock.parse('2026-06-30T12:00:00.123-00:00') or {
		errors.destroy_error(err)
		assert false
		return
	}
	empty_trs := []ZoneTransition{}
	mut z_neg_lmt := new_zone_table('Test/NegLMT', '1890a', 1767225600, 1798761600, -2998,
		empty_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_neg_lmt.destroy()
	}
	if _ := z_neg_lmt.in_zone(ts_unk) {
		assert false
	} else {
		assert errors.code_of(err) == err_non_minute_offset
		errors.destroy_error(err)
	}
	mut z_m1440 := new_zone_table('Test/M1440', '2026a', 1767225600, 1798761600, -86400,
		empty_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_m1440.destroy()
	}
	if _ := z_m1440.in_zone(ts_unk) {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_zone
		errors.destroy_error(err)
	}

	// Preserves UTC instant, fractional digits, and renders +/-23:59 accurately in_zone.
	mut z_p1439 := new_zone_table('Test/P2359', '2026a', 1767225600, 1798761600, 86340,
		empty_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_p1439.destroy()
	}
	loc_p := z_p1439.in_zone(ts_unk) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert loc_p.equals_instant(ts_unk)
	assert loc_p.frac_digits() == 3
	rendered_p := loc_p.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { rendered_p.free() }
	}
	assert rendered_p == '2026-07-01T11:59:00.123+23:59'
}

struct CalendarTsanArg {
mut:
	zone_ptr  voidptr = unsafe { nil }
	worker_id int
	ok        bool
}

fn calendar_tsan_worker(raw voidptr) bool {
	mut arg := unsafe { &CalendarTsanArg(raw) }
	zone := unsafe { &ZoneTable(arg.zone_ptr) }
	for i := 0; i < 32; i++ {
		utc := i64(1774745980) + i64((arg.worker_id * 17 + i) * 3600)
		off := zone.offset_at_utc(utc) or {
			errors.destroy_error(err)
			return false
		}
		if off != 3600 && off != 7200 {
			return false
		}
		ts := bclock.new_timestamp(utc, 0, 0, .utc_z, 0, .manual) or {
			errors.destroy_error(err)
			return false
		}
		off_ts := zone.offset_at(ts) or {
			errors.destroy_error(err)
			return false
		}
		if off_ts != off {
			return false
		}
		loc := zone.in_zone(ts) or {
			errors.destroy_error(err)
			return false
		}
		if !loc.equals_instant(ts) {
			return false
		}
	}
	arg.ok = true
	return true
}

fn test_concurrent_zone_table_reads_tsan() {
	mut rome_bytes := copy_rome_fixture()
	defer {
		unsafe { rome_bytes.free() }
	}
	dig := kbytes.sha256(rome_bytes)
	mut dig_slice := []u8{len: 32, cap: 32}
	defer {
		unsafe { dig_slice.free() }
	}
	for i in 0 .. 32 {
		dig_slice[i] = dig[i]
	}
	mut rome := &ZoneTable{}
	unsafe {
		*rome = open_zone_table(rome_bytes, dig_slice, 4) or {
			free(rome)
			errors.destroy_error(err)
			assert false
			return
		}
	}
	defer {
		rome.destroy()
		unsafe { free(rome) }
	}
	worker_count := 4
	mut args := []CalendarTsanArg{len: worker_count, cap: worker_count}
	defer {
		unsafe { args.free() }
	}
	for i := 0; i < worker_count; i++ {
		args[i] = CalendarTsanArg{
			zone_ptr:  voidptr(rome)
			worker_id: i
		}
	}
	mut threads := []thread bool{cap: worker_count}
	for i := 0; i < worker_count; i++ {
		threads << spawn calendar_tsan_worker(voidptr(unsafe { &args[i] }))
	}
	mut results := threads.wait()
	defer {
		unsafe {
			threads.free()
			results.free()
		}
	}
	assert results.len == worker_count
	for i := 0; i < worker_count; i++ {
		assert results[i] && args[i].ok
	}
}
