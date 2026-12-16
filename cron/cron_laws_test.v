module cron

import base.clock as bclock
import base.errors
import calendar

// Brute-force minute-by-minute reference oracle implementing exact first-ambiguous
// civil semantics: a local minute matches at t only if t is the earliest UTC minute
// mapping to that local wall-clock instant within the table horizon.
fn brute_force_next_hourly_first_ambiguous(z &calendar.ZoneTable, target_min int, after_utc i64, until_utc i64) ?i64 {
	mut t := after_utc - (after_utc % 60) + 60
	if after_utc < 0 && after_utc % 60 != 0 {
		t = after_utc - (after_utc % 60)
	}
	from_utc := z.from_utc()
	for t < until_utc {
		off := z.offset_at_utc(t) or {
			errors.destroy_error(err)
			return none
		}
		local_sec := t + i64(off)
		mut rem := local_sec % 3600
		if rem < 0 {
			rem += 3600
		}
		if rem == i64(target_min) * 60 {
			// Verify no earlier UTC minute in [from_utc, t) mapped to the exact same local_sec
			// across the full supported +/-1439-minute offset span (172680s <= 172800s).
			mut earlier_exists := false
			min_scan := if t > min_i64 + 172800 { t - 172800 } else { min_i64 }
			mut scan := if min_scan > from_utc { min_scan } else { from_utc }
			mut s_rem := scan % 60
			if s_rem < 0 {
				s_rem += 60
			}
			if s_rem != 0 {
				scan += 60 - s_rem
			}
			for scan < t {
				s_off := z.offset_at_utc(scan) or {
					errors.destroy_error(err)
					break
				}
				if scan + i64(s_off) == local_sec {
					earlier_exists = true
					break
				}
				scan += 60
			}
			if !earlier_exists {
				return t
			}
		}
		t += 60
	}
	return none
}

fn test_law_monotonicity_and_subhorizon_consistency() {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	trs[1] = calendar.ZoneTransition{
		utc_sec:        1792890000
		old_offset_sec: 7200
		new_offset_sec: 3600
	}
	mut z := calendar.new_zone_table('Europe/Rome', '2026a', 1767225600, 1798761600, 3600,
		trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z.destroy()
	}

	h_full := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}
	h_sub := Horizon{
		from_utc:        1774569600 // 2026-03-27T00:00:00Z
		until_utc:       1775001600 // 2026-04-01T00:00:00Z
		max_transitions: 4
		max_candidates:  400
	}

	mut bs_full := compile('15 */2 * * *', &z, h_full, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_full.destroy()
	}
	mut bs_sub := compile('15 */2 * * *', &z, h_sub, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_sub.destroy()
	}

	mut cur := bclock.new_timestamp(h_sub.from_utc, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut count := 0
	for {
		n_sub := bs_sub.next_after(cur) or {
			assert errors.code_of(err) == calendar.err_zone_expired
			errors.destroy_error(err)
			break
		}
		n_full := bs_full.next_after(cur) or {
			errors.destroy_error(err)
			assert false
			return
		}
		assert n_sub.unix_seconds() > cur.unix_seconds()
		assert n_sub.unix_seconds() < h_sub.until_utc
		assert n_sub.equals_instant(n_full)
		assert n_sub.offset_minutes() == n_full.offset_minutes()
		cur = n_sub
		count++
	}
	// 5 days * 12 runs/day minus 1 skipped gap run (2026-03-29 02:15) = 59 runs.
	assert count == 59
}

fn test_law_hourly_matches_brute_force_oracle_across_30min_dst() {
	mut trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { trs.free() }
	}
	// Australia/Lord_Howe 30-min spring-forward at 2026-10-03T15:30:00Z (+10:30 -> +11:00).
	trs[0] = calendar.ZoneTransition{
		utc_sec:        1791041400
		old_offset_sec: 37800
		new_offset_sec: 39600
	}
	from_utc := i64(1791028800) // 2026-10-03T12:00:00Z
	until_utc := i64(1791057600) // 2026-10-03T20:00:00Z
	mut z := calendar.new_zone_table('Australia/Lord_Howe', '2026a', from_utc, until_utc,
		37800, trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z.destroy()
	}

	h := Horizon{
		from_utc:        from_utc
		until_utc:       until_utc
		max_transitions: 2
		max_candidates:  64
	}
	mut bs := compile('15 * * * *', &z, h, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs.destroy()
	}

	mut cur := bclock.new_timestamp(from_utc, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	for {
		oracle := brute_force_next_hourly_first_ambiguous(&z, 15, cur.unix_seconds(),
			until_utc)
		if got := bs.next_after(cur) {
			want := oracle or {
				assert false
				return
			}
			assert got.unix_seconds() == want
			cur = got
		} else {
			assert errors.code_of(err) == calendar.err_zone_expired
			errors.destroy_error(err)
			assert oracle == none
			break
		}
	}

	// Also verify the first-ambiguous brute-force oracle across Europe/Rome 60-min fall-back.
	mut fb_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { fb_trs.free() }
	}
	fb_trs[0] = calendar.ZoneTransition{
		utc_sec:        1792890000 // 2026-10-25T01:00:00Z (+7200 -> +3600)
		old_offset_sec: 7200
		new_offset_sec: 3600
	}
	fb_from := i64(1792882800) // 2026-10-24T23:00:00Z
	fb_until := i64(1792900800) // 2026-10-25T04:00:00Z
	mut z_fb := calendar.new_zone_table('Europe/Rome', '2026a', fb_from, fb_until, 7200,
		fb_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_fb.destroy()
	}
	mut bs_fb := compile('30 * * * *', &z_fb, Horizon{
		from_utc:        fb_from
		until_utc:       fb_until
		max_transitions: 2
		max_candidates:  64
	}, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_fb.destroy()
	}
	mut fb_cur := bclock.new_timestamp(fb_from, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut fb_runs := 0
	for {
		oracle := brute_force_next_hourly_first_ambiguous(&z_fb, 30, fb_cur.unix_seconds(),
			fb_until)
		if got := bs_fb.next_after(fb_cur) {
			want := oracle or {
				assert false
				return
			}
			assert got.unix_seconds() == want
			fb_cur = got
			fb_runs++
		} else {
			assert errors.code_of(err) == calendar.err_zone_expired
			errors.destroy_error(err)
			assert oracle == none
			break
		}
	}
	// 5 UTC hours across 1-hour fall-back = 4 distinct civil :30 occurrences (02:30 fires once, not twice).
	assert fb_runs == 4
}

fn test_law_first_divergence_symmetry_and_reflexivity() {
	mut trs_a := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { trs_a.free() }
	}
	trs_a[0] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	mut trs_b := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { trs_b.free() }
	}
	trs_b[0] = calendar.ZoneTransition{
		utc_sec:        1775350800 // 1 week later
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	mut za := calendar.new_zone_table('Europe/Rome', '2026a', 1767225600, 1798761600,
		3600, trs_a) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		za.destroy()
	}
	mut zb := calendar.new_zone_table('Europe/Rome', '2026b', 1767225600, 1798761600,
		3600, trs_b) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zb.destroy()
	}

	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}
	start := bclock.parse('2026-03-20T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}

	// Reflexivity: comparing an edition with itself never diverges.
	self_rep := first_divergence('0 9 * * *', &za, &za, h, .shift_forward_and_first_ambiguous,
		start, 30) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert self_rep.status == .agreed

	// Symmetry: swapping (a, b) yields identical divergence_index with swapped timestamps.
	ab := first_divergence('0 9 * * *', &za, &zb, h, .shift_forward_and_first_ambiguous,
		start, 30) or {
		errors.destroy_error(err)
		assert false
		return
	}
	ba := first_divergence('0 9 * * *', &zb, &za, h, .shift_forward_and_first_ambiguous,
		start, 30) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ab.status == .diverged && ba.status == .diverged
	assert ab.divergence_index == ba.divergence_index
	assert ab.a_timestamp.equals_instant(ba.b_timestamp)
	assert ab.b_timestamp.equals_instant(ba.a_timestamp)
}
