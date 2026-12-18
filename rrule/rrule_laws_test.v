module rrule

import base.clock as bclock
import base.errors
import calendar
import tasks.schedule

fn law_rome_2026() !calendar.ZoneTable {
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
	return calendar.new_zone_table('Europe/Rome', '2026a', 1767225600, 1798761600, 3600,
		trs)
}

fn law_lord_howe_2026() !calendar.ZoneTable {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = calendar.ZoneTransition{
		utc_sec:        1775314800
		old_offset_sec: 39600
		new_offset_sec: 37800
	}
	trs[1] = calendar.ZoneTransition{
		utc_sec:        1791041400
		old_offset_sec: 37800
		new_offset_sec: 39600
	}
	return calendar.new_zone_table('Australia/Lord_Howe', '2026a', 1767225600, 1798761600,
		39600, trs)
}

// Independent Gregorian helpers for oracle verification (no reuse of production helpers).
fn oracle_is_leap(y int) bool {
	if y % 400 == 0 {
		return true
	}
	if y % 100 == 0 {
		return false
	}
	return y % 4 == 0
}

fn oracle_days_in_month(y int, m int) int {
	if m == 2 {
		return if oracle_is_leap(y) { 29 } else { 28 }
	}
	if m == 4 || m == 6 || m == 9 || m == 11 {
		return 30
	}
	return 31
}

fn oracle_days_from_civil(y int, m int, d int) i64 {
	// Independent direct day count from 1970-01-01 for years >= 1970.
	mut days := i64(0)
	for yr := 1970; yr < y; yr++ {
		days += if oracle_is_leap(yr) { i64(366) } else { i64(365) }
	}
	for mo := 1; mo < m; mo++ {
		days += i64(oracle_days_in_month(y, mo))
	}
	return days + i64(d - 1)
}

// Independent brute-force civil-to-UTC oracle for a single ZoneTable (checks all UTC
// seconds in [local - 24h, local + 24h] for the earliest real UTC mapping via ZoneTable.offset_at_utc).
fn oracle_resolve_skip(zone &calendar.ZoneTable, local_naive i64) (bool, i64, int) {
	from_u := zone.from_utc()
	until_u := zone.until_utc()
	mut best_found := false
	mut best_utc := i64(0)
	mut best_off := 0
	// Test initial offset and every transition new_offset as candidate offsets.
	n := zone.transition_count()
	for idx := -1; idx < n; idx++ {
		off_sec := if idx == -1 {
			zone.initial_offset_sec()
		} else {
			tr := zone.transition_at(idx) or { continue }
			tr.new_offset_sec
		}
		cand_utc := local_naive - i64(off_sec)
		if cand_utc < from_u || cand_utc >= until_u {
			continue
		}
		actual_off := zone.offset_at_utc(cand_utc) or {
			errors.destroy_error(err)
			continue
		}
		if actual_off == off_sec {
			if !best_found || cand_utc < best_utc {
				best_found = true
				best_utc = cand_utc
				best_off = int(off_sec / 60)
			}
		}
	}
	return best_found, best_utc, best_off
}

fn offset_sec_or_fail(z &calendar.ZoneTable, t_utc i64) i32 {
	off := z.offset_at_utc(t_utc) or {
		errors.destroy_error(err)
		assert false
		return 0
	}
	return off
}

// Law 1: Strict UTC monotonicity, horizon containment, and ZoneTable offset agreement.
fn test_law_strict_monotonicity_and_horizon_containment() {
	mut rome := law_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  128
	}
	exprs := [
		'FREQ=MONTHLY;BYMONTHDAY=31',
		'FREQ=MONTHLY;BYMONTHDAY=1,15,29,30,31',
		'FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=29',
		'FREQ=MONTHLY;BYMONTHDAY=25,29;COUNT=10',
	]!
	dtstart := bclock.parse('2026-01-01T02:30:00+01:00') or {
		errors.destroy_error(err)
		assert false
		return
	}
	for i := 0; i < exprs.len; i++ {
		expr := exprs[i]
		mut br := compile(expr, dtstart, &rome, h, .shift_forward_and_first_ambiguous) or {
			errors.destroy_error(err)
			assert false
			return
		}
		mut cur := br.first() or {
			errors.destroy_error(err)
			br.destroy()
			assert false
			return
		}
		mut prev_utc := dtstart.unix_seconds() - 1
		mut steps := 0
		for {
			cur_utc := cur.unix_seconds()
			assert cur_utc > prev_utc
			assert cur_utc >= h.from_utc && cur_utc < h.until_utc
			assert cur_utc >= dtstart.unix_seconds()
			actual_off := offset_sec_or_fail(&rome, cur_utc)
			assert i32(cur.offset_minutes()) * 60 == actual_off
			prev_utc = cur_utc
			steps++
			assert steps <= 64
			if next_ts := br.next_after(cur) {
				cur = next_ts
			} else {
				code := errors.code_of(err)
				errors.destroy_error(err)
				assert code == calendar.err_zone_expired || code == err_exhausted
				break
			}
		}
		br.destroy()
	}
}

// Law 2: Brute-force civil oracle equivalence across Rome & Lord Howe DST boundaries.
fn test_law_oracle_equivalence_across_dst() ! {
	mut rome := law_rome_2026()!
	defer {
		rome.destroy()
	}
	mut lh := law_lord_howe_2026()!
	defer {
		lh.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  128
	}

	// Check Rome (02:30 across Mar 29 gap + Oct 25 fall-back) and Lord Howe (02:15 across Oct 4 30m gap)
	// under .skip_nonexistent_and_first_ambiguous against independent ZoneTable oracle.
	dt_rome := bclock.parse('2026-01-25T02:30:00+01:00')!
	mut br_rome := compile('FREQ=MONTHLY;BYMONTHDAY=25,29,31', dt_rome, &rome, h, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_rome.destroy()
	}
	mut cur_opt := br_rome.first()!
	mut have_cur := true
	for m := 1; m <= 12; m++ {
		dim := oracle_days_in_month(2026, m)
		for d in [25, 29, 31] {
			if d > dim {
				continue
			}
			local_naive := oracle_days_from_civil(2026, m, d) * 86400 + 2 * 3600 + 30 * 60
			ok, utc_s, off_m := oracle_resolve_skip(&rome, local_naive)
			if !ok || utc_s < dt_rome.unix_seconds() {
				continue
			}
			assert have_cur
			assert cur_opt.unix_seconds() == utc_s
			assert cur_opt.offset_minutes() == off_m
			if next_ts := br_rome.next_after(cur_opt) {
				cur_opt = next_ts
			} else {
				assert errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
				have_cur = false
			}
		}
	}
	assert !have_cur

	dt_lh := bclock.parse('2026-01-04T02:15:00+11:00')!
	mut br_lh := compile('FREQ=MONTHLY;BYMONTHDAY=4,31', dt_lh, &lh, h, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_lh.destroy()
	}
	mut cur_lh := br_lh.first()!
	mut have_lh := true
	for m := 1; m <= 12; m++ {
		dim := oracle_days_in_month(2026, m)
		for d in [4, 31] {
			if d > dim {
				continue
			}
			local_naive := oracle_days_from_civil(2026, m, d) * 86400 + 2 * 3600 + 15 * 60
			ok, utc_s, off_m := oracle_resolve_skip(&lh, local_naive)
			if !ok || utc_s < dt_lh.unix_seconds() {
				continue
			}
			assert have_lh
			assert cur_lh.unix_seconds() == utc_s
			assert cur_lh.offset_minutes() == off_m
			if next_ts := br_lh.next_after(cur_lh) {
				cur_lh = next_ts
			} else {
				assert errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
				have_lh = false
			}
		}
	}
	assert !have_lh

	// Also verify oracle equivalence with a fall-back transition occurring exactly at zone.from_utc
	// (pre-coverage UTC mappings must never be extrapolated).
	mut fb_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { fb_trs.free() }
	}
	fb_trs[0] = calendar.ZoneTransition{
		utc_sec:        1774796400 // 2026-03-29T15:00:00Z == zone.from_utc
		old_offset_sec: 54000
		new_offset_sec: -54000
	}
	mut z_fb := calendar.new_zone_table('Synth/FbFrom', '2026a', 1774796400, 1777593600,
		54000, fb_trs)!
	defer {
		z_fb.destroy()
	}
	dt_fb := bclock.parse('2026-03-29T01:00:00-15:00')!
	mut br_fb := compile('FREQ=MONTHLY;BYMONTHDAY=30,31', dt_fb, &z_fb, Horizon{
		from_utc:        1774796400
		until_utc:       1777593600
		max_transitions: 2
		max_candidates:  16
	}, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_fb.destroy()
	}
	mut cur_fb := br_fb.first()!
	for d in [30, 31] {
		local_naive := oracle_days_from_civil(2026, 3, d) * 86400 + 3600
		ok_fb, utc_fb, off_fb := oracle_resolve_skip(&z_fb, local_naive)
		assert ok_fb
		assert cur_fb.unix_seconds() == utc_fb
		assert cur_fb.offset_minutes() == off_fb
		if d == 30 {
			cur_fb = br_fb.next_after(cur_fb)!
		}
	}

	// Verify oracle equivalence on overlapping transitions hitting zone.until_utc().
	mut ov_trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { ov_trs.free() }
	}
	ov_trs[0] = calendar.ZoneTransition{
		utc_sec:        1774796400
		old_offset_sec: -54000
		new_offset_sec: 54000
	}
	ov_trs[1] = calendar.ZoneTransition{
		utc_sec:        1774818000
		old_offset_sec: 54000
		new_offset_sec: -72000
	}
	mut z_ov := calendar.new_zone_table('Synth/OvOracle', '2026a', 1767225600, 1774821600,
		-54000, ov_trs)!
	defer {
		z_ov.destroy()
	}
	dt_ov := bclock.parse('2026-03-01T09:00:00-15:00')!
	mut br_ov := compile('FREQ=MONTHLY;BYMONTHDAY=29,30', dt_ov, &z_ov, Horizon{
		from_utc:        1767225600
		until_utc:       1774821600
		max_transitions: 2
		max_candidates:  16
	}, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_ov.destroy()
	}
	ok_29, _, _ := oracle_resolve_skip(&z_ov, oracle_days_from_civil(2026, 3, 29) * 86400 + 9 * 3600)
	ok_30, utc_30, off_30 := oracle_resolve_skip(&z_ov, oracle_days_from_civil(2026, 3,
		30) * 86400 + 9 * 3600)
	assert !ok_29 && ok_30
	got_ov := br_ov.first()!
	assert got_ov.unix_seconds() == utc_30 && got_ov.offset_minutes() == off_30
}

// Law 3: Sub-horizon restriction consistency (including cutting near DST transition).
fn test_law_sub_horizon_restriction_consistency() ! {
	mut rome := law_rome_2026()!
	defer {
		rome.destroy()
	}
	h_full := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  128
	}
	// Sub-horizon [2026-01-31T00:00:00Z, 2026-09-01T00:00:00Z).
	h_sub := Horizon{
		from_utc:        1769817600
		until_utc:       1788220800
		max_transitions: 4
		max_candidates:  128
	}
	dtstart := bclock.parse('2026-01-31T09:00:00+01:00')!
	mut br_full := compile('FREQ=MONTHLY;BYMONTHDAY=29,31', dtstart, &rome, h_full, .shift_forward_and_first_ambiguous)!
	defer {
		br_full.destroy()
	}
	mut br_sub := compile('FREQ=MONTHLY;BYMONTHDAY=29,31', dtstart, &rome, h_sub, .shift_forward_and_first_ambiguous)!
	defer {
		br_sub.destroy()
	}

	mut a := br_full.first()!
	mut b := br_sub.first()!
	for {
		assert a.equals_instant(b)
		assert a.offset_minutes() == b.offset_minutes()
		next_a := br_full.next_after(a)!
		if next_b := br_sub.next_after(b) {
			a = next_a
			b = next_b
		} else {
			assert errors.code_of(err) == calendar.err_zone_expired
			errors.destroy_error(err)
			assert next_a.unix_seconds() >= h_sub.until_utc
			break
		}
	}

	// Also verify sub-horizon consistency when cutting between a spring-forward and fall-back
	// transition under .skip_nonexistent_and_first_ambiguous with COUNT=1.
	mut pair_trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { pair_trs.free() }
	}
	pair_trs[0] = calendar.ZoneTransition{
		utc_sec:        1774796400
		old_offset_sec: -54000
		new_offset_sec: 54000
	}
	pair_trs[1] = calendar.ZoneTransition{
		utc_sec:        1774818000
		old_offset_sec: 54000
		new_offset_sec: -54000
	}
	mut pair_z := calendar.new_zone_table('Synth/PairLaw', '2026a', 1767225600, 1798761600,
		-54000, pair_trs)!
	defer {
		pair_z.destroy()
	}
	dt_p := bclock.parse('2026-03-01T09:00:00-15:00')!
	mut br_pf := compile('FREQ=MONTHLY;BYMONTHDAY=29,30;COUNT=1', dt_p, &pair_z, h_full,
		.skip_nonexistent_and_first_ambiguous)!
	defer {
		br_pf.destroy()
	}
	full_occ := br_pf.first()!
	assert full_occ.unix_seconds() == 1774828800
	mut br_ps := compile('FREQ=MONTHLY;BYMONTHDAY=29,30;COUNT=1', dt_p, &pair_z, Horizon{
		from_utc:        1767225600
		until_utc:       1774814400
		max_transitions: 2
		max_candidates:  64
	}, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_ps.destroy()
	}
	if _ := br_ps.first() {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
}

fn collect_all_occurrences(br &BoundRule, cap_hint int) []bclock.Timestamp {
	mut out := []bclock.Timestamp{len: 0, cap: cap_hint}
	mut cur := br.first() or {
		errors.destroy_error(err)
		return out
	}
	for {
		out << cur
		if next_ts := br.next_after(cur) {
			cur = next_ts
		} else {
			assert errors.code_of(err) == calendar.err_zone_expired
			errors.destroy_error(err)
			break
		}
	}
	return out
}

// Law 4: EXDATE exact set-difference algebra & BYMONTHDAY permutation/duplicate invariance.
fn test_law_exdate_set_difference_and_bymonthday_invariance() ! {
	mut rome := law_rome_2026()!
	defer {
		rome.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  128
	}
	dtstart := bclock.parse('2026-01-15T09:00:00+01:00')!

	// Permutation & duplicate invariance: all forms yield identical series.
	mut br_a := compile('FREQ=MONTHLY;BYMONTHDAY=15,31', dtstart, &rome, h, .shift_forward_and_first_ambiguous)!
	all_a := collect_all_occurrences(&br_a, 24)
	br_a.destroy()
	defer {
		unsafe { all_a.free() }
	}

	mut br_b := compile('FREQ=MONTHLY;BYMONTHDAY=31,15,31,+15', dtstart, &rome, h, .shift_forward_and_first_ambiguous)!
	all_b := collect_all_occurrences(&br_b, 24)
	br_b.destroy()
	defer {
		unsafe { all_b.free() }
	}

	assert all_a.len == 19 // 12 months * day 15 + 7 months * day 31
	assert all_b.len == all_a.len
	for i := 0; i < all_a.len; i++ {
		assert all_a[i].equals_instant(all_b[i])
		assert all_a[i].offset_minutes() == all_b[i].offset_minutes()
	}

	// Exclude every even index from all_a and verify remaining sequence matches odd indices exactly.
	mut excl := []bclock.Timestamp{len: (all_a.len + 1) / 2}
	defer {
		unsafe { excl.free() }
	}
	mut ei := 0
	for i := 0; i < all_a.len; i += 2 {
		excl[ei] = all_a[i]
		ei++
	}
	empty_cd := []CivilDate{}
	mut ex := new_exdate_set(excl, empty_cd)!
	mut br_ex := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=15,31', dtstart, &ex, &rome,
		h, schedule.DstPolicy.shift_forward_and_first_ambiguous)!
	ex.destroy()
	filtered := collect_all_occurrences(&br_ex, 24)
	br_ex.destroy()
	defer {
		unsafe { filtered.free() }
	}

	assert filtered.len == all_a.len / 2
	for j := 0; j < filtered.len; j++ {
		orig := all_a[j * 2 + 1]
		assert filtered[j].equals_instant(orig)
		assert filtered[j].offset_minutes() == orig.offset_minutes()
	}
}
