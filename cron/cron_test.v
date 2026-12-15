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
