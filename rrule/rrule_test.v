module rrule

import base.clock as bclock
import base.errors
import calendar

fn make_rome_2026_zone() !calendar.ZoneTable {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = calendar.ZoneTransition{
		utc_sec:        1774746000 // 2026-03-29T01:00:00Z CET -> CEST
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	trs[1] = calendar.ZoneTransition{
		utc_sec:        1792890000 // 2026-10-25T01:00:00Z CEST -> CET
		old_offset_sec: 7200
		new_offset_sec: 3600
	}
	return calendar.new_zone_table('Europe/Rome', '2026a', 1767225600, 1798761600, 3600,
		trs)
}

fn make_lord_howe_2026_zone() !calendar.ZoneTable {
	mut trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { trs.free() }
	}
	trs[0] = calendar.ZoneTransition{
		utc_sec:        1775314800 // 2026-04-04T15:00:00Z +11:00 -> +10:30
		old_offset_sec: 39600
		new_offset_sec: 37800
	}
	trs[1] = calendar.ZoneTransition{
		utc_sec:        1791041400 // 2026-10-03T15:30:00Z +10:30 -> +11:00
		old_offset_sec: 37800
		new_offset_sec: 39600
	}
	return calendar.new_zone_table('Australia/Lord_Howe', '2026a', 1767225600, 1798761600,
		39600, trs)
}

fn expect_parse_err(expr string, want_code int, want_cat errors.Code) {
	if _ := parse(expr) {
		assert false, 'expected parse failure for: ${expr}'
	} else {
		got_code := errors.code_of(err)
		got_cat := errors.category_of(err)
		errors.destroy_error(err)
		assert got_code == want_code
		assert got_cat == want_cat
	}
}

fn test_parse_valid_and_normalized() ! {
	zero := Rule{}
	assert !zero.is_valid()
	assert zero.frequency() == .unset
	assert zero.interval() == 0
	assert !zero.has_count()
	assert zero.count() == 0
	assert !zero.has_bymonthday()
	assert zero.bymonthday_count() == 0
	empty_days := zero.bymonthdays()
	assert empty_days.len == 0

	r1 := parse('FREQ=MONTHLY')!
	assert r1.is_valid()
	assert r1.frequency() == .monthly
	assert r1.interval() == 1
	assert !r1.has_count()
	assert !r1.has_bymonthday()

	r2 := parse('BYMONTHDAY=31,+09,15,15,+1;COUNT=5;INTERVAL=2;FREQ=MONTHLY')!
	assert r2.is_valid()
	assert r2.frequency() == .monthly
	assert r2.interval() == 2
	assert r2.has_count()
	assert r2.count() == 5
	assert r2.has_bymonthday()
	assert r2.bymonthday_count() == 4
	assert r2.matches_monthday(1)
	assert r2.matches_monthday(9)
	assert r2.matches_monthday(15)
	assert r2.matches_monthday(31)
	assert !r2.matches_monthday(0)
	assert !r2.matches_monthday(2)
	assert !r2.matches_monthday(32)
	days := r2.bymonthdays()
	defer {
		unsafe { days.free() }
	}
	assert days.len == 4
	assert days[0] == 1 && days[1] == 9 && days[2] == 15 && days[3] == 31
}

fn test_parse_fail_closed_unsupported_and_invalid() {
	// Supported RFC 5545 syntax that is intentionally unimplemented -> err_unsupported_part.
	expect_parse_err('FREQ=DAILY', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=WEEKLY', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=YEARLY', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=HOURLY', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MINUTELY', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=SECONDLY', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYDAY=MO', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYDAY=-1FR,+2MO', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;WKST=MO', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;UNTIL=20261231T000000Z', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;UNTIL=20261231', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYMONTH=3', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYYEARDAY=-1,366', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYWEEKNO=-53,1', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYHOUR=9', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYMINUTE=0', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYSECOND=0,60', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYSETPOS=-1,1', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=-1', err_unsupported_part, .unsupported)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=15,-31', err_unsupported_part, .unsupported)

	// Malformed values of recognized unsupported parts -> err_invalid_rule (not err_unsupported_part).
	expect_parse_err('FREQ=MONTHLY;BYMONTH=13', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTH=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYHOUR=24', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMINUTE=99', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYSECOND=1,,2', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYSECOND=61', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYDAY=BOGUS', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYDAY=0MO', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYDAY=54MO', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;WKST=XX', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;UNTIL=NOTADATE', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;UNTIL=20260230T000000Z', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYYEARDAY=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYYEARDAY=367', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYWEEKNO=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYWEEKNO=54', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYSETPOS=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;UNTIL=20261231T000000Z;COUNT=3', err_invalid_rule,
		.invalid_input)

	// Malformed syntax, unknown/duplicate keys, conflicts, range/overflow, control/NUL -> err_invalid_rule.
	expect_parse_err('', err_invalid_rule, .invalid_input)
	expect_parse_err('INTERVAL=2', err_invalid_rule, .invalid_input)
	expect_parse_err('RRULE:FREQ=MONTHLY', err_invalid_rule, .invalid_input)
	expect_parse_err('freq=monthly', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=monthly', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=BOGUS', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;FOO=BAR', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;FREQ=MONTHLY', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;INTERVAL=1;INTERVAL=2', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;COUNT=1;COUNT=2', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=1;BYMONTHDAY=2', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYDAY=MO;BYDAY=TU', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;COUNT=3;UNTIL=20261231T000000Z', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;INTERVAL=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;INTERVAL=-1', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;INTERVAL=+1', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;INTERVAL=2147483648', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;INTERVAL=99999999999999', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;COUNT=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;COUNT=-2', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;COUNT=2147483648', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=-0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=+0', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=32', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=-32', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=001', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=,15', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=15,', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=15,,31', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=+', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=-', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;BYMONTHDAY=-1,0', err_invalid_rule, .invalid_input)
	expect_parse_err(';FREQ=MONTHLY', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY;;INTERVAL=1', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY=1', err_invalid_rule, .invalid_input)
	expect_parse_err('=MONTHLY', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY; INTERVAL=2', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY\x00', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY\n', err_invalid_rule, .invalid_input)
	expect_parse_err('FREQ=MONTHLY\x80', err_invalid_rule, .invalid_input)

	// Exceeding max_rule_len -> err_limit_exceeded.
	mut big_buf := []u8{len: max_rule_len + 1}
	defer {
		unsafe { big_buf.free() }
	}
	for i := 0; i < big_buf.len; i++ {
		big_buf[i] = `A`
	}
	big_str := unsafe { tos(big_buf.data, big_buf.len) }
	expect_parse_err(big_str, err_limit_exceeded, .limit_exceeded)
}

fn test_civil_date_and_exdate_set_lifecycle() ! {
	d1 := parse_civil_date('2024-02-29')!
	assert d1.year == 2024 && d1.month == 2 && d1.day == 29
	assert is_valid_civil_date(CivilDate{ year: 0, month: 1, day: 1 })
	assert is_valid_civil_date(CivilDate{ year: 9999, month: 12, day: 31 })
	assert !is_valid_civil_date(CivilDate{ year: 2026, month: 2, day: 29 })
	assert !is_valid_civil_date(CivilDate{ year: 2026, month: 4, day: 31 })

	if _ := parse_civil_date('2026-02-29') {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_input
		errors.destroy_error(err)
	}
	if _ := parse_civil_date('2026-03-3') {
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_input
		errors.destroy_error(err)
	}

	mut zero_ex := ExDateSet{}
	assert !zero_ex.is_initialized()
	assert zero_ex.len() == 0
	assert !zero_ex.contains_civil_date(d1)
	zero_ex.destroy()

	// Empty initialized ExDateSet is valid and distinct from zero value.
	empty_ts := []bclock.Timestamp{}
	empty_cd := []CivilDate{}
	mut empty_ex := new_exdate_set(empty_ts, empty_cd)!
	assert empty_ex.is_initialized()
	assert empty_ex.len() == 0
	empty_ex.destroy()
	empty_ex.destroy()

	// Subsecond EXDATE timestamp rejected.
	mut bad_inst := []bclock.Timestamp{len: 1}
	defer {
		unsafe { bad_inst.free() }
	}
	bad_inst[0] = bclock.parse('2026-03-31T09:00:00.5+02:00')!
	if mut ex_bad := new_exdate_set(bad_inst, empty_cd) {
		ex_bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_input
		errors.destroy_error(err)
	}

	// Unsorted + duplicate instants and civil dates are sorted and deduplicated.
	mut insts := []bclock.Timestamp{len: 3}
	defer {
		unsafe { insts.free() }
	}
	insts[0] = bclock.parse('2026-05-31T09:00:00+02:00')!
	insts[1] = bclock.parse('2026-03-31T07:00:00Z')!
	insts[2] = bclock.parse('2026-03-31T09:00:00+02:00')! // same UTC instant as insts[1]
	mut dates := []CivilDate{len: 3}
	defer {
		unsafe { dates.free() }
	}
	dates[0] = CivilDate{
		year:  2026
		month: 8
		day:   31
	}
	dates[1] = CivilDate{
		year:  2026
		month: 3
		day:   31
	}
	dates[2] = CivilDate{
		year:  2026
		month: 3
		day:   31
	}
	mut ex := new_exdate_set(insts, dates)!
	assert ex.is_initialized()
	assert ex.instant_count() == 2
	assert ex.civil_date_count() == 2
	assert ex.len() == 4
	assert ex.contains_instant(insts[1])
	assert ex.contains_instant(insts[2])
	assert ex.contains_civil_date(CivilDate{ year: 2026, month: 3, day: 31 })
	assert !ex.contains_civil_date(CivilDate{ year: 2026, month: 1, day: 31 })
	ex.destroy()
	assert !ex.is_initialized()
	ex.destroy()
}

fn test_rv07_jan31_to_mar31_rome_and_exdate() ! {
	mut rome := make_rome_2026_zone()!
	defer {
		rome.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}
	dtstart := bclock.parse('2026-01-31T09:00:00+01:00')!

	// 1. Explicit BYMONTHDAY=31 across 2026 Europe/Rome DST boundaries.
	mut br := compile('FREQ=MONTHLY;BYMONTHDAY=31', dtstart, &rome, h, .shift_forward_and_first_ambiguous)!
	defer {
		br.destroy()
	}
	assert br.is_initialized()
	assert br.rule().interval() == 1
	assert br.policy() == .shift_forward_and_first_ambiguous

	expected := [
		'2026-01-31T09:00:00+01:00',
		'2026-03-31T09:00:00+02:00',
		'2026-05-31T09:00:00+02:00',
		'2026-07-31T09:00:00+02:00',
		'2026-08-31T09:00:00+02:00',
		'2026-10-31T09:00:00+01:00',
		'2026-12-31T09:00:00+01:00',
	]!

	mut cur := br.first()!
	for i := 0; i < expected.len; i++ {
		if i > 0 {
			cur = br.next_after(cur)!
		}
		formatted := cur.format_rfc3339()!
		ok_eq := formatted == expected[i]
		unsafe { formatted.free() }
		assert ok_eq
	}
	if _ := br.next_after(cur) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		assert errors.category_of(err) == .not_found
		errors.destroy_error(err)
	}

	// 2. Implicit day-of-month from DTSTART (FREQ=MONTHLY without BYMONTHDAY).
	mut br_impl := compile('FREQ=MONTHLY', dtstart, &rome, h, .shift_forward_and_first_ambiguous)!
	defer {
		br_impl.destroy()
	}
	mar31_impl := br_impl.next_after(dtstart)!
	assert mar31_impl.unix_seconds() == 1774940400 // 2026-03-31T07:00:00Z = 09:00+02:00
	assert mar31_impl.offset_minutes() == 120

	// 3. EXDATE excluding March 31 by UTC instant -> skips directly to May 31.
	// Also verify BoundRule survives after both ZoneTable and ExDateSet are destroyed!
	mut rome_tmp := make_rome_2026_zone()!
	mut ex_inst := []bclock.Timestamp{len: 1}
	defer {
		unsafe { ex_inst.free() }
	}
	ex_inst[0] = bclock.parse('2026-03-31T09:00:00+02:00')!
	empty_cd := []CivilDate{}
	mut ex_by_inst := new_exdate_set(ex_inst, empty_cd)!
	mut br_ex_inst := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=31', dtstart, &ex_by_inst,
		&rome_tmp, h, .shift_forward_and_first_ambiguous)!
	defer {
		br_ex_inst.destroy()
	}
	ex_by_inst.destroy()
	rome_tmp.destroy()

	may31_a := br_ex_inst.next_after(dtstart)!
	may31_a_str := may31_a.format_rfc3339()!
	defer {
		unsafe { may31_a_str.free() }
	}
	assert may31_a_str == '2026-05-31T09:00:00+02:00'

	// 4. EXDATE excluding March 31 by CivilDate -> skips directly to May 31.
	empty_ts := []bclock.Timestamp{}
	mut ex_cd := []CivilDate{len: 1}
	defer {
		unsafe { ex_cd.free() }
	}
	ex_cd[0] = CivilDate{
		year:  2026
		month: 3
		day:   31
	}
	mut ex_by_date := new_exdate_set(empty_ts, ex_cd)!
	defer {
		ex_by_date.destroy()
	}
	mut br_ex_date := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=31', dtstart, &ex_by_date,
		&rome, h, .shift_forward_and_first_ambiguous)!
	defer {
		br_ex_date.destroy()
	}
	may31_b := br_ex_date.next_after(dtstart)!
	may31_b_str := may31_b.format_rfc3339()!
	defer {
		unsafe { may31_b_str.free() }
	}
	assert may31_b_str == '2026-05-31T09:00:00+02:00'
}

fn test_leap_year_vs_non_leap_and_century_2100() ! {
	empty := []calendar.ZoneTransition{}
	mut utc := calendar.new_zone_table('UTC', 'wide', 1704067200, 4260211200, 0, empty)!
	defer {
		utc.destroy()
	}

	// 2024 leap year: Jan 29 -> Feb 29 -> Mar 29.
	h_2024 := Horizon{
		from_utc:        1704067200 // 2024-01-01T00:00:00Z
		until_utc:       1735689600 // 2025-01-01T00:00:00Z
		max_transitions: 1
		max_candidates:  64
	}
	dt_2024 := bclock.parse('2024-01-29T10:00:00Z')!
	mut br_2024 := compile('FREQ=MONTHLY;BYMONTHDAY=29', dt_2024, &utc, h_2024, .fixed_offset)!
	defer {
		br_2024.destroy()
	}
	feb29_2024 := br_2024.next_after(dt_2024)!
	feb29_str := feb29_2024.format_rfc3339()!
	defer {
		unsafe { feb29_str.free() }
	}
	assert feb29_str == '2024-02-29T10:00:00Z'

	// 2026 non-leap year: Jan 29 -> Mar 29 (Feb 29 skipped).
	h_2026 := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 1
		max_candidates:  64
	}
	dt_2026 := bclock.parse('2026-01-29T10:00:00Z')!
	mut br_2026 := compile('FREQ=MONTHLY;BYMONTHDAY=29', dt_2026, &utc, h_2026, .fixed_offset)!
	defer {
		br_2026.destroy()
	}
	mar29_2026 := br_2026.next_after(dt_2026)!
	mar29_str := mar29_2026.format_rfc3339()!
	defer {
		unsafe { mar29_str.free() }
	}
	assert mar29_str == '2026-03-29T10:00:00Z'

	// Non-leap century 2100: 2096-02-29 + INTERVAL=12 -> 2104-02-29.
	h_cent := Horizon{
		from_utc:        3981260000
		until_utc:       4260211200
		max_transitions: 1
		max_candidates:  32
	}
	dt_2096 := bclock.parse('2096-02-29T14:30:00Z')!
	mut br_cent := compile('FREQ=MONTHLY;INTERVAL=12;BYMONTHDAY=29', dt_2096, &utc, h_cent,
		.fixed_offset)!
	defer {
		br_cent.destroy()
	}
	next_2104 := br_cent.next_after(dt_2096)!
	next_2104_str := next_2104.format_rfc3339()!
	defer {
		unsafe { next_2104_str.free() }
	}
	assert next_2104_str == '2104-02-29T14:30:00Z'
}

fn test_dst_rome_and_lord_howe_oracles() ! {
	mut rome := make_rome_2026_zone()!
	defer {
		rome.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}

	// 1. Europe/Rome 2026-03-29 02:30 nonexistent spring-forward gap.
	dt_gap := bclock.parse('2026-01-29T02:30:00+01:00')!
	mut br_shift := compile('FREQ=MONTHLY;BYMONTHDAY=29', dt_gap, &rome, h, .shift_forward_and_first_ambiguous)!
	defer {
		br_shift.destroy()
	}
	// Skips Feb 29 (nonexistent calendar date), shifts Mar 29 02:30 -> 03:30+02:00.
	mar29_shift := br_shift.next_after(dt_gap)!
	assert mar29_shift.unix_seconds() == 1774747800
	assert mar29_shift.offset_minutes() == 120
	mar29_shift_str := mar29_shift.format_rfc3339()!
	defer {
		unsafe { mar29_shift_str.free() }
	}
	assert mar29_shift_str == '2026-03-29T03:30:00+02:00'

	// Under .skip_nonexistent_and_first_ambiguous, Mar 29 02:30 is skipped -> Apr 29 02:30+02:00,
	// AND Mar 29 is NOT counted toward COUNT=2.
	mut br_skip := compile('FREQ=MONTHLY;BYMONTHDAY=29;COUNT=2', dt_gap, &rome, h, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_skip.destroy()
	}
	apr29_skip := br_skip.next_after(dt_gap)!
	apr29_skip_str := apr29_skip.format_rfc3339()!
	defer {
		unsafe { apr29_skip_str.free() }
	}
	assert apr29_skip_str == '2026-04-29T02:30:00+02:00'
	if _ := br_skip.next_after(apr29_skip) {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}

	// 2. Europe/Rome 2026-10-25 02:30 fall-back ambiguous -> first occurrence +02:00 only.
	dt_amb := bclock.parse('2026-09-25T02:30:00+02:00')!
	mut br_amb := compile('FREQ=MONTHLY;BYMONTHDAY=25', dt_amb, &rome, h, .shift_forward_and_first_ambiguous)!
	defer {
		br_amb.destroy()
	}
	oct25 := br_amb.next_after(dt_amb)!
	assert oct25.unix_seconds() == 1792888200
	assert oct25.offset_minutes() == 120
	oct25_str := oct25.format_rfc3339()!
	defer {
		unsafe { oct25_str.free() }
	}
	assert oct25_str == '2026-10-25T02:30:00+02:00'
	nov25 := br_amb.next_after(oct25)!
	nov25_str := nov25.format_rfc3339()!
	defer {
		unsafe { nov25_str.free() }
	}
	assert nov25_str == '2026-11-25T02:30:00+01:00'

	// 3. Australia/Lord_Howe 2026-10-04 02:15 30-minute spring-forward gap -> 02:45+11:00.
	mut lh := make_lord_howe_2026_zone()!
	defer {
		lh.destroy()
	}
	dt_lh := bclock.parse('2026-09-04T02:15:00+10:30')!
	mut br_lh := compile('FREQ=MONTHLY;BYMONTHDAY=4', dt_lh, &lh, h, .shift_forward_and_first_ambiguous)!
	defer {
		br_lh.destroy()
	}
	oct04 := br_lh.next_after(dt_lh)!
	assert oct04.unix_seconds() == 1791042300
	assert oct04.offset_minutes() == 660
	oct04_str := oct04.format_rfc3339()!
	defer {
		unsafe { oct04_str.free() }
	}
	assert oct04_str == '2026-10-04T02:45:00+11:00'

	mut br_lh_skip := compile('FREQ=MONTHLY;BYMONTHDAY=4', dt_lh, &lh, h, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_lh_skip.destroy()
	}
	nov04 := br_lh_skip.next_after(dt_lh)!
	nov04_str := nov04.format_rfc3339()!
	defer {
		unsafe { nov04_str.free() }
	}
	assert nov04_str == '2026-11-04T02:15:00+11:00'
}

fn test_interval_count_bymonthday_list_and_exdate_interaction() ! {
	empty := []calendar.ZoneTransition{}
	mut utc := calendar.new_zone_table('UTC', '2026a', 1767225600, 1798761600, 0, empty)!
	defer {
		utc.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 1
		max_candidates:  64
	}

	// BYMONTHDAY=15,31 with unsynchronized dtstart = Jan 20 -> skips Jan 15, starts at Jan 31.
	dt_unsync := bclock.parse('2026-01-20T08:00:00Z')!
	mut br_multi := compile('FREQ=MONTHLY;BYMONTHDAY=31,15;COUNT=4', dt_unsync, &utc, h,
		.fixed_offset)!
	defer {
		br_multi.destroy()
	}
	want_multi := [
		'2026-01-31T08:00:00Z',
		'2026-02-15T08:00:00Z',
		'2026-03-15T08:00:00Z',
		'2026-03-31T08:00:00Z',
	]!
	mut cur := br_multi.first()!
	for i := 0; i < want_multi.len; i++ {
		if i > 0 {
			cur = br_multi.next_after(cur)!
		}
		s := cur.format_rfc3339()!
		ok_eq := s == want_multi[i]
		unsafe { s.free() }
		assert ok_eq
	}
	if _ := br_multi.next_after(cur) {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}

	// COUNT=3 with EXDATE excluding occurrence #2 (Mar 31):
	// RRULE emits {Jan 31, Mar 31, May 31}; EXDATE removes Mar 31 -> {Jan 31, May 31}, then exhausted!
	dt31 := bclock.parse('2026-01-31T08:00:00Z')!
	empty_ts := []bclock.Timestamp{}
	mut ex_cd := []CivilDate{len: 1}
	defer {
		unsafe { ex_cd.free() }
	}
	ex_cd[0] = CivilDate{
		year:  2026
		month: 3
		day:   31
	}
	mut ex := new_exdate_set(empty_ts, ex_cd)!
	defer {
		ex.destroy()
	}
	mut br_cnt_ex := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=31;COUNT=3', dt31, &ex,
		&utc, h, .fixed_offset)!
	defer {
		br_cnt_ex.destroy()
	}
	o1 := br_cnt_ex.first()!
	assert o1.equals_instant(dt31)
	o2 := br_cnt_ex.next_after(o1)!
	o2_str := o2.format_rfc3339()!
	defer {
		unsafe { o2_str.free() }
	}
	assert o2_str == '2026-05-31T08:00:00Z'
	if _ := br_cnt_ex.next_after(o2) {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}

	// COUNT=1 excluded by EXDATE -> first() fails with err_exhausted.
	mut ex_jan := []CivilDate{len: 1}
	defer {
		unsafe { ex_jan.free() }
	}
	ex_jan[0] = CivilDate{
		year:  2026
		month: 1
		day:   31
	}
	mut ex1 := new_exdate_set(empty_ts, ex_jan)!
	defer {
		ex1.destroy()
	}
	mut br_empty := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=31;COUNT=1', dt31, &ex1,
		&utc, h, .fixed_offset)!
	defer {
		br_empty.destroy()
	}
	if _ := br_empty.first() {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}
}

fn test_horizon_boundaries_max_candidates_and_provisional_best() ! {
	mut rome := make_rome_2026_zone()!
	defer {
		rome.destroy()
	}

	// 1. Half-open until_utc exclusion: cand == until_utc -> calendar.err_zone_expired.
	// 2026-03-31T09:00:00+02:00 = 1774940400.
	dt31 := bclock.parse('2026-01-31T09:00:00+01:00')!
	h_exact_end := Horizon{
		from_utc:        1767225600
		until_utc:       1774940400
		max_transitions: 4
		max_candidates:  64
	}
	mut br_end := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt31, &rome, h_exact_end, .shift_forward_and_first_ambiguous)!
	defer {
		br_end.destroy()
	}
	if _ := br_end.next_after(dt31) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		assert errors.category_of(err) == .not_found
		errors.destroy_error(err)
	}

	// until_utc = 1774940401 (1 second after Mar 31 09:00+02:00) -> accepted!
	h_plus1 := Horizon{
		from_utc:        1767225600
		until_utc:       1774940401
		max_transitions: 4
		max_candidates:  64
	}
	mut br_ok := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt31, &rome, h_plus1, .shift_forward_and_first_ambiguous)!
	defer {
		br_ok.destroy()
	}
	got_mar31 := br_ok.next_after(dt31)!
	assert got_mar31.unix_seconds() == 1774940400

	// Query timestamps outside [from_utc, until_utc) -> calendar.err_zone_expired.
	before_from := bclock.new_timestamp(1767225599, 0, 0, .utc_z, 0, .manual)!
	if _ := br_ok.next_after(before_from) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
	at_until := bclock.new_timestamp(1774940401, 0, 0, .utc_z, 0, .manual)!
	if _ := br_ok.next_after(at_until) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// 2. max_candidates = 1 interrupts search on Jan 31 -> Mar 31 AND impossible Feb 30!
	h_mc1 := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  1
	}
	mut br_mc1 := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt31, &rome, h_mc1, .shift_forward_and_first_ambiguous)!
	defer {
		br_mc1.destroy()
	}
	if _ := br_mc1.next_after(dt31) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		assert errors.category_of(err) == .limit_exceeded
		errors.destroy_error(err)
	}

	// Impossible Feb 30 every year over 2-year horizon with max_candidates = 1 -> err_limit_exceeded.
	empty := []calendar.ZoneTransition{}
	mut utc_2y := calendar.new_zone_table('UTC', '2y', 1767225600, 1830297600, 0, empty)!
	defer {
		utc_2y.destroy()
	}
	dt_feb := bclock.parse('2026-02-01T00:00:00Z')!
	mut br_imp := compile('FREQ=MONTHLY;INTERVAL=12;BYMONTHDAY=30', dt_feb, &utc_2y,
		Horizon{
			from_utc:        1767225600
			until_utc:       1830297600
			max_transitions: 1
			max_candidates:  1
		}, .fixed_offset)!
	defer {
		br_imp.destroy()
	}
	if _ := br_imp.first() {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// 3. Adversarial synthetic 30-hour spring-forward jump (-15:00 -> +15:00):
	// Day 29 09:00 shifts forward to Mar 30 00:00Z (15:00+15:00), while Day 30 09:00+15:00
	// is Mar 29 18:00Z (6 hours earlier!). With max_candidates=1, MUST fail closed with
	// err_limit_exceeded and NEVER return provisional Day 29; with max_candidates=2, returns Day 30!
	mut big_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { big_trs.free() }
	}
	big_trs[0] = calendar.ZoneTransition{
		utc_sec:        1774796400 // 2026-03-29T15:00:00Z: 2026-03-29 00:00-15:00 -> 2026-03-30 06:00+15:00
		old_offset_sec: -54000     // -15:00
		new_offset_sec: 54000      // +15:00
	}
	mut synth := calendar.new_zone_table('Synth/Jump30h', '2026a', 1767225600, 1798761600,
		-54000, big_trs)!
	defer {
		synth.destroy()
	}
	dt_synth := bclock.parse('2026-01-29T09:00:00-15:00')!
	after_mar01 := bclock.parse('2026-03-01T16:00:00Z')! // 2026-03-01 01:00-15:00
	mut br_prov_fail := compile('FREQ=MONTHLY;BYMONTHDAY=29,30', dt_synth, &synth, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 2
		max_candidates:  1
	}, .shift_forward_and_first_ambiguous)!
	defer {
		br_prov_fail.destroy()
	}
	if _ := br_prov_fail.next_after(after_mar01) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	mut br_prov_ok := compile('FREQ=MONTHLY;BYMONTHDAY=29,30', dt_synth, &synth, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 2
		max_candidates:  2
	}, .shift_forward_and_first_ambiguous)!
	defer {
		br_prov_ok.destroy()
	}
	earliest := br_prov_ok.next_after(after_mar01)!
	// Day 30 09:00+15:00 = 2026-03-29T18:00:00Z (1774807200).
	assert earliest.unix_seconds() == 1774807200
	assert earliest.offset_minutes() == 900
}

fn test_compile_fail_closed_and_negative_epoch_and_subsecond_after() ! {
	mut rome := make_rome_2026_zone()!
	defer {
		rome.destroy()
	}
	h := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}
	dt31 := bclock.parse('2026-01-31T09:00:00+01:00')!

	// Uninitialized ZoneTable.
	empty_z := calendar.ZoneTable{}
	if mut b := compile('FREQ=MONTHLY', dt31, &empty_z, h, .fixed_offset) {
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_uninitialized
		errors.destroy_error(err)
	}

	// Uninitialized ExDateSet.
	empty_ex := ExDateSet{}
	if mut b := compile_with_exdates('FREQ=MONTHLY', dt31, &empty_ex, &rome, h, .shift_forward_and_first_ambiguous) {
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}

	// .unset DstPolicy -> err_invalid_rule.
	if mut b := compile('FREQ=MONTHLY', dt31, &rome, h, .unset) {
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_invalid_rule
		errors.destroy_error(err)
	}

	// .fixed_offset with active transitions -> err_policy_mismatch.
	if mut b := compile('FREQ=MONTHLY', dt31, &rome, h, .fixed_offset) {
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_policy_mismatch
		errors.destroy_error(err)
	}

	// max_transitions exceeded -> err_limit_exceeded.
	if mut b := compile('FREQ=MONTHLY', dt31, &rome, Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 1
		max_candidates:  64
	}, .shift_forward_and_first_ambiguous)
	{
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// Invalid Horizon bounds / non-positive limits / outside zone -> calendar.err_invalid_horizon.
	if mut b := compile('FREQ=MONTHLY', dt31, &rome, Horizon{
		from_utc:        1767225599
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}, .shift_forward_and_first_ambiguous)
	{
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_invalid_horizon
		errors.destroy_error(err)
	}

	// Non-minute historical LMT offset rejected; minute-aligned sub-horizon accepted.
	mut lmt_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { lmt_trs.free() }
	}
	lmt_trs[0] = calendar.ZoneTransition{
		utc_sec:        -2208988800
		old_offset_sec: 2998
		new_offset_sec: 3600
	}
	mut lmt_z := calendar.new_zone_table('Europe/Rome', 'hist', -2300000000, 1798761600,
		2998, lmt_trs)!
	defer {
		lmt_z.destroy()
	}
	if mut b := compile('FREQ=MONTHLY', dt31, &lmt_z, Horizon{
		from_utc:        -2300000000
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}, .shift_forward_and_first_ambiguous)
	{
		b.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_non_minute_offset
		errors.destroy_error(err)
	}
	mut br_sub_ok := compile('FREQ=MONTHLY', dt31, &lmt_z, h, .fixed_offset)!
	br_sub_ok.destroy()

	// Zero-value BoundRule fail-closed + idempotent destroy.
	mut zero_br := BoundRule{}
	assert !zero_br.is_initialized()
	if _ := zero_br.first() {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := zero_br.next_after(dt31) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	zero_br.destroy()

	// Negative epoch (1969-12-31 -> 1970-01-31 -> 1970-03-31) and fractional after timestamp.
	empty := []calendar.ZoneTransition{}
	mut neg_z := calendar.new_zone_table('UTC', 'neg', -86400 * 10, 86400 * 120, 0, empty)!
	defer {
		neg_z.destroy()
	}
	dt_neg := bclock.parse('1969-12-31T23:00:00Z')!
	mut br_neg := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt_neg, &neg_z, Horizon{
		from_utc:        -86400 * 10
		until_utc:       86400 * 120
		max_transitions: 1
		max_candidates:  32
	}, .fixed_offset)!
	defer {
		br_neg.destroy()
	}
	f_neg := br_neg.first()!
	assert f_neg.unix_seconds() == -3600
	jan70 := br_neg.next_after(f_neg)!
	jan70_str := jan70.format_rfc3339()!
	defer {
		unsafe { jan70_str.free() }
	}
	assert jan70_str == '1970-01-31T23:00:00Z'
	mar70 := br_neg.next_after(jan70)!
	mar70_str := mar70.format_rfc3339()!
	defer {
		unsafe { mar70_str.free() }
	}
	assert mar70_str == '1970-03-31T23:00:00Z'

	// Subsecond `after` precision: 1ns before matches exact second; 1ns after skips to next month.
	just_before := bclock.parse('1970-01-31T22:59:59.999999999Z')!
	just_after := bclock.parse('1970-01-31T23:00:00.000000001Z')!
	hit_jan := br_neg.next_after(just_before)!
	assert hit_jan.equals_instant(jan70)
	hit_mar := br_neg.next_after(just_after)!
	assert hit_mar.equals_instant(mar70)

	// Initialized BoundRule double destroy + post-destroy fail-closed.
	mut br_life := compile('FREQ=MONTHLY', dt31, &rome, h, .shift_forward_and_first_ambiguous)!
	assert br_life.is_initialized()
	br_life.destroy()
	assert !br_life.is_initialized()
	br_life.destroy()
	if _ := br_life.first() {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
	if _ := br_life.next_after(dt31) {
		assert false
	} else {
		assert errors.code_of(err) == err_uninitialized
		errors.destroy_error(err)
	}
}

fn test_adversarial_edge_cases_count_dtstart_apia_horizon_and_year9999() ! {
	// 1. Rev MEDIUM-1: DTSTART in the 2nd occurrence of a fall-back repeated hour
	//    (Europe/Rome 2026-10-25T02:30:00+01:00) is preserved as occurrence #1.
	mut rome := make_rome_2026_zone()!
	defer {
		rome.destroy()
	}
	h_2026 := Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}
	dt_amb2 := bclock.parse('2026-10-25T02:30:00+01:00')!
	mut br_amb2 := compile('FREQ=MONTHLY;COUNT=2', dt_amb2, &rome, h_2026, .shift_forward_and_first_ambiguous)!
	defer {
		br_amb2.destroy()
	}
	f_amb2 := br_amb2.first()!
	assert f_amb2.equals_instant(dt_amb2) && f_amb2.offset_minutes() == 60
	n_amb2 := br_amb2.next_after(f_amb2)!
	n_amb2_str := n_amb2.format_rfc3339()!
	defer {
		unsafe { n_amb2_str.free() }
	}
	assert n_amb2_str == '2026-11-25T02:30:00+01:00'
	if _ := br_amb2.next_after(n_amb2) {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}

	// 2. Adv HIGH-02: Nominal civil day preceding DTSTART (Mar 29 < Mar 30) never
	//    consumes COUNT even under a 30-hour forward jump where Mar 29 shifts later in UTC.
	mut tr30 := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { tr30.free() }
	}
	tr30[0] = calendar.ZoneTransition{
		utc_sec:        1774796400 // -15:00 -> +15:00
		old_offset_sec: -54000
		new_offset_sec: 54000
	}
	mut synth30 := calendar.new_zone_table('Synth/Jump30h', '2026a', 1767225600, 1798761600,
		-54000, tr30)!
	defer {
		synth30.destroy()
	}
	dt_mar30 := bclock.parse('2026-03-30T09:00:00+15:00')! // 1774807200
	mut br_h2 := compile('FREQ=MONTHLY;BYMONTHDAY=29,30;COUNT=1', dt_mar30, &synth30,
		h_2026, .shift_forward_and_first_ambiguous)!
	defer {
		br_h2.destroy()
	}
	got_h2 := br_h2.first()!
	assert got_h2.unix_seconds() == 1774807200 && got_h2.offset_minutes() == 900

	// 3. Adv HIGH-01: Shortened horizon under .skip_nonexistent_and_first_ambiguous + COUNT=1
	//    retains successor fall-back T1 so Mar 29 still consumes COUNT=1 (out-of-horizon -> 262002)
	//    and Mar 30 never appears as a phantom occurrence.
	mut tr_pair := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { tr_pair.free() }
	}
	tr_pair[0] = calendar.ZoneTransition{
		utc_sec:        1774796400 // -15:00 -> +15:00
		old_offset_sec: -54000
		new_offset_sec: 54000
	}
	tr_pair[1] = calendar.ZoneTransition{
		utc_sec:        1774818000 // +15:00 -> -15:00
		old_offset_sec: 54000
		new_offset_sec: -54000
	}
	mut synth_pair := calendar.new_zone_table('Synth/Pair30h', '2026a', 1767225600, 1798761600,
		-54000, tr_pair)!
	defer {
		synth_pair.destroy()
	}
	dt_mar01 := bclock.parse('2026-03-01T09:00:00-15:00')!
	h_short_pair := Horizon{
		from_utc:        1767225600
		until_utc:       1774814400 // between T0 and T1
		max_transitions: 2
		max_candidates:  64
	}
	mut br_h1 := compile('FREQ=MONTHLY;BYMONTHDAY=29,30;COUNT=1', dt_mar01, &synth_pair,
		h_short_pair, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_h1.destroy()
	}
	if _ := br_h1.first() {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}
	// With tight max_transitions=1, retaining T1 exceeds cap -> err_limit_exceeded.
	if mut br_h1_cap := compile('FREQ=MONTHLY;BYMONTHDAY=29,30;COUNT=1', dt_mar01, &synth_pair,
		Horizon{
			from_utc:        1767225600
			until_utc:       1774814400
			max_transitions: 1
			max_candidates:  64
		}, .skip_nonexistent_and_first_ambiguous)
	{
		br_h1_cap.destroy()
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// 4. Adv MEDIUM-01: COUNT=2 with EXDATE on occurrence #2 landing at exact until_utc ->
	//    returns calendar.err_zone_expired (262002), NOT err_exhausted (262206).
	dt_sep26 := bclock.parse('2026-09-26T09:00:00+02:00')!
	empty_ts := []bclock.Timestamp{}
	mut ex_oct26_cd := []CivilDate{len: 1}
	defer {
		unsafe { ex_oct26_cd.free() }
	}
	ex_oct26_cd[0] = CivilDate{
		year:  2026
		month: 10
		day:   26
	}
	mut ex_oct26 := new_exdate_set(empty_ts, ex_oct26_cd)!
	defer {
		ex_oct26.destroy()
	}
	mut br_m1 := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=26;COUNT=2', dt_sep26,
		&ex_oct26, &rome, Horizon{
			from_utc:        1767225600
			until_utc:       1793001600 // exact 2026-10-26T09:00:00+01:00
			max_transitions: 4
			max_candidates:  64
		}, .shift_forward_and_first_ambiguous)!
	defer {
		br_m1.destroy()
	}
	if _ := br_m1.next_after(dt_sep26) {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// 5. Adv MEDIUM-02: Out-of-horizon candidate never becomes provisional best ->
	//    with max_candidates=1 returns calendar.err_zone_expired (262002), not err_limit_exceeded.
	mut br_m2 := compile('FREQ=MONTHLY;BYMONTHDAY=29,30', dt_mar01, &synth30, Horizon{
		from_utc:        1767225600
		until_utc:       1774800000 // before Mar 29 shifted (1774828800) and Mar 30 (1774807200)
		max_transitions: 2
		max_candidates:  1
	}, .shift_forward_and_first_ambiguous)!
	defer {
		br_m2.destroy()
	}
	if _ := br_m2.first() {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// 6. Rev MEDIUM-2 / Adv LOW-01: Pacific/Apia 24h spring-forward jump (2011-12-30 -10:00 -> +14:00).
	//    Dec 30 shifted and Dec 31 normal map to the exact same UTC instant; deduplicated before COUNT=4!
	mut apia_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { apia_trs.free() }
	}
	apia_trs[0] = calendar.ZoneTransition{
		utc_sec:        1325239200 // 2011-12-30T10:00:00Z (-10:00 -> +14:00)
		old_offset_sec: -36000
		new_offset_sec: 50400
	}
	mut apia := calendar.new_zone_table('Pacific/Apia', '2011n', 1320105600, 1333238400,
		-36000, apia_trs)!
	defer {
		apia.destroy()
	}
	h_apia := Horizon{
		from_utc:        1320105600
		until_utc:       1333238400
		max_transitions: 2
		max_candidates:  64
	}
	dt_apia := bclock.parse('2011-11-30T10:00:00-10:00')!
	mut br_apia := compile('FREQ=MONTHLY;BYMONTHDAY=30,31;COUNT=4', dt_apia, &apia, h_apia,
		.shift_forward_and_first_ambiguous)!
	defer {
		br_apia.destroy()
	}
	a1 := br_apia.first()!
	a2 := br_apia.next_after(a1)!
	a3 := br_apia.next_after(a2)!
	a4 := br_apia.next_after(a3)!
	a1_s := a1.format_rfc3339()!
	a2_s := a2.format_rfc3339()!
	a3_s := a3.format_rfc3339()!
	a4_s := a4.format_rfc3339()!
	defer {
		unsafe {
			a1_s.free()
			a2_s.free()
			a3_s.free()
			a4_s.free()
		}
	}
	assert a1_s == '2011-11-30T10:00:00-10:00'
	assert a2_s == '2011-12-31T10:00:00+14:00'
	assert a3_s == '2012-01-30T10:00:00+14:00'
	assert a4_s == '2012-01-31T10:00:00+14:00'
	if _ := br_apia.next_after(a4) {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}
	// Civil EXDATE matches the RESOLVED local civil date (2011-12-31 after +24h shift).
	mut ex_dec31 := []CivilDate{len: 1}
	defer {
		unsafe { ex_dec31.free() }
	}
	ex_dec31[0] = CivilDate{
		year:  2011
		month: 12
		day:   31
	}
	mut ex_apia := new_exdate_set(empty_ts, ex_dec31)!
	defer {
		ex_apia.destroy()
	}
	mut br_apia_ex := compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=30', dt_apia, &ex_apia,
		&apia, h_apia, .shift_forward_and_first_ambiguous)!
	defer {
		br_apia_ex.destroy()
	}
	apia_after := br_apia_ex.next_after(dt_apia)!
	apia_after_s := apia_after.format_rfc3339()!
	defer {
		unsafe { apia_after_s.free() }
	}
	assert apia_after_s == '2012-01-30T10:00:00+14:00'

	// 7. Adv MEDIUM-04: Year 9999 spring-forward shifting into unrepresentable local year 10000
	//    is skipped and fails closed with err_exhausted (never returns unformattable timestamp).
	mut tr9999 := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { tr9999.free() }
	}
	tr9999[0] = calendar.ZoneTransition{
		utc_sec:        253402297200 // 9999-12-31T23:00:00Z
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	mut z9999 := calendar.new_zone_table('Synth/Y9999', '9999a', 253399622400, 253402300800,
		0, tr9999)!
	defer {
		z9999.destroy()
	}
	dt_9999 := bclock.parse('9999-12-01T23:30:00Z')!
	mut br_9999 := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt_9999, &z9999, Horizon{
		from_utc:        253399622400
		until_utc:       253402300800 // 10000-01-01T00:00:00Z
		max_transitions: 2
		max_candidates:  16
	}, .shift_forward_and_first_ambiguous)!
	defer {
		br_9999.destroy()
	}
	if _ := br_9999.first() {
		assert false
	} else {
		assert errors.code_of(err) == err_exhausted
		errors.destroy_error(err)
	}

	// Year 0000 boundary works and formats cleanly (0000 is leap: 91 days -> Mar 31 = -62159443200).
	empty_trs := []calendar.ZoneTransition{}
	mut z0000 := calendar.new_zone_table('UTC', '0000a', -62167219200, -62158000000, 0,
		empty_trs)!
	defer {
		z0000.destroy()
	}
	dt_0000 := bclock.parse('0000-01-31T00:00:00Z')!
	mut br_0000 := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt_0000, &z0000, Horizon{
		from_utc:        -62167219200
		until_utc:       -62158000000
		max_transitions: 1
		max_candidates:  16
	}, .fixed_offset)!
	defer {
		br_0000.destroy()
	}
	y0_first := br_0000.first()!
	y0_next := br_0000.next_after(y0_first)!
	y0_s := y0_next.format_rfc3339()!
	defer {
		unsafe { y0_s.free() }
	}
	assert y0_s == '0000-03-31T00:00:00Z'

	// 8. Rev MEDIUM-3: Stateless next_after on COUNT rules rescans from dtstart, so
	//    max_candidates bounds the prefix from dtstart.
	mut utc_2y := calendar.new_zone_table('UTC', '2y', 1767225600, 1830297600, 0, empty_trs)!
	defer {
		utc_2y.destroy()
	}
	dt_cnt := bclock.parse('2026-01-10T09:00:00Z')!
	mut br_cnt_tight := compile('FREQ=MONTHLY;COUNT=20', dt_cnt, &utc_2y, Horizon{
		from_utc:        1767225600
		until_utc:       1830297600
		max_transitions: 1
		max_candidates:  6
	}, .fixed_offset)!
	defer {
		br_cnt_tight.destroy()
	}
	mut c_cur := br_cnt_tight.first()!
	for _ in 0 .. 5 {
		c_cur = br_cnt_tight.next_after(c_cur)!
	}
	// 7th occurrence requires 7 probes from dtstart > max_candidates(6) -> err_limit_exceeded.
	if _ := br_cnt_tight.next_after(c_cur) {
		assert false
	} else {
		assert errors.code_of(err) == err_limit_exceeded
		errors.destroy_error(err)
	}

	// 9. Exact 512-byte valid expression accepted; max_i32 INTERVAL/COUNT accepted;
	//    mid-slice non-minute transition cleans up owned_trs with 0 LSan leaks.
	prefix_512 := 'FREQ=MONTHLY;INTERVAL='
	mut buf_512 := []u8{len: max_rule_len}
	defer {
		unsafe { buf_512.free() }
	}
	for i := 0; i < prefix_512.len; i++ {
		buf_512[i] = prefix_512[i]
	}
	for i := prefix_512.len; i < max_rule_len - 1; i++ {
		buf_512[i] = `0`
	}
	buf_512[max_rule_len - 1] = `1`
	expr_512 := unsafe { tos(buf_512.data, buf_512.len) }
	assert expr_512.len == 512
	r_512 := parse(expr_512)!
	assert r_512.is_valid() && r_512.interval() == 1

	r_max := parse('FREQ=MONTHLY;INTERVAL=2147483647;COUNT=2147483647')!
	assert r_max.interval() == 2147483647 && r_max.count() == 2147483647

	// 10. Adv-R2 HIGH-01: Year-9999 shift-forward with successor T1 reducing offset from +15:00
	//     to +05:00 (keeping Dec 30's shifted UTC inside year 9999) must be retained on short
	//     horizons so Dec 30 still consumes COUNT=1 (262002) and never emits phantom Dec 31 06:00Z!
	mut tr9999_pair := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { tr9999_pair.free() }
	}
	tr9999_pair[0] = calendar.ZoneTransition{
		utc_sec:        253402203600 // 9999-12-30T21:00:00Z (-15:00 -> +15:00)
		old_offset_sec: -54000
		new_offset_sec: 54000
	}
	tr9999_pair[1] = calendar.ZoneTransition{
		utc_sec:        253402250400 // 9999-12-31T10:00:00Z (+15:00 -> +05:00)
		old_offset_sec: 54000
		new_offset_sec: 18000
	}
	mut z9999_pair := calendar.new_zone_table('Synth/Y9999Pair', '9999a', 253399622400,
		253402300800, -54000, tr9999_pair)!
	defer {
		z9999_pair.destroy()
	}
	dt_9999_p := bclock.parse('9999-12-01T21:00:00-15:00')!
	mut br_9999_full := compile('FREQ=MONTHLY;BYMONTHDAY=30,31;COUNT=1', dt_9999_p, &z9999_pair,
		Horizon{
			from_utc:        253399622400
			until_utc:       253402300800
			max_transitions: 2
			max_candidates:  16
		}, .shift_forward_and_first_ambiguous)!
	defer {
		br_9999_full.destroy()
	}
	full_9999 := br_9999_full.first()!
	assert full_9999.unix_seconds() == 253402257600 // 9999-12-31T12:00:00Z (17:00+05:00)
	assert full_9999.offset_minutes() == 300

	mut br_9999_short := compile('FREQ=MONTHLY;BYMONTHDAY=30,31;COUNT=1', dt_9999_p, &z9999_pair,
		Horizon{
			from_utc:        253399622400
			until_utc:       253402243200 // 9999-12-31T08:00:00Z (between T0 and T1)
			max_transitions: 2
			max_candidates:  16
		}, .shift_forward_and_first_ambiguous)!
	defer {
		br_9999_short.destroy()
	}
	if _ := br_9999_short.first() {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// Year-9999 horizon ending before Dec 31 returns err_zone_expired (not err_exhausted).
	mut br_9999_exp := compile('FREQ=MONTHLY;BYMONTHDAY=31', dt_9999, &z9999, Horizon{
		from_utc:        253399622400
		until_utc:       253402200000 // before 9999-12-31
		max_transitions: 2
		max_candidates:  16
	}, .shift_forward_and_first_ambiguous)!
	defer {
		br_9999_exp.destroy()
	}
	if _ := br_9999_exp.first() {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	// 11. Adv-R2 HIGH-02: Fall-back transition exactly at zone.from_utc (+15:00 -> -15:00)
	//     must never extrapolate a pre-coverage UTC segment; Mar 30 resolves to its real
	//     in-coverage occurrence (2026-03-30T16:00:00Z) rather than being skipped to Mar 31.
	mut tr_from := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { tr_from.free() }
	}
	tr_from[0] = calendar.ZoneTransition{
		utc_sec:        1774796400 // 2026-03-29T15:00:00Z == zone.from_utc
		old_offset_sec: 54000
		new_offset_sec: -54000
	}
	mut z_from := calendar.new_zone_table('Synth/FallAtFrom', '2026a', 1774796400, 1777593600,
		54000, tr_from)!
	defer {
		z_from.destroy()
	}
	dt_from := bclock.parse('2026-03-29T01:00:00-15:00')! // 2026-03-29T16:00:00Z
	mut br_from := compile('FREQ=MONTHLY;BYMONTHDAY=30,31;COUNT=1', dt_from, &z_from,
		Horizon{
			from_utc:        1774796400
			until_utc:       1777593600
			max_transitions: 2
			max_candidates:  16
		}, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_from.destroy()
	}
	got_from := br_from.first()!
	assert got_from.unix_seconds() == 1774886400 // 2026-03-30T16:00:00Z (01:00-15:00)
	assert got_from.offset_minutes() == -900

	// 12. Adv-R3 HIGH-01 Counterexample A (shift-forward) & B (skip): final UTC segment
	//     in overlapping-transition resolver must strictly enforce zone_until_utc.
	mut tr_ov_a := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { tr_ov_a.free() }
	}
	tr_ov_a[0] = calendar.ZoneTransition{
		utc_sec:        1774746000 // 01:00Z: 0 -> +1h
		old_offset_sec: 0
		new_offset_sec: 3600
	}
	tr_ov_a[1] = calendar.ZoneTransition{
		utc_sec:        1774748700 // 01:45Z: +1h -> -1h
		old_offset_sec: 3600
		new_offset_sec: -3600
	}
	mut z_ov_a := calendar.new_zone_table('Synth/OvEndA', '2026a', 1767225600, 1774751400,
		0, tr_ov_a)!
	defer {
		z_ov_a.destroy()
	}
	dt_ov_a := bclock.parse('2026-03-01T01:30:00Z')!
	mut br_ov_a := compile('FREQ=MONTHLY;BYMONTHDAY=29;COUNT=1', dt_ov_a, &z_ov_a, Horizon{
		from_utc:        1767225600
		until_utc:       1774751400 // 02:30Z
		max_transitions: 2
		max_candidates:  16
	}, .shift_forward_and_first_ambiguous)!
	defer {
		br_ov_a.destroy()
	}
	got_ov_a := br_ov_a.first()!
	assert got_ov_a.unix_seconds() == 1774747800 && got_ov_a.offset_minutes() == 60

	mut tr_ov_b := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { tr_ov_b.free() }
	}
	tr_ov_b[0] = calendar.ZoneTransition{
		utc_sec:        1774796400 // -15h -> +15h
		old_offset_sec: -54000
		new_offset_sec: 54000
	}
	tr_ov_b[1] = calendar.ZoneTransition{
		utc_sec:        1774818000 // +15h -> -20h
		old_offset_sec: 54000
		new_offset_sec: -72000
	}
	mut z_ov_b := calendar.new_zone_table('Synth/OvEndB', '2026a', 1767225600, 1774821600,
		-54000, tr_ov_b)!
	defer {
		z_ov_b.destroy()
	}
	mut br_ov_b := compile('FREQ=MONTHLY;BYMONTHDAY=29,30;COUNT=1', dt_mar01, &z_ov_b,
		Horizon{
			from_utc:        1767225600
			until_utc:       1774821600
			max_transitions: 2
			max_candidates:  16
		}, .skip_nonexistent_and_first_ambiguous)!
	defer {
		br_ov_b.destroy()
	}
	got_ov_b := br_ov_b.first()!
	assert got_ov_b.unix_seconds() == 1774807200 && got_ov_b.offset_minutes() == 900

	// 13. Adv-R3 HIGH-02: Source ZoneTable terminating at 9999-12-31T08:00Z with only T0
	//     must NEVER extrapolate +15:00 past zone_until_utc to skip Dec 30 and emit phantom Dec 31.
	mut tr9999_only_t0 := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { tr9999_only_t0.free() }
	}
	tr9999_only_t0[0] = tr9999_pair[0]
	mut z9999_trunc := calendar.new_zone_table('Synth/Y9999Trunc', '9999a', 253399622400,
		253402243200, -54000, tr9999_only_t0)!
	defer {
		z9999_trunc.destroy()
	}
	mut br_9999_trunc := compile('FREQ=MONTHLY;BYMONTHDAY=30,31;COUNT=1', dt_9999_p, &z9999_trunc,
		Horizon{
			from_utc:        253399622400
			until_utc:       253402243200
			max_transitions: 2
			max_candidates:  16
		}, .shift_forward_and_first_ambiguous)!
	defer {
		br_9999_trunc.destroy()
	}
	if _ := br_9999_trunc.first() {
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_zone_expired
		errors.destroy_error(err)
	}

	mut mid_bad := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { mid_bad.free() }
	}
	mid_bad[0] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	mid_bad[1] = calendar.ZoneTransition{
		utc_sec:        1792890000
		old_offset_sec: 7200
		new_offset_sec: 3601 // non-minute second transition -> must free owned_trs cleanly!
	}
	mut z_mid_bad := calendar.new_zone_table('Synth/MidBad', '2026a', 1767225600, 1798761600,
		3600, mid_bad)!
	defer {
		z_mid_bad.destroy()
	}
	if mut b_bad := compile('FREQ=MONTHLY', dt_cnt, &z_mid_bad, h_2026, .shift_forward_and_first_ambiguous) {
		b_bad.destroy()
		assert false
	} else {
		assert errors.code_of(err) == calendar.err_non_minute_offset
		errors.destroy_error(err)
	}
}
