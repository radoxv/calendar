module main

import base.clock as bclock
import base.errors
import calendar
import calendar.rrule
import drift_v
import x.json2

fn make_rrule_drift_rome_2026() !calendar.ZoneTable {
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

fn make_rrule_drift_lord_howe_2026() !calendar.ZoneTable {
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

fn expect_rrule_parse_code(expr string, want_code int) bool {
	if _ := rrule.parse(expr) {
		return false
	} else {
		got := errors.code_of(err)
		errors.destroy_error(err)
		return got == want_code
	}
}

fn run_calendar_rrule_case(mut ctx drift_v.DriftContext, case_id string) ! {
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

	h_2026 := rrule.Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  64
	}

	match op {
		'rrule_parse_valid' {
			expr := ctx.when_str(case_id, 'text_arg')!
			r := rrule.parse(expr)!
			int_out = i64(r.interval())
			int_sec = i64(r.count())
			days := r.bymonthdays()
			defer {
				unsafe { days.free() }
			}
			if days.len == 3 {
				text_out = '${days[0]},${days[1]},${days[2]}'
			}
			zero := rrule.Rule{}
			bool_out = r.is_valid() && !zero.is_valid() && r.frequency() == .monthly
				&& r.bymonthday_count() == 3
		}
		'rrule_parse_unsupported' {
			expr := ctx.when_str(case_id, 'text_arg')!
			if _ := rrule.parse(expr) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			bool_out = expect_rrule_parse_code('FREQ=DAILY', rrule.err_unsupported_part)
				&& expect_rrule_parse_code('FREQ=WEEKLY', rrule.err_unsupported_part)
				&& expect_rrule_parse_code('FREQ=YEARLY', rrule.err_unsupported_part)
			bool_sec = expect_rrule_parse_code('FREQ=MONTHLY;WKST=MO', rrule.err_unsupported_part)
				&& expect_rrule_parse_code('FREQ=MONTHLY;UNTIL=20261231T000000Z', rrule.err_unsupported_part)
				&& expect_rrule_parse_code('FREQ=MONTHLY;BYMONTHDAY=-1', rrule.err_unsupported_part)
		}
		'rrule_parse_invalid' {
			expr := ctx.when_str(case_id, 'text_arg')!
			if _ := rrule.parse(expr) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			bool_out = expect_rrule_parse_code('FREQ=MONTHLY;INTERVAL=0', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;COUNT=0', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;BYMONTHDAY=0', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;BYMONTHDAY=32', rrule.err_invalid_rule)
			bool_sec = expect_rrule_parse_code('FREQ=MONTHLY;FREQ=MONTHLY', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('INTERVAL=2', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;FOO=BAR', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY\x00', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;BYMONTH=13', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;WKST=XX', rrule.err_invalid_rule)
				&& expect_rrule_parse_code('FREQ=MONTHLY;UNTIL=NOTADATE', rrule.err_invalid_rule)
		}
		'rrule_uninit_policy' {
			mut rome := make_rrule_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			dtstart := bclock.parse('2026-01-31T09:00:00+01:00')!
			if mut br := rrule.compile('FREQ=MONTHLY', dtstart, &rome, h_2026, .fixed_offset) {
				br.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			empty_z := calendar.ZoneTable{}
			mut z_ok := false
			if mut b1 := rrule.compile('FREQ=MONTHLY', dtstart, &empty_z, h_2026, .fixed_offset) {
				b1.destroy()
			} else {
				z_ok = errors.code_of(err) == calendar.err_uninitialized
				errors.destroy_error(err)
			}
			empty_ex := rrule.ExDateSet{}
			mut ex_ok := false
			if mut b2 := rrule.compile_with_exdates('FREQ=MONTHLY', dtstart, &empty_ex,
				&rome, h_2026, .shift_forward_and_first_ambiguous)
			{
				b2.destroy()
			} else {
				ex_ok = errors.code_of(err) == rrule.err_uninitialized
				errors.destroy_error(err)
			}
			bool_out = z_ok && ex_ok

			mut unset_ok := false
			if mut b3 := rrule.compile('FREQ=MONTHLY', dtstart, &rome, h_2026, .unset) {
				b3.destroy()
			} else {
				unset_ok = errors.code_of(err) == rrule.err_invalid_rule
				errors.destroy_error(err)
			}
			mut zero_br := rrule.BoundRule{}
			mut br_uninit_ok := false
			if _ := zero_br.next_after(dtstart) {
			} else {
				br_uninit_ok = errors.code_of(err) == rrule.err_uninitialized
				errors.destroy_error(err)
			}
			zero_br.destroy()
			bool_sec = unset_ok && br_uninit_ok
		}
		'rrule_non_minute_offset' {
			lmt_off := i32(ctx.when_int(case_id, 'int_input')!)
			mut trs := []calendar.ZoneTransition{len: 1}
			defer {
				unsafe { trs.free() }
			}
			trs[0] = calendar.ZoneTransition{
				utc_sec:        -2208988800
				old_offset_sec: lmt_off
				new_offset_sec: 3600
			}
			mut z := calendar.new_zone_table('Europe/Rome', 'hist', -2300000000, 1798761600,
				lmt_off, trs)!
			defer {
				z.destroy()
			}
			dtstart := bclock.parse('2026-01-31T09:00:00+01:00')!
			if mut br := rrule.compile('FREQ=MONTHLY', dtstart, &z, rrule.Horizon{
				from_utc:        -2300000000
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  64
			}, .shift_forward_and_first_ambiguous)
			{
				br.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut br_ok := rrule.compile('FREQ=MONTHLY', dtstart, &z, h_2026, .fixed_offset)!
			defer {
				br_ok.destroy()
			}
			bool_out = br_ok.is_initialized()
		}
		'rrule_jan31_mar31_rome' {
			expr := ctx.when_str(case_id, 'text_arg')!
			dt_str := ctx.when_str(case_id, 'text_extra')!
			mut rome := make_rrule_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			dtstart := bclock.parse(dt_str)!
			mut br := rrule.compile(expr, dtstart, &rome, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br.destroy()
			}
			mar31 := br.next_after(dtstart)!
			int_out = mar31.unix_seconds()
			int_sec = i64(mar31.offset_minutes())
			text_out = mar31.format_rfc3339()!

			may31 := br.next_after(mar31)!
			may31_str := may31.format_rfc3339()!
			bool_out = may31_str == '2026-05-31T09:00:00+02:00'
			unsafe { may31_str.free() }

			mut br_impl := rrule.compile('FREQ=MONTHLY', dtstart, &rome, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br_impl.destroy()
			}
			mar31_impl := br_impl.next_after(dtstart)!
			bool_sec = mar31_impl.equals_instant(mar31) && mar31_impl.offset_minutes() == 120
		}
		'rrule_exdate_mar31_may31' {
			expr := ctx.when_str(case_id, 'text_arg')!
			dt_str := ctx.when_str(case_id, 'text_extra')!
			mut rome := make_rrule_drift_rome_2026()!
			dtstart := bclock.parse(dt_str)!

			mut ex_inst := []bclock.Timestamp{len: 1}
			defer {
				unsafe { ex_inst.free() }
			}
			ex_inst[0] = bclock.parse('2026-03-31T09:00:00+02:00')!
			empty_cd := []rrule.CivilDate{}
			mut ex_by_inst := rrule.new_exdate_set(ex_inst, empty_cd)!
			mut br_inst := rrule.compile_with_exdates(expr, dtstart, &ex_by_inst, &rome,
				h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br_inst.destroy()
			}
			ex_by_inst.destroy()

			empty_ts := []bclock.Timestamp{}
			mut ex_cd := []rrule.CivilDate{len: 1}
			defer {
				unsafe { ex_cd.free() }
			}
			ex_cd[0] = rrule.parse_civil_date('2026-03-31')!
			mut ex_by_date := rrule.new_exdate_set(empty_ts, ex_cd)!
			mut br_date := rrule.compile_with_exdates(expr, dtstart, &ex_by_date, &rome,
				h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br_date.destroy()
			}
			mut br_cnt := rrule.compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=31;COUNT=3',
				dtstart, &ex_by_date, &rome, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br_cnt.destroy()
			}
			ex_by_date.destroy()
			rome.destroy()

			may31_a := br_inst.next_after(dtstart)!
			may31_b := br_date.next_after(dtstart)!
			int_out = may31_a.unix_seconds()
			int_sec = i64(may31_a.offset_minutes())
			text_out = may31_a.format_rfc3339()!
			bool_out = may31_b.equals_instant(may31_a) && may31_b.offset_minutes() == 120

			cnt_may := br_cnt.next_after(dtstart)!
			mut cnt_ex_ok := false
			if _ := br_cnt.next_after(cnt_may) {
			} else {
				cnt_ex_ok = errors.code_of(err) == rrule.err_exhausted
				errors.destroy_error(err)
			}
			bool_sec = cnt_may.equals_instant(may31_a) && cnt_ex_ok
		}
		'rrule_leap_and_century' {
			expr := ctx.when_str(case_id, 'text_arg')!
			cent_str := ctx.when_str(case_id, 'text_extra')!
			empty := []calendar.ZoneTransition{}
			mut utc := calendar.new_zone_table('UTC', 'wide', 1704067200, 4260211200,
				0, empty)!
			defer {
				utc.destroy()
			}
			dt_2024 := bclock.parse('2024-01-29T10:00:00Z')!
			mut br_2024 := rrule.compile(expr, dt_2024, &utc, rrule.Horizon{
				from_utc:        1704067200
				until_utc:       1735689600
				max_transitions: 1
				max_candidates:  64
			}, .fixed_offset)!
			defer {
				br_2024.destroy()
			}
			feb29_2024 := br_2024.next_after(dt_2024)!
			feb29_str := feb29_2024.format_rfc3339()!
			bool_out = feb29_str == '2024-02-29T10:00:00Z'
			unsafe { feb29_str.free() }

			dt_2026 := bclock.parse('2026-01-29T10:00:00Z')!
			mut br_2026 := rrule.compile(expr, dt_2026, &utc, h_2026, .fixed_offset)!
			defer {
				br_2026.destroy()
			}
			mar29_2026 := br_2026.next_after(dt_2026)!
			mar29_str := mar29_2026.format_rfc3339()!
			bool_sec = mar29_str == '2026-03-29T10:00:00Z'
			unsafe { mar29_str.free() }

			dt_2096 := bclock.parse(cent_str)!
			cent_expr := '${expr};INTERVAL=12'
			defer {
				unsafe { cent_expr.free() }
			}
			mut br_cent := rrule.compile(cent_expr, dt_2096, &utc, rrule.Horizon{
				from_utc:        3981260000
				until_utc:       4260211200
				max_transitions: 1
				max_candidates:  32
			}, .fixed_offset)!
			defer {
				br_cent.destroy()
			}
			next_2104 := br_cent.next_after(dt_2096)!
			text_out = next_2104.format_rfc3339()!
		}
		'rrule_rome_dst' {
			expr := ctx.when_str(case_id, 'text_arg')!
			dt_str := ctx.when_str(case_id, 'text_extra')!
			mut rome := make_rrule_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			dt_gap := bclock.parse(dt_str)!
			mut br_shift := rrule.compile(expr, dt_gap, &rome, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br_shift.destroy()
			}
			mar29 := br_shift.next_after(dt_gap)!
			int_out = mar29.unix_seconds()
			text_out = mar29.format_rfc3339()!

			mut br_skip := rrule.compile(expr, dt_gap, &rome, h_2026, .skip_nonexistent_and_first_ambiguous)!
			defer {
				br_skip.destroy()
			}
			apr29 := br_skip.next_after(dt_gap)!
			apr29_str := apr29.format_rfc3339()!
			bool_out = mar29.offset_minutes() == 120 && apr29_str == '2026-04-29T02:30:00+02:00'
			unsafe { apr29_str.free() }

			dt_amb := bclock.parse('2026-09-25T02:30:00+02:00')!
			mut br_amb := rrule.compile('FREQ=MONTHLY;BYMONTHDAY=25', dt_amb, &rome, h_2026,
				.shift_forward_and_first_ambiguous)!
			defer {
				br_amb.destroy()
			}
			oct25 := br_amb.next_after(dt_amb)!
			int_sec = oct25.unix_seconds()
			nov25 := br_amb.next_after(oct25)!
			nov25_str := nov25.format_rfc3339()!
			// Also verify DTSTART in the 2nd fall-back hour is preserved as occurrence #1.
			dt_amb2 := bclock.parse('2026-10-25T02:30:00+01:00')!
			mut br_amb2 := rrule.compile('FREQ=MONTHLY;COUNT=2', dt_amb2, &rome, h_2026,
				.shift_forward_and_first_ambiguous)!
			defer {
				br_amb2.destroy()
			}
			f_amb2 := br_amb2.first()!
			bool_sec = oct25.offset_minutes() == 120 && nov25_str == '2026-11-25T02:30:00+01:00'
				&& f_amb2.equals_instant(dt_amb2) && f_amb2.offset_minutes() == 60
			unsafe { nov25_str.free() }
		}
		'rrule_lord_howe_dst' {
			expr := ctx.when_str(case_id, 'text_arg')!
			dt_str := ctx.when_str(case_id, 'text_extra')!
			mut lh := make_rrule_drift_lord_howe_2026()!
			defer {
				lh.destroy()
			}
			dt_lh := bclock.parse(dt_str)!
			mut br_lh := rrule.compile(expr, dt_lh, &lh, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				br_lh.destroy()
			}
			oct04 := br_lh.next_after(dt_lh)!
			int_out = oct04.unix_seconds()
			int_sec = i64(oct04.offset_minutes())
			text_out = oct04.format_rfc3339()!

			mut br_skip := rrule.compile(expr, dt_lh, &lh, h_2026, .skip_nonexistent_and_first_ambiguous)!
			defer {
				br_skip.destroy()
			}
			nov04 := br_skip.next_after(dt_lh)!
			nov04_str := nov04.format_rfc3339()!
			bool_out = nov04_str == '2026-11-04T02:15:00+11:00'
			unsafe { nov04_str.free() }
		}
		'rrule_horizon_boundaries' {
			from_u := ctx.when_int(case_id, 'int_input')!
			until_u := ctx.when_int(case_id, 'int_arg')!
			mut rome := make_rrule_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			dt31 := bclock.parse('2026-01-31T09:00:00+01:00')!
			mut br_end := rrule.compile('FREQ=MONTHLY;BYMONTHDAY=31', dt31, &rome, rrule.Horizon{
				from_utc:        from_u
				until_utc:       until_u
				max_transitions: 4
				max_candidates:  64
			}, .shift_forward_and_first_ambiguous)!
			defer {
				br_end.destroy()
			}
			if _ := br_end.next_after(dt31) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}

			mut br_plus1 := rrule.compile('FREQ=MONTHLY;BYMONTHDAY=31', dt31, &rome,
				rrule.Horizon{
					from_utc:        from_u
					until_utc:       until_u + 1
					max_transitions: 4
					max_candidates:  64
				}, .shift_forward_and_first_ambiguous)!
			defer {
				br_plus1.destroy()
			}
			got := br_plus1.next_after(dt31)!
			bool_out = got.unix_seconds() == until_u

			before_from := bclock.new_timestamp(from_u - 1, 0, 0, .utc_z, 0, .manual)!
			mut before_ok := false
			if _ := br_plus1.next_after(before_from) {
			} else {
				before_ok = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
			at_until := bclock.new_timestamp(until_u + 1, 0, 0, .utc_z, 0, .manual)!
			mut until_ok := false
			if _ := br_plus1.next_after(at_until) {
			} else {
				until_ok = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
			// COUNT=2 with EXDATE on occurrence #2 at exact until_utc -> calendar.err_zone_expired.
			dt_sep26 := bclock.parse('2026-09-26T09:00:00+02:00')!
			empty_ts := []bclock.Timestamp{}
			mut ex_oct26_cd := []rrule.CivilDate{len: 1}
			defer {
				unsafe { ex_oct26_cd.free() }
			}
			ex_oct26_cd[0] = rrule.parse_civil_date('2026-10-26')!
			mut ex_oct26 := rrule.new_exdate_set(empty_ts, ex_oct26_cd)!
			defer {
				ex_oct26.destroy()
			}
			mut br_ex_end := rrule.compile_with_exdates('FREQ=MONTHLY;BYMONTHDAY=26;COUNT=2',
				dt_sep26, &ex_oct26, &rome, rrule.Horizon{
					from_utc:        from_u
					until_utc:       1793001600
					max_transitions: 4
					max_candidates:  64
				}, .shift_forward_and_first_ambiguous)!
			defer {
				br_ex_end.destroy()
			}
			mut ex_end_ok := false
			if _ := br_ex_end.next_after(dt_sep26) {
			} else {
				ex_end_ok = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
			bool_sec = before_ok && until_ok && ex_end_ok
		}
		'rrule_max_candidates' {
			expr := ctx.when_str(case_id, 'text_arg')!
			dt_str := ctx.when_str(case_id, 'text_extra')!
			max_cands := int(ctx.when_int(case_id, 'int_limit')!)
			mut rome := make_rrule_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			dt31 := bclock.parse(dt_str)!
			mut br_mc1 := rrule.compile(expr, dt31, &rome, rrule.Horizon{
				from_utc:        1767225600
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  max_cands
			}, .shift_forward_and_first_ambiguous)!
			defer {
				br_mc1.destroy()
			}
			if _ := br_mc1.next_after(dt31) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}

			// Impossible Feb 30 with max_candidates = 1.
			empty := []calendar.ZoneTransition{}
			mut utc_2y := calendar.new_zone_table('UTC', '2y', 1767225600, 1830297600,
				0, empty)!
			defer {
				utc_2y.destroy()
			}
			dt_feb := bclock.parse('2026-02-01T00:00:00Z')!
			mut br_imp := rrule.compile('FREQ=MONTHLY;INTERVAL=12;BYMONTHDAY=30', dt_feb,
				&utc_2y, rrule.Horizon{
					from_utc:        1767225600
					until_utc:       1830297600
					max_transitions: 1
					max_candidates:  max_cands
				}, .fixed_offset)!
			defer {
				br_imp.destroy()
			}
			if _ := br_imp.first() {
			} else {
				bool_out = errors.code_of(err) == rrule.err_limit_exceeded
				errors.destroy_error(err)
			}

			// Synthetic 30h spring jump: max_candidates=1 refuses provisional best; max_candidates=2 returns Day 30.
			mut big_trs := []calendar.ZoneTransition{len: 1}
			defer {
				unsafe { big_trs.free() }
			}
			big_trs[0] = calendar.ZoneTransition{
				utc_sec:        1774796400
				old_offset_sec: -54000
				new_offset_sec: 54000
			}
			mut synth := calendar.new_zone_table('Synth/Jump30h', '2026a', 1767225600,
				1798761600, -54000, big_trs)!
			defer {
				synth.destroy()
			}
			dt_synth := bclock.parse('2026-01-29T09:00:00-15:00')!
			after_mar := bclock.parse('2026-03-01T16:00:00Z')!
			mut br_p1 := rrule.compile('FREQ=MONTHLY;BYMONTHDAY=29,30', dt_synth, &synth,
				rrule.Horizon{
					from_utc:        1767225600
					until_utc:       1798761600
					max_transitions: 2
					max_candidates:  max_cands
				}, .shift_forward_and_first_ambiguous)!
			defer {
				br_p1.destroy()
			}
			mut prov_refused := false
			if _ := br_p1.next_after(after_mar) {
			} else {
				prov_refused = errors.code_of(err) == rrule.err_limit_exceeded
				errors.destroy_error(err)
			}
			mut br_p2 := rrule.compile('FREQ=MONTHLY;BYMONTHDAY=29,30', dt_synth, &synth,
				rrule.Horizon{
					from_utc:        1767225600
					until_utc:       1798761600
					max_transitions: 2
					max_candidates:  max_cands + 1
				}, .shift_forward_and_first_ambiguous)!
			defer {
				br_p2.destroy()
			}
			earliest := br_p2.next_after(after_mar)!
			int_out = earliest.unix_seconds()
			bool_sec = prov_refused && earliest.offset_minutes() == 900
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

fn test_calendar_rrule_contract() ! {
	cases := [
		'rrule-parse-valid-and-normalized',
		'rrule-parse-unsupported-parts-rejected',
		'rrule-parse-invalid-and-conflicts-rejected',
		'rrule-uninitialized-and-policy-mismatch-rejected',
		'rrule-non-minute-offset-rejected',
		'rrule-jan31-skips-feb-to-mar31-rome-dst',
		'rrule-exdate-skips-mar31-to-may31-and-count',
		'rrule-leap-vs-non-leap-and-century-2100',
		'rrule-rome-2026-spring-gap-and-fall-ambiguous',
		'rrule-lord-howe-2026-30min-spring-gap',
		'rrule-horizon-half-open-and-until-utc-rejected',
		'rrule-max-candidates-one-and-no-provisional-best',
	]
	defer {
		unsafe { cases.free() }
	}
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'calendar-rrule'
		test:     'tools.drift.tests.calendar_rrule_drift_test#test_calendar_rrule_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_calendar_rrule_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
