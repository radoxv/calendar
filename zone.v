module calendar

import base.clock
import base.errors

// ZoneTransition records a single UTC offset jump at utc_sec within a ZoneTable horizon.
// Offsets are signed seconds east of UTC (e.g. CET = +3600, CEST = +7200, EST = -18000).
pub struct ZoneTransition {
pub:
	utc_sec        i64
	old_offset_sec i32
	new_offset_sec i32
}

struct ZoneTableState {
mut:
	name               string
	release            string
	digest             [32]u8
	from_utc           i64
	until_utc          i64
	initial_offset_sec i32
	transitions        []ZoneTransition
}

// ZoneTable is an immutable, SHA-256 verified timezone transition table valid over
// the half-open UTC interval [from_utc, until_utc).
// Single-owner under -gc none: call destroy() once no longer needed (idempotent).
// Safe for concurrent read-only queries until destroy().
pub struct ZoneTable {
mut:
	state &ZoneTableState = unsafe { nil }
}

fn is_valid_ascii_token(s string, max_len int) bool {
	if s == '' || s.len > max_len {
		return false
	}
	for i := 0; i < s.len; i++ {
		b := s[i]
		if b < 0x21 || b > 0x7e {
			return false
		}
	}
	return true
}

fn is_valid_offset_sec(off i32) bool {
	return off >= min_offset_sec && off <= max_offset_sec
}

fn validate_zone_inputs(name string, release string, from_utc i64, until_utc i64, initial_offset_sec i32, transitions []ZoneTransition) ! {
	if !is_valid_ascii_token(name, max_zone_name_len) {
		return errors.new_literal(err_invalid_zone, .invalid_input, 'invalid zone name')
	}
	if !is_valid_ascii_token(release, max_release_len) {
		return errors.new_literal(err_invalid_zone, .invalid_input, 'invalid tzdb release identifier')
	}
	if from_utc < min_horizon_utc || until_utc > max_horizon_utc || from_utc >= until_utc {
		return errors.new_literal(err_invalid_horizon, .invalid_input, 'invalid zone horizon')
	}
	if !is_valid_offset_sec(initial_offset_sec) {
		return errors.new_literal(err_invalid_zone, .invalid_input, 'initial offset out of bounds')
	}
	mut expected_old := initial_offset_sec
	for i := 0; i < transitions.len; i++ {
		tr := transitions[i]
		if tr.utc_sec < from_utc || tr.utc_sec >= until_utc {
			return errors.new_literal(err_invalid_transition, .invalid_input, 'transition outside zone horizon')
		}
		if !is_valid_offset_sec(tr.old_offset_sec) || !is_valid_offset_sec(tr.new_offset_sec) {
			return errors.new_literal(err_invalid_transition, .invalid_input, 'transition offset out of bounds')
		}
		if tr.old_offset_sec != expected_old {
			return errors.new_literal(err_invalid_transition, .invalid_input, 'discontinuous transition offset chain')
		}
		if tr.old_offset_sec == tr.new_offset_sec {
			return errors.new_literal(err_invalid_transition, .invalid_input, 'zero-delta transition')
		}
		if i > 0 && tr.utc_sec <= transitions[i - 1].utc_sec {
			return errors.new_literal(err_invalid_transition, .invalid_input, 'transitions must be strictly sorted')
		}
		expected_old = tr.new_offset_sec
	}
}

fn alloc_zone_table_state(name string, release string, digest [32]u8, from_utc i64, until_utc i64, initial_offset_sec i32, transitions []ZoneTransition) ZoneTable {
	st := &ZoneTableState{
		name:               name
		release:            release
		digest:             digest
		from_utc:           from_utc
		until_utc:          until_utc
		initial_offset_sec: initial_offset_sec
		transitions:        transitions
	}
	return ZoneTable{
		state: st
	}
}

// new_zone_table constructs a validated, immutable ZoneTable owning cloned copies of
// name, release, and transitions, and computes its canonical RTZ1 SHA-256 digest.
// Caller retains ownership of the input transitions slice.
pub fn new_zone_table(name string, release string, from_utc i64, until_utc i64, initial_offset_sec i32, transitions []ZoneTransition) !ZoneTable {
	validate_zone_inputs(name, release, from_utc, until_utc, initial_offset_sec, transitions)!
	if u64(transitions.len) > u64(max_u32) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'too many transitions')
	}
	digest := compute_canonical_digest(name, release, from_utc, until_utc, initial_offset_sec,
		transitions)
	mut cloned_trs := []ZoneTransition{}
	if transitions.len > 0 {
		cloned_trs = []ZoneTransition{len: transitions.len}
		for i := 0; i < transitions.len; i++ {
			cloned_trs[i] = transitions[i]
		}
	}
	return alloc_zone_table_state(name.clone(), release.clone(), digest, from_utc, until_utc,
		initial_offset_sec, cloned_trs)
}

// is_initialized reports whether z holds a live validated ZoneTable.
pub fn (z &ZoneTable) is_initialized() bool {
	return z.state != unsafe { nil }
}

// name returns a borrowed view of the zone identifier (empty if uninitialized).
pub fn (z &ZoneTable) name() string {
	if z.state == unsafe { nil } {
		return ''
	}
	return z.state.name
}

// release returns a borrowed view of the tzdb edition identifier (empty if uninitialized).
pub fn (z &ZoneTable) release() string {
	if z.state == unsafe { nil } {
		return ''
	}
	return z.state.release
}

// digest returns the 32-byte canonical RTZ1 SHA-256 digest of z (zeroed if uninitialized).
pub fn (z &ZoneTable) digest() [32]u8 {
	if z.state == unsafe { nil } {
		return [32]u8{}
	}
	return z.state.digest
}

// from_utc returns the inclusive UTC lower bound (seconds) of z's validity horizon.
pub fn (z &ZoneTable) from_utc() i64 {
	if z.state == unsafe { nil } {
		return 0
	}
	return z.state.from_utc
}

// until_utc returns the exclusive UTC upper bound (seconds) of z's validity horizon.
pub fn (z &ZoneTable) until_utc() i64 {
	if z.state == unsafe { nil } {
		return 0
	}
	return z.state.until_utc
}

// initial_offset_sec returns the UTC offset (seconds) active immediately before the first transition.
pub fn (z &ZoneTable) initial_offset_sec() i32 {
	if z.state == unsafe { nil } {
		return 0
	}
	return z.state.initial_offset_sec
}

// transition_count returns the number of validated transitions inside [from_utc, until_utc).
pub fn (z &ZoneTable) transition_count() int {
	if z.state == unsafe { nil } {
		return 0
	}
	return z.state.transitions.len
}

// transition_at returns the transition at index, or none if uninitialized or out of bounds.
pub fn (z &ZoneTable) transition_at(index int) ?ZoneTransition {
	if z.state == unsafe { nil } || index < 0 || index >= z.state.transitions.len {
		return none
	}
	return z.state.transitions[index]
}

// is_in_horizon reports whether t_utc lies inside the half-open interval [from_utc, until_utc).
pub fn (z &ZoneTable) is_in_horizon(t_utc i64) bool {
	if z.state == unsafe { nil } {
		return false
	}
	return t_utc >= z.state.from_utc && t_utc < z.state.until_utc
}

// offset_at_utc returns the active UTC offset in seconds at t_utc in O(log T) time.
// Fails closed with err_uninitialized on zero/destroyed tables and err_zone_expired
// whenever t_utc < from_utc or t_utc >= until_utc.
pub fn (z &ZoneTable) offset_at_utc(t_utc i64) !i32 {
	if z.state == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized zone table')
	}
	st := z.state
	if t_utc < st.from_utc || t_utc >= st.until_utc {
		return errors.new_literal(err_zone_expired, .not_found, 'timestamp outside zone horizon')
	}
	n := st.transitions.len
	if n == 0 || t_utc < st.transitions[0].utc_sec {
		return st.initial_offset_sec
	}
	mut lo := 0
	mut hi := n - 1
	for lo < hi {
		mid := lo + ((hi - lo + 1) >> 1)
		if st.transitions[mid].utc_sec <= t_utc {
			lo = mid
		} else {
			hi = mid - 1
		}
	}
	return st.transitions[lo].new_offset_sec
}

// offset_at returns the active UTC offset in seconds at the UTC instant of t.
// Fails closed with err_invalid_input on invalid/unset clock.Timestamp, err_uninitialized
// on zero/destroyed tables, and err_zone_expired outside [from_utc, until_utc).
pub fn (z &ZoneTable) offset_at(t clock.Timestamp) !i32 {
	if z.state == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized zone table')
	}
	if !t.is_valid() {
		return errors.new_literal(err_invalid_input, .invalid_input, 'invalid timestamp')
	}
	return z.offset_at_utc(t.unix_seconds())
}

// in_zone converts t to a clock.Timestamp displaying the zone's active minute-aligned
// UTC offset at t.unix_seconds() while preserving the exact UTC instant, precision, and source.
// Rejects non-minute offsets with err_non_minute_offset and offsets outside +/-1439 minutes
// with err_invalid_zone.
pub fn (z &ZoneTable) in_zone(t clock.Timestamp) !clock.Timestamp {
	off_sec := z.offset_at(t)!
	if off_sec % 60 != 0 {
		return errors.new_literal(err_non_minute_offset, .invalid_input, 'zone offset is not minute-aligned')
	}
	off_min := int(off_sec / 60)
	if off_min < -1439 || off_min > 1439 {
		return errors.new_literal(err_invalid_zone, .invalid_input, 'zone offset exceeds rfc3339 minute range')
	}
	return clock.new_timestamp(t.unix_seconds(), t.nanoseconds(), off_min, .fixed_offset,
		t.frac_digits(), t.source())
}

// destroy releases all owned storage in z idempotently under -gc none.
pub fn (mut z ZoneTable) destroy() {
	if z.state == unsafe { nil } {
		return
	}
	mut st := z.state
	z.state = unsafe { nil }
	if st.name.len > 0 {
		unsafe { st.name.free() }
	}
	if st.release.len > 0 {
		unsafe { st.release.free() }
	}
	if st.transitions.cap > 0 {
		unsafe { st.transitions.free() }
	}
	unsafe { free(st) }
}
