module main

import base.clock as bclock
import base.errors
import calendar
import calendar.cron
import drift_v
import x.json2

fn make_drift_rome_2026() !calendar.ZoneTable {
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

fn make_drift_lord_howe_2026() !calendar.ZoneTable {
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

fn run_calendar_cron_case(mut ctx drift_v.DriftContext, case_id string) ! {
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

	h_2026 := cron.Horizon{
		from_utc:        1767225600
		until_utc:       1798761600
		max_transitions: 4
		max_candidates:  400
	}

	match op {
		'cron_uninitialized' {
			empty_z := calendar.ZoneTable{}
			if mut bs := cron.compile('0 9 * * *', &empty_z, h_2026, .fixed_offset) {
				bs.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut zero_bs := cron.BoundSchedule{}
			ts := bclock.new_timestamp(1767225600, 0, 0, .utc_z, 0, .manual)!
			if _ := zero_bs.next_after(ts) {
			} else {
				bool_out = errors.code_of(err) == cron.err_uninitialized
				errors.destroy_error(err)
			}
			zero_bs.destroy()
		}
		'cron_invalid_compile' {
			mut rome := make_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			if mut bs := cron.compile('0 9 * * *', &rome, h_2026, .fixed_offset) {
				bs.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut unset_ok := false
			if mut bs2 := cron.compile('0 9 * * *', &rome, h_2026, .unset) {
				bs2.destroy()
			} else {
				unset_ok = errors.code_of(err) == cron.err_invalid_schedule
				errors.destroy_error(err)
			}
			mut limit_ok := false
			if mut bs3 := cron.compile('0 9 * * *', &rome, cron.Horizon{
				from_utc:        1767225600
				until_utc:       1798761600
				max_transitions: 1
				max_candidates:  400
			}, .shift_forward_and_first_ambiguous)
			{
				bs3.destroy()
			} else {
				limit_ok = errors.code_of(err) == cron.err_limit_exceeded
				errors.destroy_error(err)
			}
			bool_out = unset_ok && limit_ok
			if mut bs4 := cron.compile('0 9 * * *', &rome, cron.Horizon{
				from_utc:        1767225599
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  400
			}, .shift_forward_and_first_ambiguous)
			{
				bs4.destroy()
			} else {
				bool_sec = errors.code_of(err) == calendar.err_invalid_horizon
				errors.destroy_error(err)
			}
		}
		'cron_non_minute_offset' {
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
			if mut bs := cron.compile('0 9 * * *', &z, cron.Horizon{
				from_utc:        -2300000000
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  400
			}, .shift_forward_and_first_ambiguous)
			{
				bs.destroy()
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			// Minute-aligned 2026 sub-horizon compiles cleanly.
			mut bs_ok := cron.compile('0 9 * * *', &z, h_2026, .fixed_offset)!
			defer {
				bs_ok.destroy()
			}
			bool_out = bs_ok.is_initialized()
		}
		'cron_rome_spring_gap' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			mut rome := make_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			after := bclock.parse(after_str)!
			mut bs_shift := cron.compile(expr, &rome, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				bs_shift.destroy()
			}
			run_ts := bs_shift.next_after(after)!
			int_out = run_ts.unix_seconds()
			int_sec = i64(run_ts.offset_minutes())
			text_out = run_ts.format_rfc3339()!

			mut bs_skip := cron.compile(expr, &rome, h_2026, .skip_nonexistent_and_first_ambiguous)!
			defer {
				bs_skip.destroy()
			}
			if _ := bs_skip.next_after(after) {
			} else {
				bool_out = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
		}
		'cron_rome_fall_ambiguous' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			mut rome := make_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			after := bclock.parse(after_str)!
			mut bs := cron.compile(expr, &rome, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				bs.destroy()
			}
			first_ts := bs.next_after(after)!
			int_out = first_ts.unix_seconds()
			int_sec = i64(first_ts.offset_minutes())
			text_out = first_ts.format_rfc3339()!
			if _ := bs.next_after(first_ts) {
			} else {
				bool_out = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
		}
		'cron_lord_howe_spring_gap' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			mut lh := make_drift_lord_howe_2026()!
			defer {
				lh.destroy()
			}
			after := bclock.parse(after_str)!
			mut bs := cron.compile(expr, &lh, h_2026, .shift_forward_and_first_ambiguous)!
			defer {
				bs.destroy()
			}
			run_ts := bs.next_after(after)!
			int_out = run_ts.unix_seconds()
			int_sec = i64(run_ts.offset_minutes())
			text_out = run_ts.format_rfc3339()!
		}
		'cron_horizon_boundaries' {
			from_utc := ctx.when_int(case_id, 'int_input')!
			until_utc := ctx.when_int(case_id, 'int_arg')!
			empty := []calendar.ZoneTransition{}
			mut z := calendar.new_zone_table('UTC', '2026a', from_utc, until_utc, 0, empty)!
			h := cron.Horizon{
				from_utc:        from_utc
				until_utc:       until_utc
				max_transitions: 1
				max_candidates:  64
			}
			mut bs_end := cron.compile('0 1 * * *', &z, h, .fixed_offset)!
			defer {
				bs_end.destroy()
			}
			mut bs_in := cron.compile('59 0 * * *', &z, h, .fixed_offset)!
			defer {
				bs_in.destroy()
			}
			z.destroy()

			at_from := bclock.new_timestamp(from_utc, 0, 0, .utc_z, 0, .manual)!
			if _ := bs_end.next_after(at_from) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			before_from := bclock.new_timestamp(from_utc - 1, 0, 0, .utc_z, 0, .manual)!
			mut before_ok := false
			if _ := bs_in.next_after(before_from) {
			} else {
				before_ok = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
			at_until := bclock.new_timestamp(until_utc, 0, 0, .utc_z, 0, .manual)!
			mut until_ok := false
			if _ := bs_in.next_after(at_until) {
			} else {
				until_ok = errors.code_of(err) == calendar.err_zone_expired
				errors.destroy_error(err)
			}
			bool_out = before_ok && until_ok
			in_ts := bs_in.next_after(at_from)!
			bool_sec = in_ts.unix_seconds() == until_utc - 60
		}
		'cron_max_candidates_impossible' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			max_cands := int(ctx.when_int(case_id, 'int_limit')!)
			mut rome := make_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			mut bs := cron.compile(expr, &rome, cron.Horizon{
				from_utc:        1767225600
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  max_cands
			}, .shift_forward_and_first_ambiguous)!
			defer {
				bs.destroy()
			}
			after := bclock.parse(after_str)!
			if _ := bs.next_after(after) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
		}
		'cron_max_candidates_matching' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			max_cands := int(ctx.when_int(case_id, 'int_limit')!)
			mut rome := make_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			after := bclock.parse(after_str)!
			mut bs_tight := cron.compile(expr, &rome, cron.Horizon{
				from_utc:        1767225600
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  max_cands
			}, .shift_forward_and_first_ambiguous)!
			defer {
				bs_tight.destroy()
			}
			if _ := bs_tight.next_after(after) {
			} else {
				ok = false
				err_code = '${errors.code_of(err)}'
				category = errors.code_name(errors.category_of(err))
				errors.destroy_error(err)
			}
			mut bs_ok := cron.compile(expr, &rome, cron.Horizon{
				from_utc:        1767225600
				until_utc:       1798761600
				max_transitions: 4
				max_candidates:  max_cands + 3
			}, .shift_forward_and_first_ambiguous)!
			defer {
				bs_ok.destroy()
			}
			got := bs_ok.next_after(after)!
			int_out = got.unix_seconds()
			bool_out = got.offset_minutes() == 120
		}
		'cron_neg_epoch_and_leap' {
			neg_sec := ctx.when_int(case_id, 'int_input')!
			leap_expr := ctx.when_str(case_id, 'text_arg')!
			leap_after_str := ctx.when_str(case_id, 'text_extra')!
			empty := []calendar.ZoneTransition{}
			mut z := calendar.new_zone_table('UTC', 'wide', -86400, 4260211200, 0, empty)!
			defer {
				z.destroy()
			}
			mut bs_neg := cron.compile('0 0 1 1 *', &z, cron.Horizon{
				from_utc:        -86400
				until_utc:       86400
				max_transitions: 1
				max_candidates:  10
			}, .fixed_offset)!
			defer {
				bs_neg.destroy()
			}
			neg_ts := bclock.new_timestamp(neg_sec, 0, 0, .utc_z, 0, .manual)!
			epoch_ts := bs_neg.next_after(neg_ts)!
			int_out = epoch_ts.unix_seconds()

			mut bs_leap := cron.compile(leap_expr, &z, cron.Horizon{
				from_utc:        3981260000
				until_utc:       4260211200
				max_transitions: 1
				max_candidates:  3000
			}, .fixed_offset)!
			defer {
				bs_leap.destroy()
			}
			leap_after := bclock.parse(leap_after_str)!
			leap_next := bs_leap.next_after(leap_after)!
			text_out = leap_next.format_rfc3339()!
		}
		'cron_first_divergence_diff' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			max_occ := int(ctx.when_int(case_id, 'int_limit')!)
			mut rome_a := make_drift_rome_2026()!
			defer {
				rome_a.destroy()
			}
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
			mut rome_b := calendar.new_zone_table('Europe/Rome', '2026b', 1767225600,
				1798761600, 3600, trs_b)!
			defer {
				rome_b.destroy()
			}
			after := bclock.parse(after_str)!
			rep := cron.first_divergence(expr, &rome_a, &rome_b, h_2026, .shift_forward_and_first_ambiguous,
				after, max_occ)!
			int_out = i64(rep.divergence_index)
			int_sec = i64(rep.checked_count)
			text_out = '${rep.status}'
			// Oct 18 2026 09:00+02:00 = 1792306800 (A) vs 09:00+01:00 = 1792310400 (B).
			h_asym := cron.Horizon{
				from_utc:        1792281600
				until_utc:       1792308600
				max_transitions: 4
				max_candidates:  10
			}
			t_asym := bclock.parse('2026-10-18T00:00:00Z')!
			asym := cron.first_divergence(expr, &rome_a, &rome_b, h_asym, .shift_forward_and_first_ambiguous,
				t_asym, 5)!
			bool_out = rep.has_a && rep.has_b && rep.a_timestamp.unix_seconds() == 1792306800
				&& rep.b_timestamp.unix_seconds() == 1792310400
				&& rep.a_timestamp.offset_minutes() == 120
				&& rep.b_timestamp.offset_minutes() == 60 && asym.status == .diverged
				&& asym.has_a && !asym.has_b && asym.b_expired
		}
		'cron_first_divergence_agree_exhaust' {
			expr := ctx.when_str(case_id, 'text_arg')!
			after_str := ctx.when_str(case_id, 'text_extra')!
			max_occ := int(ctx.when_int(case_id, 'int_limit')!)
			mut rome := make_drift_rome_2026()!
			defer {
				rome.destroy()
			}
			after := bclock.parse(after_str)!
			agreed := cron.first_divergence(expr, &rome, &rome, h_2026, .shift_forward_and_first_ambiguous,
				after, max_occ)!
			late := bclock.parse('2026-12-27T00:00:00Z')!
			exhausted := cron.first_divergence(expr, &rome, &rome, h_2026, .shift_forward_and_first_ambiguous,
				late, max_occ)!
			int_out = i64(agreed.checked_count)
			int_sec = i64(exhausted.checked_count)
			text_out = '${exhausted.status}'
			bool_out = agreed.status == .agreed && exhausted.a_expired && exhausted.b_expired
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

fn test_calendar_cron_contract() ! {
	cases := [
		'cron-uninitialized-zone-and-schedule-rejected',
		'cron-invalid-horizon-policy-and-limits-rejected',
		'cron-non-minute-offset-rejected',
		'cron-rome-2026-spring-forward-gap',
		'cron-rome-2026-fall-back-ambiguous-first',
		'cron-lord-howe-2026-30min-spring-gap',
		'cron-horizon-exact-boundaries-and-until-utc-rejected',
		'cron-max-candidates-one-interrupts-impossible-cron',
		'cron-max-candidates-one-interrupts-matching-cron',
		'cron-negative-epoch-and-leap-century',
		'cron-first-divergence-100-occurrences',
		'cron-first-divergence-agreement-and-horizon-exhaustion',
	]
	defer {
		unsafe { cases.free() }
	}
	outcome := drift_v.run_drift_case(drift_v.RunOptions{
		contract: 'calendar-cron'
		test:     'tools.drift.tests.calendar_cron_drift_test#test_calendar_cron_contract'
		cases:    cases
	}, fn (mut ctx drift_v.DriftContext) ! {
		for cid in ctx.cases {
			run_calendar_cron_case(mut ctx, cid)!
		}
	})!
	assert outcome == 'passed'
}
