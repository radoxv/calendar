module cron

import base.clock as bclock
import base.errors
import calendar

fn build_rome_2026() !calendar.ZoneTable {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	// 2026-03-29T01:00:00Z (+3600 -> +7200), 2026-10-25T01:00:00Z (+7200 -> +3600)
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

fn build_lord_howe_2026() !calendar.ZoneTable {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	// 2026-04-04T15:00:00Z (+39600 -> +37800), 2026-10-03T15:30:00Z (+37800 -> +39600)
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

fn test_uninitialized_and_invalid_compile_arguments_fail_closed() {
	empty_zone := calendar.ZoneTable{}
	h_valid := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}

	if mut bs := compile('0 9 * * *', &empty_zone, h_valid, .fixed_offset) {
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_uninitialized
		errors.destroy_error(err)
	}

	mut zero_bs := BoundSchedule{}
	assert !zero_bs.is_initialized()
	assert zero_bs.policy() == .unset
	ts := bclock.new_timestamp(1767225600, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := zero_bs.next_after(ts) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	zero_bs.destroy()
	zero_bs.destroy()

	mut rome := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}

	// Inverted/empty horizon and non-positive limits.
	if mut bs := compile('0 9 * * *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1767225600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}
	if mut bs := compile('0 9 * * *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 0
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}
	if mut bs := compile('0 9 * * *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  0
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}

	// Horizon extending outside zone coverage.
	if mut bs := compile('0 9 * * *', &rome, Horizon{
		from_utc:        1767225599
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}
	if mut bs := compile('0 9 * * *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761601
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}

	// .unset DstPolicy and .fixed_offset with transitions in horizon.
	if mut bs := compile('0 9 * * *', &rome, h_valid, .unset) {
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_schedule
		errors.destroy_error(err)
	}
	if mut bs := compile('0 9 * * *', &rome, h_valid, .fixed_offset) {
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_policy_mismatch
		errors.destroy_error(err)
	}

	// Excess transitions in horizon (> h.max_transitions).
	if mut bs := compile('0 9 * * *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 1
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Malformed cron syntax.
	if mut bs := compile('99 * * * *', &rome, h_valid, .shift_forward_and_first_ambiguous) {
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_schedule
		errors.destroy_error(err)
	}
}

fn test_non_minute_offset_rejected_in_horizon_and_allowed_outside_subhorizon() {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	// Historical LMT offset (+2998s) transitions to CET (+3600s) at 1900, then DST (+7200s) at 2026.
	trs[0] = calendar.ZoneTransition{
		utc_sec:        -2208988800
		old_offset_sec: 2998
		new_offset_sec: 3600
	}
	trs[1] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	mut z := calendar.new_zone_table('Europe/Rome', 'hist', -2300000000, 1798761600, 2998,
		trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z.destroy()
	}

	// Full horizon includes non-minute initial offset -> err_non_minute_offset.
	if mut bs := compile('0 9 * * *', &z, Horizon{
		from_utc:        -2300000000
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_non_minute_offset
		errors.destroy_error(err)
	}

	// Sub-horizon in 2026 has only minute-aligned offsets -> compiles cleanly!
	mut bs_2026 := compile('0 9 * * *', &z, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_2026.destroy()
	}
	after := bclock.parse('2026-06-01T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	next_ts := bs_2026.next_after(after) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert next_ts.offset_minutes() == 120

	// Transition inside horizon with non-minute new_offset_sec -> err_non_minute_offset.
	mut bad_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { bad_trs.free() }
	}
	bad_trs[0] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7215
	}
	mut z_bad := calendar.new_zone_table('Test/SubMin', '2026a', 1767225600, 1798761600,
		3600, bad_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_bad.destroy()
	}
	if mut bs := compile('0 9 * * *', &z_bad, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_non_minute_offset
		errors.destroy_error(err)
	}
}

fn test_three_civil_2026_dst_acceptance_oracles() {
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}

	mut rome := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}

	// Case 1: Europe/Rome 2026-03-29 02:30 (spring-forward gap).
	mut bs_gap_shift := compile('30 2 29 3 *', &rome, h, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_gap_shift.destroy()
	}
	before_gap := bclock.parse('2026-03-29T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	gap_shifted := bs_gap_shift.next_after(before_gap) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert gap_shifted.unix_seconds() == 1774747800 // 2026-03-29T01:30:00Z
	assert gap_shifted.offset_minutes() == 120
	gap_str := gap_shifted.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { gap_str.free() }
	}
	assert gap_str == '2026-03-29T03:30:00+02:00'

	// Under .skip_nonexistent_and_first_ambiguous, 2026-03-29 02:30 is skipped so 2026 horizon expires.
	mut bs_gap_skip := compile('30 2 29 3 *', &rome, h, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_gap_skip.destroy()
	}
	if _ := bs_gap_skip.next_after(before_gap) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Case 2: Europe/Rome 2026-10-25 02:30 (ambiguous fall-back -> first occurrence 00:30Z).
	mut bs_amb := compile('30 2 25 10 *', &rome, h, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_amb.destroy()
	}
	before_amb := bclock.parse('2026-10-25T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	amb_first := bs_amb.next_after(before_amb) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert amb_first.unix_seconds() == 1792888200 // 2026-10-25T00:30:00Z
	assert amb_first.offset_minutes() == 120
	amb_str := amb_first.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { amb_str.free() }
	}
	assert amb_str == '2026-10-25T02:30:00+02:00'

	// Querying after 00:30Z must NOT fire the duplicate 01:30Z occurrence.
	if _ := bs_amb.next_after(amb_first) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Case 3: Australia/Lord_Howe 2026-10-04 02:15 (30-min spring-forward gap -> 02:45+11:00).
	mut lh := build_lord_howe_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		lh.destroy()
	}
	mut bs_lh := compile('15 2 4 10 *', &lh, h, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_lh.destroy()
	}
	before_lh := bclock.parse('2026-10-03T15:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	lh_run := bs_lh.next_after(before_lh) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert lh_run.unix_seconds() == 1791042300 // 2026-10-03T15:45:00Z
	assert lh_run.offset_minutes() == 660
	lh_str := lh_run.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { lh_str.free() }
	}
	assert lh_str == '2026-10-04T02:45:00+11:00'
}

fn test_horizon_boundaries_and_ownership_after_zone_destroy() {
	empty := []calendar.ZoneTransition{}
	from_utc := i64(1767225600) // 2026-01-01T00:00:00Z
	until_utc := i64(1767229200) // 2026-01-01T01:00:00Z (exact candidate for '0 1 * * *')
	mut z := calendar.new_zone_table('UTC', '2026a', from_utc, until_utc, 0, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	h := Horizon{
		from_utc:        from_utc
		until_utc:       until_utc
		max_transitions: 1
		max_candidates:  64
	}
	mut bs_exact_end := compile('0 1 * * *', &z, h, .fixed_offset) or {
		errors.destroy_error(err)
		z.destroy()
		assert false
		return
	}
	defer {
		bs_exact_end.destroy()
	}
	mut bs_inside := compile('59 0 * * *', &z, h, .fixed_offset) or {
		errors.destroy_error(err)
		z.destroy()
		assert false
		return
	}
	defer {
		bs_inside.destroy()
	}

	// Destroy source ZoneTable immediately to prove BoundSchedule owns its data independently.
	z.destroy()

	// after < from_utc -> err_zone_expired.
	before_from := bclock.new_timestamp(from_utc - 1, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_inside.next_after(before_from) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// after == until_utc -> err_zone_expired.
	at_until := bclock.new_timestamp(until_utc, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_inside.next_after(at_until) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Candidate equal to until_utc -> err_zone_expired!
	at_from := bclock.new_timestamp(from_utc, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_exact_end.next_after(at_from) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Candidate at until_utc - 60 -> succeeds!
	ok_ts := bs_inside.next_after(at_from) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert ok_ts.unix_seconds() == until_utc - 60
}

fn test_max_candidates_one_interrupts_matching_and_impossible_cron() {
	mut rome := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	h_one := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  1
	}

	// 1. Impossible cron '0 0 30 2 *' interrupted immediately with err_limit_exceeded.
	mut bs_imp := compile('0 0 30 2 *', &rome, h_one, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_imp.destroy()
	}
	start := bclock.parse('2026-01-01T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_imp.next_after(start) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// 2. Matching cron whose next run is tomorrow interrupted by max_candidates = 1.
	mut bs_match := compile('0 9 * * *', &rome, h_one, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_match.destroy()
	}
	noon := bclock.parse('2026-06-01T12:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_match.next_after(noon) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// 3. Matching cron on the SAME day during spring-forward confirmation interrupted by max_candidates = 1.
	mut bs_gap := compile('15,30 2 29 3 *', &rome, h_one, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_gap.destroy()
	}
	before_gap := bclock.parse('2026-03-29T00:55:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_gap.next_after(before_gap) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Raising max_candidates to 4 resolves the same matching cron cleanly.
	mut bs_gap_ok := compile('15,30 2 29 3 *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  4
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_gap_ok.destroy()
	}
	resolved := bs_gap_ok.next_after(before_gap) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert resolved.unix_seconds() == 1774746900 // 2026-03-29T01:15:00Z (03:15+02:00)
}

fn test_negative_epoch_leap_year_and_boundary_transitions() {
	empty := []calendar.ZoneTransition{}
	// Negative epoch + year 0000 leap boundary + 2096 -> 2104 leap century skip.
	mut z_wide := calendar.new_zone_table('UTC', 'wide', -62167219200, 4260211200, 0,
		empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_wide.destroy()
	}

	// Negative Unix epoch: 1969-12-31T23:30:00Z (-1800) -> 1970-01-01T00:00:00Z (0).
	mut bs_neg := compile('0 0 1 1 *', &z_wide, Horizon{
		from_utc:        -86400
		until_utc:       86400
		max_transitions: 1
		max_candidates:  10
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_neg.destroy()
	}
	neg_t := bclock.new_timestamp(-1800, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	epoch_hit := bs_neg.next_after(neg_t) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert epoch_hit.unix_seconds() == 0

	// Year 0000-01-01T00:00:00Z (-62167219200) -> 0000-01-01T00:05:00Z.
	mut bs_y0 := compile('5 0 1 1 *', &z_wide, Horizon{
		from_utc:        -62167219200
		until_utc:       -62167132800
		max_transitions: 1
		max_candidates:  10
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_y0.destroy()
	}
	y0_t := bclock.new_timestamp(-62167219200, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	y0_hit := bs_y0.next_after(y0_t) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert y0_hit.unix_seconds() == -62167218900

	// Leap century: 2096-02-29T14:30:00Z -> skips non-leap 2100 -> 2104-02-29T14:30:00Z.
	mut bs_leap := compile('30 14 29 2 *', &z_wide, Horizon{
		from_utc:        3981260000
		until_utc:       4260211200
		max_transitions: 1
		max_candidates:  3000
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_leap.destroy()
	}
	a2096 := bclock.parse('2096-02-29T14:30:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	r2104 := bs_leap.next_after(a2096) or {
		errors.destroy_error(err)
		assert false
		return
	}
	s2104 := r2104.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { s2104.free() }
	}
	assert s2104 == '2104-02-29T14:30:00Z'

	// Transition straddling h.from_utc (h.from_utc = spring-forward + 10 min):
	// 02:30 gap still shifts to 01:30Z (03:30+02:00) instead of being lost!
	mut rome := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	h_straddle := Horizon{
		from_utc:        1774746600 // 2026-03-29T01:10:00Z
		until_utc:       1774832400
		max_transitions: 1
		max_candidates:  10
	}
	mut bs_straddle := compile('30 2 29 3 *', &rome, h_straddle, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_straddle.destroy()
	}
	t_straddle := bclock.parse('2026-03-29T01:10:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	r_straddle := bs_straddle.next_after(t_straddle) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert r_straddle.unix_seconds() == 1774747800
	assert r_straddle.offset_minutes() == 120
}

fn test_first_divergence_across_100_occurrences_and_horizon_exhaustion() {
	mut rome_a := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome_a.destroy()
	}

	// Edition B shifts fall-back one week earlier (2026-10-18T01:00:00Z = 1792285200).
	mut trs_b := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs_b.free() }
	}
	trs_b[0] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	trs_b[1] = calendar.ZoneTransition{
		utc_sec:        1792285200
		old_offset_sec: 7200
		new_offset_sec: 3600
	}
	mut rome_b := calendar.new_zone_table('Europe/Rome', '2026b', 1767225600, 1798761600,
		3600, trs_b) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome_b.destroy()
	}

	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}

	// Starting 2026-09-01T00:00:00Z, daily 09:00 runs agree for Sep 1..Oct 17 (47 runs, idx 0..46)
	// and diverge on Oct 18 (0-based idx 47): A=+02:00 (07:00Z) vs B=+01:00 (08:00Z)!
	start := bclock.parse('2026-09-01T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	rep := first_divergence('0 9 * * *', &rome_a, &rome_b, h, .shift_forward_and_first_ambiguous,
		start, 100) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rep.status == .diverged
	assert rep.divergence_index == 47
	assert rep.checked_count == 48
	assert rep.has_a && rep.has_b
	assert rep.a_timestamp.offset_minutes() == 120
	assert rep.b_timestamp.offset_minutes() == 60
	assert rep.b_timestamp.unix_seconds() - rep.a_timestamp.unix_seconds() == 3600

	// Identical editions over 100 occurrences -> .agreed.
	agreed := first_divergence('0 9 * * *', &rome_a, &rome_a, h, .shift_forward_and_first_ambiguous,
		start, 100) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert agreed.status == .agreed
	assert agreed.checked_count == 100
	assert agreed.divergence_index == -1

	// Identical editions over a short horizon (Dec 27..Dec 31 = 5 daily runs) -> .horizon_exhausted.
	late := bclock.parse('2026-12-27T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	exhausted := first_divergence('0 9 * * *', &rome_a, &rome_a, h, .shift_forward_and_first_ambiguous,
		late, 100) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert exhausted.status == .horizon_exhausted
	assert exhausted.checked_count == 5
	assert exhausted.divergence_index == -1
	assert exhausted.a_expired && exhausted.b_expired

	// Asymmetric expiration: until_utc = 2026-10-18T07:30:00Z (A at 07:00Z fits, B at 08:00Z expires).
	h_asym := Horizon{
		from_utc:        1792281600 // 2026-10-18T00:00:00Z
		until_utc:       1792308600 // 2026-10-18T07:30:00Z
		max_transitions: 4
		max_candidates:  10
	}
	t_asym := bclock.parse('2026-10-18T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	asym := first_divergence('0 9 * * *', &rome_a, &rome_b, h_asym, .shift_forward_and_first_ambiguous,
		t_asym, 5) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert asym.status == .diverged
	assert asym.divergence_index == 0
	assert asym.has_a && !asym.a_expired
	assert !asym.has_b && asym.b_expired

	// Invalid max_occurrences rejected.
	if _ := first_divergence('0 9 * * *', &rome_a, &rome_b, h, .shift_forward_and_first_ambiguous,
		start, 0)
	{
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_input
		errors.destroy_error(err)
	}

	// Reversed asymmetric expiration (A expires while B succeeds).
	rev_asym := first_divergence('0 9 * * *', &rome_b, &rome_a, h_asym, .shift_forward_and_first_ambiguous,
		t_asym, 5) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rev_asym.status == .diverged
	assert rev_asym.divergence_index == 0
	assert !rev_asym.has_a && rev_asym.a_expired
	assert rev_asym.has_b && !rev_asym.b_expired

	// Equal UTC instant with different display offset:
	// Edition A stays fixed at +01:00 -> 2026-03-29 02:30+01:00 = 01:30Z (+60m).
	// Edition B springs forward +01:00 -> +02:00 at 01:00Z -> 02:30 shifts to 03:30+02:00 = 01:30Z (+120m).
	empty := []calendar.ZoneTransition{}
	mut rome_fixed := calendar.new_zone_table('Europe/Rome', '2026-fixed', 1767225600,
		1798761600, 3600, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome_fixed.destroy()
	}
	before_gap := bclock.parse('2026-03-29T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	off_diff := first_divergence('30 2 29 3 *', &rome_fixed, &rome_a, h, .shift_forward_and_first_ambiguous,
		before_gap, 5) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert off_diff.status == .diverged
	assert off_diff.divergence_index == 0
	assert off_diff.a_timestamp.equals_instant(off_diff.b_timestamp)
	assert off_diff.a_timestamp.offset_minutes() == 60
	assert off_diff.b_timestamp.offset_minutes() == 120

	// Second-schedule compile failure cleans up first schedule without leaking under LSan.
	empty_z := calendar.ZoneTable{}
	if _ := first_divergence('0 9 * * *', &rome_a, &empty_z, h, .shift_forward_and_first_ambiguous,
		start, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_uninitialized
		errors.destroy_error(err)
	}
}

fn test_straddle_overflow_multi_predecessor_fallback_and_no_next_run() {
	// 1. Extreme horizon straddle near max_horizon_utc (no signed i64 overflow on +/-172680s jump).
	mut ext_trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { ext_trs.free() }
	}
	ext_trs[0] = calendar.ZoneTransition{
		utc_sec:        calendar.max_horizon_utc - 50000
		old_offset_sec: -86340
		new_offset_sec: 86340
	}
	ext_trs[1] = calendar.ZoneTransition{
		utc_sec:        calendar.max_horizon_utc - 10000
		old_offset_sec: 86340
		new_offset_sec: -86340
	}
	mut z_ext := calendar.new_zone_table('Test/MaxEnd', '2026a', calendar.max_horizon_utc - 100000,
		calendar.max_horizon_utc, -86340, ext_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_ext.destroy()
	}
	mut bs_ext := compile('0 0 * * *', &z_ext, Horizon{
		from_utc:        calendar.max_horizon_utc - 5000
		until_utc:       calendar.max_horizon_utc
		max_transitions: 4
		max_candidates:  10
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	bs_ext.destroy()

	// 2. Fall-back straddle: h.from_utc = 10 min after Europe/Rome fall-back (01:10Z).
	// Ambiguous 02:30 already fired at 00:30Z -> must NOT double-fire at 01:30Z!
	mut rome := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	mut bs_fb := compile('30 2 25 10 *', &rome, Horizon{
		from_utc:        1792890600 // 2026-10-25T01:10:00Z
		until_utc:       1792972800
		max_transitions: 2
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_fb.destroy()
	}
	t_fb := bclock.parse('2026-10-25T01:10:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_fb.next_after(t_fb) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// 3. Multi-predecessor overlapping synthetic transitions retain full context
	// AND enforce max_transitions strictly over all retained transitions.
	mut ov_trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { ov_trs.free() }
	}
	// T1: 2026-06-01T00:00:00Z (+3600 -> +10800), T2: 2026-06-01T00:30:00Z (+10800 -> +3600).
	ov_trs[0] = calendar.ZoneTransition{
		utc_sec:        1780272000
		old_offset_sec: 3600
		new_offset_sec: 10800
	}
	ov_trs[1] = calendar.ZoneTransition{
		utc_sec:        1780273800
		old_offset_sec: 10800
		new_offset_sec: 3600
	}
	mut z_ov := calendar.new_zone_table('Test/Overlap', '2026a', 1780200000, 1780400000,
		3600, ov_trs) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_ov.destroy()
	}
	// Tight max_transitions=1 must reject retaining 2 straddling predecessors.
	if mut bs_too_tight := compile('15 3 1 6 *', &z_ov, Horizon{
		from_utc:        1780274400 // 2026-06-01T00:40:00Z
		until_utc:       1780358400
		max_transitions: 1
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs_too_tight.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
	mut bs_ov_full := compile('15 3 1 6 *', &z_ov, Horizon{
		from_utc:        1780200000
		until_utc:       1780358400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_ov_full.destroy()
	}
	mut bs_ov_sub := compile('15 3 1 6 *', &z_ov, Horizon{
		from_utc:        1780274400
		until_utc:       1780358400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_ov_sub.destroy()
	}
	t_ov := bclock.new_timestamp(1780274400, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	// Full and sub-horizon must agree on whether 03:15 already fired at 00:15Z (+10800) before 00:40Z.
	mut full_expired := false
	if _ := bs_ov_full.next_after(t_ov) {
	} else {
		full_expired = errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
	mut sub_expired := false
	if _ := bs_ov_sub.next_after(t_ov) {
	} else {
		sub_expired = errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
	assert full_expired && sub_expired

	// 4. Sparse annual schedule: fails with max_candidates=100, succeeds with max_candidates=400.
	mut bs_sparse_tight := compile('0 0 25 12 *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  100
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_sparse_tight.destroy()
	}
	jan1 := bclock.parse('2026-01-01T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_sparse_tight.next_after(jan1) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
	mut bs_sparse_ok := compile('0 0 25 12 *', &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_sparse_ok.destroy()
	}
	xmas := bs_sparse_ok.next_after(jan1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	xmas_str := xmas.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { xmas_str.free() }
	}
	assert xmas_str == '2026-12-25T00:00:00+01:00'

	// 5. err_no_next_run (262105) on impossible cron across a >400-year horizon with sufficient budget.
	empty := []calendar.ZoneTransition{}
	mut z_401y := calendar.new_zone_table('UTC', '401y', 1767225600, 1767225600 + i64(146500) * 86400,
		0, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_401y.destroy()
	}
	mut bs_401y := compile('0 0 30 2 *', &z_401y, Horizon{
		from_utc:        1767225600
		until_utc:       1767225600 + i64(146500) * 86400
		max_transitions: 1
		max_candidates:  150000
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_401y.destroy()
	}
	if _ := bs_401y.next_after(jan1) {
		assert false
	} else {
		assert errors.code_of(err) == err_no_next_run
		errors.destroy_error(err)
	}
}

fn test_straddle_multi_predecessor_gap_shift_and_ambiguous_suppression() {
	// Mode A: T0 at h.from_utc - 7000s (0 -> +14400, 4h spring-forward) followed by
	// T1 at h.from_utc - 4000s (+14400 -> +10800, 1h fall-back).
	// T1 alone does not straddle h.from_utc (4000 >= 3600), but T0's gap DOES shift
	// nonexistent local time L = base + 6720s into [h.from_utc, h.until_utc)!
	base := i64(1780272000) // 2026-06-01T00:00:00Z
	mut trs_a := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs_a.free() }
	}
	trs_a[0] = calendar.ZoneTransition{
		utc_sec:        base - 7000
		old_offset_sec: 0
		new_offset_sec: 14400
	}
	trs_a[1] = calendar.ZoneTransition{
		utc_sec:        base - 4000
		old_offset_sec: 14400
		new_offset_sec: 10800
	}
	mut za := calendar.new_zone_table('Test/StraddleA', '2026a', base - 10000, base + 86400,
		0, trs_a) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		za.destroy()
	}

	// Local 2026-06-01 01:52 (base + 6720s) is genuinely nonexistent:
	// before T0 (< base - 7000), [T0, T1) covers [base+7400, base+10400), after T1 covers >= base+6800.
	// Shifted forward by T0's old_offset (0), it fires at base + 6720s (01:52Z, inside sub-horizon).
	mut bs_a_full := compile('52 1 1 6 *', &za, Horizon{
		from_utc:        base - 10000
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_a_full.destroy()
	}
	mut bs_a_sub := compile('52 1 1 6 *', &za, Horizon{
		from_utc:        base
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_a_sub.destroy()
	}
	t_base := bclock.new_timestamp(base, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	full_a := bs_a_full.next_after(t_base) or {
		errors.destroy_error(err)
		assert false
		return
	}
	sub_a := bs_a_sub.next_after(t_base) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert full_a.unix_seconds() == base + 6720
	assert sub_a.equals_instant(full_a)
	assert sub_a.offset_minutes() == full_a.offset_minutes()

	// Mode B: T0 at base - 7000s (+14400 -> 0, 4h fall-back) followed by
	// T1 at base - 4000s (0 -> +3600, 1h spring-forward).
	// Local 2026-06-01 01:07 (base + 4020s) ALREADY occurred before T0 at base - 10380s.
	// Sub-horizon starting at base must agree with full horizon and NOT double-fire at base + 420s!
	mut trs_b := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs_b.free() }
	}
	trs_b[0] = calendar.ZoneTransition{
		utc_sec:        base - 7000
		old_offset_sec: 14400
		new_offset_sec: 0
	}
	trs_b[1] = calendar.ZoneTransition{
		utc_sec:        base - 4000
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	mut zb := calendar.new_zone_table('Test/StraddleB', '2026a', base - 20000, base + 86400,
		14400, trs_b) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zb.destroy()
	}
	mut bs_b_full := compile('7 1 1 6 *', &zb, Horizon{
		from_utc:        base - 20000
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  600
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_b_full.destroy()
	}
	mut bs_b_sub := compile('7 1 1 6 *', &zb, Horizon{
		from_utc:        base
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  600
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_b_sub.destroy()
	}
	if _ := bs_b_full.next_after(t_base) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
	if _ := bs_b_sub.next_after(t_base) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Mode C: T0 at base - 8000s (+7200 -> +14400), T1 at base - 1000s (+14400 -> 0).
	// Local 2026-06-01 00:17 (base + 1020s) did NOT occur before T0 (< base - 800) nor in [T0, T1)
	// ([base + 6400, base + 13400)). If T0 were dropped, extending +14400 to -infinity would create
	// a phantom occurrence at base - 13380s and suppress the genuine run at base + 1020s!
	mut trs_c := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs_c.free() }
	}
	trs_c[0] = calendar.ZoneTransition{
		utc_sec:        base - 8000
		old_offset_sec: 7200
		new_offset_sec: 14400
	}
	trs_c[1] = calendar.ZoneTransition{
		utc_sec:        base - 1000
		old_offset_sec: 14400
		new_offset_sec: 0
	}
	mut zc := calendar.new_zone_table('Test/StraddleC', '2026a', base - 20000, base + 86400,
		7200, trs_c) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zc.destroy()
	}
	mut bs_c_full := compile('17 0 1 6 *', &zc, Horizon{
		from_utc:        base - 20000
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_c_full.destroy()
	}
	mut bs_c_sub := compile('17 0 1 6 *', &zc, Horizon{
		from_utc:        base
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_c_sub.destroy()
	}
	full_c := bs_c_full.next_after(t_base) or {
		errors.destroy_error(err)
		assert false
		return
	}
	sub_c := bs_c_sub.next_after(t_base) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert full_c.unix_seconds() == base + 1020
	assert sub_c.equals_instant(full_c)
	assert sub_c.offset_minutes() == full_c.offset_minutes()

	// Modes B and C under .skip_nonexistent_and_first_ambiguous as well.
	mut bs_b_skip_sub := compile('7 1 1 6 *', &zb, Horizon{
		from_utc:        base
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  600
	}, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_b_skip_sub.destroy()
	}
	if _ := bs_b_skip_sub.next_after(t_base) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
	mut bs_c_skip_sub := compile('17 0 1 6 *', &zc, Horizon{
		from_utc:        base
		until_utc:       base + 86400
		max_transitions: 4
		max_candidates:  400
	}, .skip_nonexistent_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_c_skip_sub.destroy()
	}
	sub_c_skip := bs_c_skip_sub.next_after(t_base) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert sub_c_skip.unix_seconds() == base + 1020

	// Tight max_transitions=1 must reject Mode A's non-contiguous predecessor retention (retains 2).
	if mut bs_tight := compile('52 1 1 6 *', &za, Horizon{
		from_utc:        base
		until_utc:       base + 86400
		max_transitions: 1
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs_tight.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}
}

fn test_straddle_context_widening_successor_lookahead_and_non_straddling_tightness() {
	base := i64(1780272000) // 2026-06-01T00:00:00Z

	// 1. Context-widening loop regression (Rev N1): retaining T2 widens min_local_rel
	// so T1 (base - 56042) is also retained, keeping sub-horizon identical to full horizon.
	mut trs_w := []calendar.ZoneTransition{len: 7}
	defer {
		unsafe { trs_w.free() }
	}
	trs_w[0] = calendar.ZoneTransition{
		utc_sec:        base - 119402
		old_offset_sec: -20520
		new_offset_sec: -4320
	}
	trs_w[1] = calendar.ZoneTransition{
		utc_sec:        base - 56042
		old_offset_sec: -4320
		new_offset_sec: -78780
	}
	trs_w[2] = calendar.ZoneTransition{
		utc_sec:        base - 53342
		old_offset_sec: -78780
		new_offset_sec: 38820
	}
	trs_w[3] = calendar.ZoneTransition{
		utc_sec:        base - 14702
		old_offset_sec: 38820
		new_offset_sec: 51420
	}
	trs_w[4] = calendar.ZoneTransition{
		utc_sec:        base - 13202
		old_offset_sec: 51420
		new_offset_sec: 65460
	}
	trs_w[5] = calendar.ZoneTransition{
		utc_sec:        base + 2278
		old_offset_sec: 65460
		new_offset_sec: 72120
	}
	trs_w[6] = calendar.ZoneTransition{
		utc_sec:        base + 6058
		old_offset_sec: 72120
		new_offset_sec: -52920
	}
	mut zw := calendar.new_zone_table('Test/Widen', '2026a', base - 200000, base + 200000,
		-20520, trs_w) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zw.destroy()
	}
	mut bs_w_full := compile('*/7 * * * *', &zw, Horizon{
		from_utc:        base - 200000
		until_utc:       base + 115200
		max_transitions: 16
		max_candidates:  10000
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_w_full.destroy()
	}
	mut bs_w_sub := compile('*/7 * * * *', &zw, Horizon{
		from_utc:        base
		until_utc:       base + 115200
		max_transitions: 16
		max_candidates:  10000
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_w_sub.destroy()
	}
	tw := bclock.new_timestamp(base + 9225, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rw_full := bs_w_full.next_after(tw) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rw_sub := bs_w_sub.next_after(tw) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rw_full.unix_seconds() == base + 9480
	assert rw_sub.equals_instant(rw_full)
	assert rw_sub.offset_minutes() == rw_full.offset_minutes()

	// 2. Bounded successor lookahead past h.until_utc (Adv B1):
	// T0 at 60 (0 -> +3600) creates gap 00:01..01:01; T1 at 1800 (+3600 -> -3600) makes
	// local 00:20 genuinely occur at UTC 4800. Shortening horizon to [0, 1800) must retain
	// T1 and return err_zone_expired rather than emitting a phantom shifted run at UTC 1200.
	mut trs_s := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs_s.free() }
	}
	trs_s[0] = calendar.ZoneTransition{
		utc_sec:        60
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	trs_s[1] = calendar.ZoneTransition{
		utc_sec:        1800
		old_offset_sec: 3600
		new_offset_sec: -3600
	}
	mut zs := calendar.new_zone_table('Test/Succ', '2026a', 0, 86400, 0, trs_s) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zs.destroy()
	}
	t0 := bclock.new_timestamp(0, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	mut bs_s_full := compile('20 0 * * *', &zs, Horizon{
		from_utc:        0
		until_utc:       86400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_s_full.destroy()
	}
	rs_full := bs_s_full.next_after(t0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rs_full.unix_seconds() == 4800
	assert rs_full.offset_minutes() == -60

	mut bs_s_short := compile('20 0 * * *', &zs, Horizon{
		from_utc:        0
		until_utc:       1800
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_s_short.destroy()
	}
	if _ := bs_s_short.next_after(t0) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Tight max_transitions=1 rejects retaining the successor T1.
	if mut bs_s_tight := compile('20 0 * * *', &zs, Horizon{
		from_utc:        0
		until_utc:       1800
		max_transitions: 1
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous)
	{
		bs_s_tight.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Chained successor T2 at 3000 (-3600 -> +3600) terminates the -3600 segment before UTC 4800,
	// making local 00:20 nonexistent again so BOTH full and shortened [0, 1800) shift to UTC 1200!
	mut trs_s2 := []calendar.ZoneTransition{len: 3}
	defer {
		unsafe { trs_s2.free() }
	}
	trs_s2[0] = trs_s[0]
	trs_s2[1] = trs_s[1]
	trs_s2[2] = calendar.ZoneTransition{
		utc_sec:        3000
		old_offset_sec: -3600
		new_offset_sec: 3600
	}
	mut zs2 := calendar.new_zone_table('Test/Succ2', '2026a', 0, 86400, 0, trs_s2) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zs2.destroy()
	}
	mut bs_s2_full := compile('20 0 * * *', &zs2, Horizon{
		from_utc:        0
		until_utc:       86400
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_s2_full.destroy()
	}
	mut bs_s2_short := compile('20 0 * * *', &zs2, Horizon{
		from_utc:        0
		until_utc:       1800
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_s2_short.destroy()
	}
	rs2_full := bs_s2_full.next_after(t0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rs2_short := bs_s2_short.next_after(t0) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rs2_full.unix_seconds() == 1200
	assert rs2_short.equals_instant(rs2_full)
	assert rs2_short.offset_minutes() == rs2_full.offset_minutes()

	// 3. Successor lookahead with gap shift matching Rev S1 seed:
	// T0 at base-275 (-20820 -> +38160), T1 at base+17665 (+38160 -> -73740),
	// horizon [base, base+10800), '13 * * * *', after base+3070 -> base+5820.
	mut trs_s1 := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs_s1.free() }
	}
	trs_s1[0] = calendar.ZoneTransition{
		utc_sec:        base - 275
		old_offset_sec: -20820
		new_offset_sec: 38160
	}
	trs_s1[1] = calendar.ZoneTransition{
		utc_sec:        base + 17665
		old_offset_sec: 38160
		new_offset_sec: -73740
	}
	mut zs1 := calendar.new_zone_table('Test/SuccS1', '2026a', base - 10000, base + 40000,
		-20820, trs_s1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zs1.destroy()
	}
	mut bs_s1_full := compile('13 * * * *', &zs1, Horizon{
		from_utc:        base - 10000
		until_utc:       base + 40000
		max_transitions: 4
		max_candidates:  10000
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_s1_full.destroy()
	}
	mut bs_s1_sub := compile('13 * * * *', &zs1, Horizon{
		from_utc:        base
		until_utc:       base + 10800
		max_transitions: 4
		max_candidates:  10000
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_s1_sub.destroy()
	}
	ts1 := bclock.new_timestamp(base + 3070, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rs1_full := bs_s1_full.next_after(ts1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	rs1_sub := bs_s1_sub.next_after(ts1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert rs1_full.unix_seconds() == base + 5820
	assert rs1_sub.equals_instant(rs1_full)
	assert rs1_sub.offset_minutes() == rs1_full.offset_minutes()

	// 4. Tightness regression (Adv N1): non-straddling predecessors before h.from_utc=0
	// must NOT be spuriously retained due to a distant future transition at 86400.
	mut trs_tight := []calendar.ZoneTransition{len: 3}
	defer {
		unsafe { trs_tight.free() }
	}
	trs_tight[0] = calendar.ZoneTransition{
		utc_sec:        -7000
		old_offset_sec: 3599 // non-minute historical offset far before h.from_utc
		new_offset_sec: 0
	}
	trs_tight[1] = calendar.ZoneTransition{
		utc_sec:        -6000
		old_offset_sec: 0
		new_offset_sec: 60
	}
	trs_tight[2] = calendar.ZoneTransition{
		utc_sec:        86400
		old_offset_sec: 60
		new_offset_sec: -3600
	}
	mut zt := calendar.new_zone_table('Test/Tight', '2026a', -10000, 172800, 3599, trs_tight) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		zt.destroy()
	}
	mut bs_tight_ok := compile('0 9 * * *', &zt, Horizon{
		from_utc:        0
		until_utc:       172800
		max_transitions: 1
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous) or {
		errors.destroy_error(err)
		assert false
		return
	}
	bs_tight_ok.destroy()
}

fn test_first_divergence_invalid_horizon_rejected_before_expiration() {
	mut rome := build_rome_2026() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		rome.destroy()
	}
	start := bclock.parse('2026-06-01T00:00:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}

	// Zero-value Horizon{} must return err_invalid_horizon (not err_zone_expired).
	if _ := first_divergence('0 9 * * *', &rome, &rome, Horizon{}, .shift_forward_and_first_ambiguous,
		start, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}

	// Inverted horizon must return err_invalid_horizon.
	if _ := first_divergence('0 9 * * *', &rome, &rome, Horizon{
		from_utc:        1798761600
		until_utc:       1767225600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous, start, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}

	// Non-positive limits with out-of-horizon `after` must still return err_invalid_horizon.
	out_ts := bclock.new_timestamp(0, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := first_divergence('0 9 * * *', &rome, &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 0
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous, out_ts, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}

	// Precedence matches compile(): uninitialized zone beats Horizon{}, insufficient zone
	// coverage beats expired `after`, and .unset policy beats expired `after`.
	empty_z := calendar.ZoneTable{}
	if _ := first_divergence('0 9 * * *', &empty_z, &rome, Horizon{}, .shift_forward_and_first_ambiguous,
		start, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_uninitialized
		errors.destroy_error(err)
	}
	if _ := first_divergence('0 9 * * *', &rome, &rome, Horizon{
		from_utc:        1767225599
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous, out_ts, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}
	if _ := first_divergence('0 9 * * *', &rome, &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .unset, out_ts, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_schedule
		errors.destroy_error(err)
	}
	if _ := first_divergence('0 9 * * *', &rome, &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}, .shift_forward_and_first_ambiguous, out_ts, 5)
	{
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
}

fn test_proleptic_century_leap_and_offset_extremes() {
	empty := []calendar.ZoneTransition{}
	mut z_all := calendar.new_zone_table('UTC', 'proleptic', -62167305600, 253402387200,
		0, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_all.destroy()
	}

	// 1. Century non-leap 1900: 1896-02-29T14:30:00Z -> skips 1900 -> 1904-02-29T14:30:00Z.
	mut bs_1900 := compile('30 14 29 2 *', &z_all, Horizon{
		from_utc:        -2330200000
		until_utc:       -2050000000
		max_transitions: 1
		max_candidates:  3000
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_1900.destroy()
	}
	a1896 := bclock.parse('1896-02-29T14:30:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	r1904 := bs_1900.next_after(a1896) or {
		errors.destroy_error(err)
		assert false
		return
	}
	s1904 := r1904.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { s1904.free() }
	}
	assert s1904 == '1904-02-29T14:30:00Z'

	// 2. Quadricentennial leap 2000: 1996-02-29T14:30:00Z -> hits 2000-02-29T14:30:00Z.
	mut bs_2000 := compile('30 14 29 2 *', &z_all, Horizon{
		from_utc:        820454400
		until_utc:       978307200
		max_transitions: 1
		max_candidates:  1600
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_2000.destroy()
	}
	a1996 := bclock.parse('1996-02-29T14:30:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	r2000 := bs_2000.next_after(a1996) or {
		errors.destroy_error(err)
		assert false
		return
	}
	s2000 := r2000.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { s2000.free() }
	}
	assert s2000 == '2000-02-29T14:30:00Z'

	// 3. Proleptic year 0000 is a leap year (0 % 400 == 0) AND -0001-12-31T23:59:59Z -> 0000-01-01T00:00:00Z.
	mut bs_y0_leap := compile('0 0 29 2 *', &z_all, Horizon{
		from_utc:        -62167219200
		until_utc:       -62135596800
		max_transitions: 1
		max_candidates:  100
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_y0_leap.destroy()
	}
	y0_jan1 := bclock.new_timestamp(-62167219200, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	y0_feb29 := bs_y0_leap.next_after(y0_jan1) or {
		errors.destroy_error(err)
		assert false
		return
	}
	s_y0_feb29 := y0_feb29.format_rfc3339() or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		unsafe { s_y0_feb29.free() }
	}
	assert s_y0_feb29 == '0000-02-29T00:00:00Z'

	mut bs_neg1 := compile('0 0 1 1 *', &z_all, Horizon{
		from_utc:        -62167305600
		until_utc:       -62167132800
		max_transitions: 1
		max_candidates:  10
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_neg1.destroy()
	}
	neg1_last := bclock.new_timestamp(-62167219201, 0, 0, .utc_z, 0, .manual) or {
		errors.destroy_error(err)
		assert false
		return
	}
	hit_y0 := bs_neg1.next_after(neg1_last) or {
		errors.destroy_error(err)
		assert false
		return
	}
	assert hit_y0.unix_seconds() == -62167219200

	// 4. Max RFC3339 year boundary (9999-12-31T23:59:00Z) fails closed with err_no_next_run (no overflow).
	mut bs_y9999 := compile('0 0 * * *', &z_all, Horizon{
		from_utc:        253402214400
		until_utc:       253402387200
		max_transitions: 1
		max_candidates:  10
	}, .fixed_offset) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		bs_y9999.destroy()
	}
	y9999_end := bclock.parse('9999-12-31T23:59:00Z') or {
		errors.destroy_error(err)
		assert false
		return
	}
	if _ := bs_y9999.next_after(y9999_end) {
		assert false
	} else {
		assert errors.code_of(err) == err_no_next_run
		errors.destroy_error(err)
	}

	// 5. Negative non-minute offset (-2998s) rejected with err_non_minute_offset, and -86400s rejected with err_invalid_zone.
	mut z_neg_nonmin := calendar.new_zone_table('Test/NegLMT', '1890a', 0, 86400, -2998,
		empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_neg_nonmin.destroy()
	}
	if mut bs := compile('0 9 * * *', &z_neg_nonmin, Horizon{
		from_utc:        0
		until_utc:       86400
		max_transitions: 1
		max_candidates:  10
	}, .fixed_offset)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_non_minute_offset
		errors.destroy_error(err)
	}

	mut z_m1440 := calendar.new_zone_table('Test/M1440', '2026a', 0, 86400, -86400, empty) or {
		errors.destroy_error(err)
		assert false
		return
	}
	defer {
		z_m1440.destroy()
	}
	if mut bs := compile('0 9 * * *', &z_m1440, Horizon{
		from_utc:        0
		until_utc:       86400
		max_transitions: 1
		max_candidates:  10
	}, .fixed_offset)
	{
		bs.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_zone
		errors.destroy_error(err)
	}
}
