module main

import base.clock as bclock
import base.errors
import calendar
import drift_v
import kernels.bytes as kbytes
import x.json2

const drift_rome_2026_rtz1 = [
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

const drift_lord_howe_2026_rtz1 = [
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

fn copy_core_rome_rtz1() []u8 {
	arr := drift_rome_2026_rtz1
	mut out := []u8{len: arr.len}
	for i := 0; i < arr.len; i++ {
		out[i] = arr[i]
	}
	return out
}

fn copy_core_lh_rtz1() []u8 {
	arr := drift_lord_howe_2026_rtz1
	mut out := []u8{len: arr.len}
	for i := 0; i < arr.len; i++ {
		out[i] = arr[i]
	}
	return out
}

fn core_digest_slice(d [32]u8) []u8 {
	mut out := []u8{len: 32}
	for i := 0; i < 32; i++ {
		out[i] = d[i]
	}
	return out
}

fn core_offset_utc_i64(z &calendar.ZoneTable, t_utc i64) !i64 {
	off := z.offset_at_utc(t_utc)!
	return i64(off)
}

fn core_bytes_equal(a []u8, b []u8) bool {
	if a.len != b.len {
		return false
	}
	for i := 0; i < a.len; i++ {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

fn run_calendar_core_case(mut ctx drift_v.DriftContext, case_id string) ! {
	op := ctx.when_str(case_id, 'operation')!
	mut ok := true
	mut err_code := ''
	mut category := ''
	mut int_out := i64(0)
	mut int_sec := i64(0)
	mut bool_out := false
	mut bool_sec := false
	mut text_out := ''
	defer {
		unsafe {
			if err_code != '' {
				err_code.free()
			}
			if text_out != '' {
				text_out.free()
			}
		}
	}

	match op {
		'zone_zero_uninitialized' {
			mut z := calendar.ZoneTable{}
			if _ := core_offset_utc_i64(&z, 0) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			bool_out = !z.is_initialized() && !z.is_in_horizon(0)
			z.destroy()
		}
		'zone_open_rome_2026' {
			expected_hex := ctx.when_str(case_id, 'text_arg')!
			blob := copy_core_rome_rtz1()
			defer {
				unsafe { blob.free() }
			}
			dig := calendar.parse_digest_hex(expected_hex)!
			dig_slice := core_digest_slice(dig)
			defer {
				unsafe { dig_slice.free() }
			}
			mut z := calendar.open_zone_table(blob, dig_slice, 8)!
			defer {
				z.destroy()
			}
			int_out = core_offset_utc_i64(&z, 1774745999)!
			int_sec = core_offset_utc_i64(&z, 1774746000)!
			text_out = '${z.name()}@${z.release()}'
			got_hex := calendar.digest_hex(z.digest())
			defer {
				unsafe { got_hex.free() }
			}
			re_encoded := z.encode()!
			defer {
				unsafe { re_encoded.free() }
			}
			bool_out = got_hex == expected_hex && z.transition_count() == 2
				&& core_bytes_equal(blob, re_encoded)
		}
		'zone_open_lord_howe_2026' {
			expected_hex := ctx.when_str(case_id, 'text_arg')!
			blob := copy_core_lh_rtz1()
			defer {
				unsafe { blob.free() }
			}
			dig := calendar.parse_digest_hex(expected_hex)!
			dig_slice := core_digest_slice(dig)
			defer {
				unsafe { dig_slice.free() }
			}
			mut z := calendar.open_zone_table(blob, dig_slice, 8)!
			defer {
				z.destroy()
			}
			int_out = core_offset_utc_i64(&z, 1791041399)!
			int_sec = core_offset_utc_i64(&z, 1791041400)!
			text_out = '${z.name()}@${z.release()}'
		}
		'zone_horizon_expiration' {
			from_utc := ctx.when_int(case_id, 'int_input')!
			until_utc := ctx.when_int(case_id, 'int_arg')!
			empty := []calendar.ZoneTransition{}
			mut z := calendar.new_zone_table('UTC', '2026a', from_utc, until_utc, 0, empty)!
			defer {
				z.destroy()
			}
			if _ := core_offset_utc_i64(&z, until_utc) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut before_expired := false
			if _ := core_offset_utc_i64(&z, from_utc - 1) {
			} else {
				before_expired = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
			o_start := core_offset_utc_i64(&z, from_utc)!
			o_last := core_offset_utc_i64(&z, until_utc - 1)!
			bool_out = before_expired && o_start == 0 && o_last == 0
			bool_sec = z.is_in_horizon(from_utc) && !z.is_in_horizon(until_utc)
		}
		'zone_corrupted_digest' {
			mut blob := copy_core_rome_rtz1()
			defer {
				unsafe { blob.free() }
			}
			dig := kbytes.sha256(blob)
			dig_slice := core_digest_slice(dig)
			defer {
				unsafe { dig_slice.free() }
			}
			blob[12] ^= u8(1)
			if mut z := calendar.open_zone_table(blob, dig_slice, 4) {
				z.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut short_dig := []u8{len: 8}
			defer {
				unsafe { short_dig.free() }
			}
			if mut z2 := calendar.open_zone_table(blob, short_dig, 4) {
				z2.destroy()
			} else {
				bool_out = errors.code_of(err) == calendar.err_digest_mismatch
				errors.destroy_error(err)
			}
		}
		'zone_limit_and_malformed' {
			max_tr := int(ctx.when_int(case_id, 'int_limit')!)
			blob := copy_core_rome_rtz1()
			defer {
				unsafe { blob.free() }
			}
			dig := core_digest_slice(kbytes.sha256(blob))
			defer {
				unsafe { dig.free() }
			}
			if mut z := calendar.open_zone_table(blob, dig, max_tr) {
				z.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut bad := copy_core_rome_rtz1()
			defer {
				unsafe { bad.free() }
			}
			bad[0] = `X`
			bad_dig := core_digest_slice(kbytes.sha256(bad))
			defer {
				unsafe { bad_dig.free() }
			}
			if mut z2 := calendar.open_zone_table(bad, bad_dig, 4) {
				z2.destroy()
			} else {
				bool_out = errors.code_of(err) == calendar.err_invalid_table
				errors.destroy_error(err)
			}
		}
		'zone_invalid_horizon_meta' {
			empty := []calendar.ZoneTransition{}
			if mut z := calendar.new_zone_table('UTC', '2026a', 500, 500, 0, empty) {
				z.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			if mut z2 := calendar.new_zone_table('', '2026a', 0, 100, 0, empty) {
				z2.destroy()
			} else {
				bool_out = errors.code_of(err) == calendar.err_invalid_zone
				errors.destroy_error(err)
			}
		}
		'zone_invalid_transitions' {
			mut trs := []calendar.ZoneTransition{len: 2}
			defer {
				unsafe { trs.free() }
			}
			// Unsorted timestamps.
			trs[0] = calendar.ZoneTransition{
				utc_sec:        200
				old_offset_sec: 0
				new_offset_sec: 3600
			}
			trs[1] = calendar.ZoneTransition{
				utc_sec:        150
				old_offset_sec: 3600
				new_offset_sec: 0
			}
			if mut z := calendar.new_zone_table('Test/Z', '2026a', 100, 300, 0, trs) {
				z.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			// Zero-delta transition.
			mut tr1 := []calendar.ZoneTransition{len: 1}
			defer {
				unsafe { tr1.free() }
			}
			tr1[0] = calendar.ZoneTransition{
				utc_sec:        150
				old_offset_sec: 3600
				new_offset_sec: 3600
			}
			if mut z2 := calendar.new_zone_table('Test/Z', '2026a', 100, 300, 3600, tr1) {
				z2.destroy()
			} else {
				bool_out = errors.code_of(err) == calendar.err_invalid_transition
				errors.destroy_error(err)
			}
			// Discontinuous offset chain.
			tr1[0] = calendar.ZoneTransition{
				utc_sec:        150
				old_offset_sec: 7200
				new_offset_sec: 3600
			}
			if mut z3 := calendar.new_zone_table('Test/Z', '2026a', 100, 300, 0, tr1) {
				z3.destroy()
			} else {
				bool_sec = errors.code_of(err) == calendar.err_invalid_transition
				errors.destroy_error(err)
			}
		}
		'zone_negative_epoch' {
			t0 := ctx.when_int(case_id, 'int_input')!
			t1 := ctx.when_int(case_id, 'int_arg')!
			mut trs := []calendar.ZoneTransition{len: 2}
			defer {
				unsafe { trs.free() }
			}
			trs[0] = calendar.ZoneTransition{
				utc_sec:        t0
				old_offset_sec: 0
				new_offset_sec: 3600
			}
			trs[1] = calendar.ZoneTransition{
				utc_sec:        t1
				old_offset_sec: 3600
				new_offset_sec: -18000
			}
			mut z := calendar.new_zone_table('Test/Neg', '1970a', t0, 86400, 0, trs)!
			defer {
				z.destroy()
			}
			int_out = core_offset_utc_i64(&z, t0)!
			int_sec = core_offset_utc_i64(&z, t1)!
		}
		'zone_in_zone_non_minute' {
			lmt_off := i32(ctx.when_int(case_id, 'int_input')!)
			empty := []calendar.ZoneTransition{}
			mut lmt := calendar.new_zone_table('Europe/Rome', '1893a', -2500000000, -2400000000,
				lmt_off, empty)!
			defer {
				lmt.destroy()
			}
			ts := bclock.new_timestamp(-2450000000, 0, 0, .utc_z, 0, .manual)!
			if _ := lmt.in_zone(ts) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			blob := copy_core_rome_rtz1()
			defer {
				unsafe { blob.free() }
			}
			dig := core_digest_slice(kbytes.sha256(blob))
			defer {
				unsafe { dig.free() }
			}
			mut rome := calendar.open_zone_table(blob, dig, 4)!
			defer {
				rome.destroy()
			}
			summer := bclock.parse('2026-07-01T12:00:00Z')!
			loc := rome.in_zone(summer)!
			text_out = loc.format_rfc3339()!
		}
		else {
			return error('unsupported operation: ${op}')
		}
	}

	mut obs_map := map[string]json2.Any{}
	obs_map['ok'] = json2.Any(ok)
	obs_map['error_code'] = json2.Any(err_code)
	obs_map['category'] = json2.Any(category)
	obs_map['int_output'] = json2.Any(int_out)
	obs_map['int_secondary'] = json2.Any(int_sec)
	obs_map['bool_output'] = json2.Any(bool_out)
	obs_map['bool_secondary'] = json2.Any(bool_sec)
	obs_map['text_output'] = json2.Any(text_out)
	obs := json2.Any(obs_map).json_str()
	defer {
		unsafe {
			obs_map.free()
			obs.free()
		}
	}
	ctx.check_projection(case_id, obs)!
	if !ctx.in_mutation {
		payload := json2.decode[json2.Any](obs)!
		ctx.record_observation_with_writes(case_id, payload, []string{})
	}
}

fn test_calendar_core_contract() ! {
	cases := [
		'zone-zero-value-uninitialized-rejected',
		'zone-open-rome-2026-sha256-verified',
		'zone-open-lord-howe-2026-30min-dst',
		'zone-horizon-half-open-expiration',
		'zone-open-corrupted-digest-rejected',
		'zone-open-excess-transitions-and-malformed-rejected',
		'zone-invalid-horizon-and-metadata-rejected',
		'zone-invalid-transitions-rejected',
		'zone-negative-epoch-and-transition-at-from-utc',
		'zone-in-zone-and-non-minute-offset-rejected',
	]
	defer {
		unsafe { cases.free() }
	}
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'calendar-core'
		test:     'tools.drift.tests.calendar_core_drift_test#test_calendar_core_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_calendar_core_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
