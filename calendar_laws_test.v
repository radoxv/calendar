module calendar

import base.errors

fn linear_offset_oracle(initial_offset_sec i32, transitions []ZoneTransition, t_utc i64) i32 {
	mut off := initial_offset_sec
	for i := 0; i < transitions.len; i++ {
		if transitions[i].utc_sec <= t_utc {
			off = transitions[i].new_offset_sec
		} else {
			break
		}
	}
	return off
}

fn check_offset_matches_oracle(z &ZoneTable, initial i32, trs []ZoneTransition, t_utc i64) {
	got := z.offset_at_utc(t_utc) or {
		errors.destroy_error(err)
		assert false
		return
	}
	want := linear_offset_oracle(initial, trs, t_utc)
	assert got == want
}

fn test_law_binary_search_matches_linear_oracle_dense_tables() {
	counts := [0, 1, 2, 7, 16, 63, 256, 1000]!
	for ci := 0; ci < counts.len; ci++ {
		n := counts[ci]
		from_utc := i64(-500_000_000)
		step := i64(1_000_000)
		until_utc := from_utc + i64(n + 2) * step
		mut trs := []ZoneTransition{}
		if n > 0 {
			trs = []ZoneTransition{len: n}
		}
		mut cur := i32(-18000)
		for i := 0; i < n; i++ {
			next_off := if i % 3 == 0 {
				i32(-14400)
			} else if i % 3 == 1 {
				i32(-16200)
			} else {
				i32(-18000)
			}
			trs[i] = ZoneTransition{
				utc_sec:        from_utc + i64(i + 1) * step
				old_offset_sec: cur
				new_offset_sec: next_off
			}
			cur = next_off
		}
		mut z := new_zone_table('Law/Dense', '2026a', from_utc, until_utc, -18000, trs) or {
			errors.destroy_error(err)
			if trs.cap > 0 {
				unsafe { trs.free() }
			}
			assert false
			return
		}
		check_offset_matches_oracle(&z, -18000, trs, from_utc)
		check_offset_matches_oracle(&z, -18000, trs, until_utc - 1)
		for i := 0; i < n; i++ {
			t := trs[i].utc_sec
			check_offset_matches_oracle(&z, -18000, trs, t - 1)
			check_offset_matches_oracle(&z, -18000, trs, t)
			check_offset_matches_oracle(&z, -18000, trs, t + 1)
		}
		assert !z.is_in_horizon(from_utc - 1)
		assert !z.is_in_horizon(until_utc)
		z.destroy()
		if trs.cap > 0 {
			unsafe { trs.free() }
		}
	}
}

fn test_law_encode_open_roundtrip_and_single_bit_tamper_rejection() {
	mut trs := []ZoneTransition{len: 3}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = ZoneTransition{
		utc_sec:        -10000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	trs[1] = ZoneTransition{
		utc_sec:        0
		old_offset_sec: 7200
		new_offset_sec: 5400
	}
	trs[2] = ZoneTransition{
		utc_sec:        50000
		old_offset_sec: 5400
		new_offset_sec: 3600
	}

	mut z := new_zone_table('Law/RoundTrip', '2026a', -20000, 100000, 3600, trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z.destroy()
	}

	blob := z.encode() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { blob.free() }
	}
	dig := z.digest()
	mut dig_slice := []u8{len: 32}
	defer {
		unsafe { dig_slice.free() }
	}
	for i := 0; i < 32; i++ {
		dig_slice[i] = dig[i]
	}

	mut z2 := open_zone_table(blob, dig_slice, 3) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z2.destroy()
	}
	assert z2.digest() == dig
	blob2 := z2.encode() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { blob2.free() }
	}
	assert blob2.len == blob.len
	for i := 0; i < blob.len; i++ {
		assert blob2[i] == blob[i]
	}

	// Single-bit tamper law across every byte in blob.
	mut mutated := []u8{len: blob.len}
	defer {
		unsafe { mutated.free() }
	}
	for i := 0; i < blob.len; i++ {
		mutated[i] = blob[i]
	}
	for byte_idx := 0; byte_idx < mutated.len; byte_idx++ {
		mutated[byte_idx] ^= u8(0x80)
		if mut bad := open_zone_table(mutated, dig_slice, 3) {
			bad.destroy()
			assert false
		} else {
			assert errors.code_of(err) == err_digest_mismatch
			errors.destroy_error(err)
		}
		mutated[byte_idx] ^= u8(0x80)
	}
}
