// Module cron binds strict 5-field civil cron expressions to a SHA-256 verified
// calendar.ZoneTable over an explicit half-open Horizon [from_utc, until_utc)
// with bounded transition counts, bounded search budgets, explicit DstPolicy,
// and edition divergence detection.
// Runtime dependencies: calendar, base.errors, base.clock, tasks.schedule.
module cron

import base.clock
import base.errors
import calendar
import tasks.schedule

// Local stable error codes for module calendar.cron (262100..262199).
// Horizon expiration, invalid horizon bounds, uninitialized ZoneTable, and
// non-minute offsets propagate calendar.err_zone_expired (262002),
// calendar.err_invalid_horizon (262003), calendar.err_uninitialized (262007),
// calendar.err_non_minute_offset (262008), and calendar.err_invalid_zone (262001).
pub const err_invalid_schedule = 262101
pub const err_uninitialized = 262102
pub const err_invalid_input = 262103
pub const err_limit_exceeded = 262104
pub const err_no_next_run = 262105
pub const err_policy_mismatch = 262106

const max_gregorian_horizon_days = 146100
const max_offset_span_sec = u64(172800)

// Horizon defines the explicit half-open UTC validity interval [from_utc, until_utc)
// and fail-closed resource bounds for compiling and evaluating a BoundSchedule.
pub struct Horizon {
pub:
	from_utc        i64
	until_utc       i64
	max_transitions int
	max_candidates  int
}

struct BoundScheduleState {
mut:
	sched                     schedule.Schedule
	horizon                   Horizon
	policy                    schedule.DstPolicy
	max_non_terminating_cands int
}

// BoundSchedule is an immutable, self-contained civil cron schedule bound to a
// ZoneTable slice over an explicit Horizon and DstPolicy.
// Owns all transition data copied at compile() time; safe even after the source
// ZoneTable is destroyed. Call destroy() idempotently under -gc none.
pub struct BoundSchedule {
mut:
	state &BoundScheduleState = unsafe { nil }
}

// DivergenceStatus classifies the outcome of first_divergence across two ZoneTable editions.
pub enum DivergenceStatus {
	unset
	agreed
	horizon_exhausted
	diverged
}

// DivergenceReport reports the first occurrence where two ZoneTable editions disagree,
// or confirms agreement across max_occurrences / horizon exhaustion. Pure value type.
pub struct DivergenceReport {
pub:
	status           DivergenceStatus
	checked_count    int
	divergence_index int
	has_a            bool
	a_timestamp      clock.Timestamp
	has_b            bool
	b_timestamp      clock.Timestamp
	a_expired        bool
	b_expired        bool
}

fn validate_minute_offset(off_sec i32) !int {
	if off_sec % 60 != 0 {
		return errors.new_literal(calendar.err_non_minute_offset, .invalid_input, 'zone offset is not divisible by 60 seconds')
	}
	off_min := int(off_sec / 60)
	if off_min < -1439 || off_min > 1439 {
		return errors.new_literal(calendar.err_invalid_zone, .invalid_input, 'zone offset outside schedule minute bounds')
	}
	return off_min
}

fn find_first_transition_ge(zone &calendar.ZoneTable, target_utc i64) int {
	n := zone.transition_count()
	mut lo := 0
	mut hi := n
	for lo < hi {
		mid := lo + ((hi - lo) >> 1)
		tr := zone.transition_at(mid) or { break }
		if tr.utc_sec < target_utc {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return lo
}

fn sat_add_int(a int, b int) int {
	if b > 0 && a > max_int - b {
		return max_int
	}
	return a + b
}

fn compute_horizon_day_cap(t_utc i64, until_utc i64) int {
	rem_sec := u64(until_utc) - u64(t_utc)
	days := rem_sec / u64(86400)
	if days >= u64(max_gregorian_horizon_days - 4) {
		return max_gregorian_horizon_days
	}
	return int(days) + 4
}

fn map_schedule_compile_err(code int) IError {
	if code == schedule.err_limit_exceeded {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'schedule transition limit exceeded')
	}
	return errors.new_literal(err_invalid_schedule, .invalid_input, 'invalid cron expression or timezone spec')
}

// compile validates expr, zone, h, and policy, extracts and validates minute-aligned
// transitions over [h.from_utc, h.until_utc), and returns an owned BoundSchedule.
// Rejects uninitialized ZoneTable, invalid Horizon, horizon outside zone coverage,
// .unset DstPolicy, .fixed_offset when active transitions exist in horizon,
// transitions exceeding h.max_transitions, and non-minute offsets (err_non_minute_offset).
pub fn compile(expr string, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundSchedule {
	if !zone.is_initialized() {
		return errors.new_literal(calendar.err_uninitialized, .invalid_input, 'uninitialized zone table')
	}
	if h.from_utc < calendar.min_horizon_utc || h.until_utc > calendar.max_horizon_utc
		|| h.from_utc >= h.until_utc {
		return errors.new_literal(calendar.err_invalid_horizon, .invalid_input, 'invalid cron horizon')
	}
	if h.max_transitions <= 0 || h.max_candidates <= 0 {
		return errors.new_literal(calendar.err_invalid_horizon, .invalid_input, 'horizon limits must be positive')
	}
	if policy == .unset {
		return errors.new_literal(err_invalid_schedule, .invalid_input, 'unset dst policy')
	}
	if h.from_utc < zone.from_utc() || h.until_utc > zone.until_utc() {
		return errors.new_literal(calendar.err_invalid_horizon, .invalid_input, 'horizon outside zone table coverage')
	}

	first_idx := find_first_transition_ge(zone, h.from_utc)
	end_idx := find_first_transition_ge(zone, h.until_utc)
	in_horizon_count := end_idx - first_idx
	if in_horizon_count > h.max_transitions {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'zone transitions in horizon exceed max_transitions')
	}
	if policy == .fixed_offset && in_horizon_count > 0 {
		return errors.new_literal(err_policy_mismatch, .invalid_input, 'fixed_offset policy rejected for horizon with dst transitions')
	}

	// Retain preceding transitions whose offset jump or overlapping local-time window
	// can influence civil-time resolution inside [h.from_utc, h.until_utc), using exact
	// reachable local-time lower bounds relative to h.from_utc so distant future
	// transitions do not spuriously pull in non-straddling predecessors.
	mut slice_start := first_idx
	if policy != .fixed_offset && first_idx > 0 {
		mut min_local_rel := i64(zone.offset_at_utc(h.from_utc)!)
		for i := first_idx; i < end_idx; i++ {
			if tr := zone.transition_at(i) {
				dt := u64(tr.utc_sec) - u64(h.from_utc)
				if dt >= max_offset_span_sec {
					break
				}
				old_rel := i64(dt) + i64(tr.old_offset_sec)
				if old_rel < min_local_rel {
					min_local_rel = old_rel
				}
				new_rel := i64(dt) + i64(tr.new_offset_sec)
				if new_rel < min_local_rel {
					min_local_rel = new_rel
				}
			}
		}
		for k := first_idx - 1; k >= 0; k-- {
			prev_tr := zone.transition_at(k) or { break }
			elapsed := u64(h.from_utc) - u64(prev_tr.utc_sec)
			if elapsed >= max_offset_span_sec {
				break
			}
			max_tr_off := if prev_tr.old_offset_sec > prev_tr.new_offset_sec {
				i64(prev_tr.old_offset_sec)
			} else {
				i64(prev_tr.new_offset_sec)
			}
			min_bound := if i64(prev_tr.old_offset_sec) < min_local_rel {
				i64(prev_tr.old_offset_sec)
			} else {
				min_local_rel
			}
			diff := max_tr_off - min_bound
			if diff > 0 && elapsed < u64(diff) {
				for j := k; j < slice_start; j++ {
					if tr := zone.transition_at(j) {
						if i64(tr.old_offset_sec) < min_local_rel {
							min_local_rel = i64(tr.old_offset_sec)
						}
					}
				}
				slice_start = k
			}
		}
	}

	// For shift-forward DST policies, retain bounded successor transitions at/after
	// h.until_utc whose post-transition local-time window overlaps a spring-forward gap
	// that could otherwise shift into [h.from_utc, h.until_utc). Without those successors,
	// shortening h.until_utc could turn a genuine post-horizon occurrence into a phantom
	// shifted occurrence inside the horizon.
	mut slice_end := end_idx
	zone_tr_count := zone.transition_count()
	if policy == .shift_forward_and_first_ambiguous && end_idx < zone_tr_count {
		mut has_gap := false
		mut max_gap_local_rel := i64(0)
		for i := slice_start; i < end_idx; i++ {
			if tr := zone.transition_at(i) {
				if tr.new_offset_sec > tr.old_offset_sec {
					dt := u64(h.until_utc) - u64(tr.utc_sec)
					if dt >= max_offset_span_sec {
						continue
					}
					rel_old := i64(tr.old_offset_sec)
					rel_new := i64(tr.new_offset_sec) - i64(dt)
					gap_rel := if rel_old < rel_new { rel_old } else { rel_new }
					if !has_gap || gap_rel > max_gap_local_rel {
						has_gap = true
						max_gap_local_rel = gap_rel
					}
				}
			}
		}
		if has_gap {
			for k := end_idx; k < zone_tr_count; k++ {
				next_tr := zone.transition_at(k) or { break }
				ahead := u64(next_tr.utc_sec) - u64(h.until_utc)
				if ahead >= max_offset_span_sec {
					break
				}
				min_tr_off := if next_tr.old_offset_sec < next_tr.new_offset_sec {
					i64(next_tr.old_offset_sec)
				} else {
					i64(next_tr.new_offset_sec)
				}
				diff := max_gap_local_rel - min_tr_off
				if diff > 0 && ahead < u64(diff) {
					slice_end = k + 1
				}
			}
		}
	}

	slice_count := slice_end - slice_start
	if slice_count > h.max_transitions {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'retained zone transitions exceed max_transitions')
	}
	// Determine the base offset active immediately before the first included transition
	// (or at h.from_utc when no transitions are included).
	mut base_off_sec := zone.initial_offset_sec()
	if slice_start > 0 {
		if prev_tr := zone.transition_at(slice_start - 1) {
			base_off_sec = prev_tr.new_offset_sec
		}
	} else if slice_count == 0 {
		base_off_sec = zone.offset_at_utc(h.from_utc)!
	}
	base_off_min := validate_minute_offset(base_off_sec)!

	mut dst_trs := []schedule.DstTransition{}
	mut min_off_min := base_off_min
	mut max_off_min := base_off_min
	mut total_gap_min := 0
	if slice_count > 0 {
		dst_trs = []schedule.DstTransition{len: slice_count}
		for i := 0; i < slice_count; i++ {
			tr := zone.transition_at(slice_start + i) or {
				unsafe { dst_trs.free() }
				return errors.new_literal(err_invalid_schedule, .internal, 'missing zone transition')
			}
			old_m := validate_minute_offset(tr.old_offset_sec) or {
				unsafe { dst_trs.free() }
				return err
			}
			new_m := validate_minute_offset(tr.new_offset_sec) or {
				unsafe { dst_trs.free() }
				return err
			}
			if old_m < min_off_min {
				min_off_min = old_m
			}
			if old_m > max_off_min {
				max_off_min = old_m
			}
			if new_m < min_off_min {
				min_off_min = new_m
			}
			if new_m > max_off_min {
				max_off_min = new_m
			}
			if new_m > old_m {
				total_gap_min = sat_add_int(total_gap_min, new_m - old_m)
			}
			dst_trs[i] = schedule.DstTransition{
				utc_epoch_sec:      tr.utc_sec
				old_offset_minutes: old_m
				new_offset_minutes: new_m
			}
		}
	}

	tz := schedule.TimezoneSpec{
		offset_minutes: base_off_min
		dst_policy:     policy
		transitions:    dst_trs
	}
	sched := schedule.parse_cron(expr, tz) or {
		code := errors.code_of(err)
		errors.destroy_error(err)
		if dst_trs.cap > 0 {
			unsafe { dst_trs.free() }
		}
		return map_schedule_compile_err(code)
	}
	if dst_trs.cap > 0 {
		unsafe { dst_trs.free() }
	}

	off_span := max_off_min - min_off_min
	// Unconditional upper bound on minute candidates evaluated before confirming a match:
	// at most off_span + 1 overlap minutes <= after_utc, total_gap_min nonexistent minutes,
	// plus off_span + 1 confirmation-window minutes after a spring-forward shift.
	max_non_term := sat_add_int(sat_add_int(sat_add_int(off_span, off_span), total_gap_min),
		2)

	st := &BoundScheduleState{
		sched:                     sched
		horizon:                   h
		policy:                    policy
		max_non_terminating_cands: max_non_term
	}
	return BoundSchedule{
		state: st
	}
}

// is_initialized reports whether s holds a live compiled BoundSchedule.
pub fn (s &BoundSchedule) is_initialized() bool {
	return s.state != unsafe { nil }
}

// horizon returns the configured Horizon of s (zeroed if uninitialized).
pub fn (s &BoundSchedule) horizon() Horizon {
	if s.state == unsafe { nil } {
		return Horizon{}
	}
	return s.state.horizon
}

// policy returns the configured DstPolicy of s (.unset if uninitialized).
pub fn (s &BoundSchedule) policy() schedule.DstPolicy {
	if s.state == unsafe { nil } {
		return .unset
	}
	return s.state.policy
}

fn eval_next_after_state(st &BoundScheduleState, t clock.Timestamp) !clock.Timestamp {
	if st == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized bound schedule')
	}
	if !t.is_valid() {
		return errors.new_literal(err_invalid_input, .invalid_input, 'invalid timestamp')
	}
	t_utc := t.unix_seconds()
	if t_utc < st.horizon.from_utc || t_utc >= st.horizon.until_utc {
		return errors.new_literal(calendar.err_zone_expired, .not_found, 'timestamp outside schedule horizon')
	}

	horizon_day_cap := compute_horizon_day_cap(t_utc, st.horizon.until_utc)
	horizon_capped := horizon_day_cap < st.horizon.max_candidates
	day_budget := if horizon_capped { horizon_day_cap } else { st.horizon.max_candidates }

	cand := st.sched.next_after_bounded(t, schedule.SearchBudget{
		max_day_probes: day_budget
		max_candidates: st.horizon.max_candidates
	}) or {
		code := errors.code_of(err)
		errors.destroy_error(err)
		if code == schedule.err_limit_exceeded {
			// Single-search strict work bounding: never retry beyond the caller's budget.
			// Only report err_zone_expired when day_probes hit horizon_day_cap AND
			// max_candidates strictly exceeds the proven upper bound on non-terminating
			// minute evaluations (making minute-budget exhaustion mathematically impossible).
			if horizon_capped && st.horizon.max_candidates > st.max_non_terminating_cands {
				return errors.new_literal(calendar.err_zone_expired, .not_found, 'no occurrence within schedule horizon')
			}
			return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'schedule search budget exceeded')
		}
		if code == schedule.err_no_next_run {
			return errors.new_literal(err_no_next_run, .not_found, 'no matching civil time in calendar range')
		}
		return errors.new_literal(err_invalid_input, .invalid_input, 'schedule evaluation failed')
	}

	cand_utc := cand.unix_seconds()
	if cand_utc < st.horizon.from_utc || cand_utc >= st.horizon.until_utc {
		return errors.new_literal(calendar.err_zone_expired, .not_found, 'next occurrence exceeds schedule horizon')
	}
	return cand
}

// next_after returns the earliest civil Timestamp strictly after t matching the schedule
// within [horizon.from_utc, horizon.until_utc), bounded by horizon.max_candidates for both
// civil-day probes and minute evaluations.
// Rejects t < from_utc, t >= until_utc, and any computed candidate >= until_utc with
// calendar.err_zone_expired; rejects exhausted search budgets with cron.err_limit_exceeded.
pub fn (s &BoundSchedule) next_after(t clock.Timestamp) !clock.Timestamp {
	return eval_next_after_state(s.state, t)
}

// destroy releases owned schedule storage idempotently under -gc none.
pub fn (mut s BoundSchedule) destroy() {
	if s.state == unsafe { nil } {
		return
	}
	mut st := s.state
	s.state = unsafe { nil }
	st.sched.destroy()
	unsafe { free(st) }
}

// first_divergence compares expr evaluated under two ZoneTable editions (a and b)
// across up to max_occurrences consecutive runs starting strictly after `after`.
// Reports .diverged at the first instant or offset mismatch (or asymmetric horizon
// expiration), .horizon_exhausted when both editions agree until hitting horizon end,
// or .agreed when all max_occurrences match identically.
pub fn first_divergence(expr string, a &calendar.ZoneTable, b &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy, after clock.Timestamp, max_occurrences int) !DivergenceReport {
	if max_occurrences <= 0 {
		return errors.new_literal(err_invalid_input, .invalid_input, 'max_occurrences must be positive')
	}
	if !after.is_valid() {
		return errors.new_literal(err_invalid_input, .invalid_input, 'invalid after timestamp')
	}
	mut sched_a := compile(expr, a, h, policy)!
	defer {
		sched_a.destroy()
	}
	mut sched_b := compile(expr, b, h, policy)!
	defer {
		sched_b.destroy()
	}
	after_utc := after.unix_seconds()
	if after_utc < h.from_utc || after_utc >= h.until_utc {
		return errors.new_literal(calendar.err_zone_expired, .not_found, 'after timestamp outside horizon')
	}
	st_a := sched_a.state
	st_b := sched_b.state

	mut cursor := after
	for idx := 0; idx < max_occurrences; idx++ {
		mut a_ok := false
		mut a_exp := false
		mut ts_a := clock.Timestamp{}
		if next_a := eval_next_after_state(st_a, cursor) {
			a_ok = true
			ts_a = next_a
		} else {
			if errors.code_of(err) == calendar.err_zone_expired {
				errors.destroy_error(err)
				a_exp = true
			} else {
				return err
			}
		}

		mut b_ok := false
		mut b_exp := false
		mut ts_b := clock.Timestamp{}
		if next_b := eval_next_after_state(st_b, cursor) {
			b_ok = true
			ts_b = next_b
		} else {
			if errors.code_of(err) == calendar.err_zone_expired {
				errors.destroy_error(err)
				b_exp = true
			} else {
				return err
			}
		}

		if a_exp && b_exp {
			return DivergenceReport{
				status:           .horizon_exhausted
				checked_count:    idx
				divergence_index: -1
				a_expired:        true
				b_expired:        true
			}
		}
		if a_exp != b_exp || !ts_a.equals_instant(ts_b)
			|| ts_a.offset_minutes() != ts_b.offset_minutes() {
			return DivergenceReport{
				status:           .diverged
				checked_count:    idx + 1
				divergence_index: idx
				has_a:            a_ok
				a_timestamp:      ts_a
				has_b:            b_ok
				b_timestamp:      ts_b
				a_expired:        a_exp
				b_expired:        b_exp
			}
		}
		cursor = ts_a
	}

	return DivergenceReport{
		status:           .agreed
		checked_count:    max_occurrences
		divergence_index: -1
	}
}
