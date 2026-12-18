// Module rrule implements a strict, fail-closed RFC 5545 monthly recurrence rule
// parser and horizon-bounded civil generator bound to a SHA-256 verified
// calendar.ZoneTable, explicit Horizon [from_utc, until_utc), explicit DstPolicy,
// and explicit-lifetime EXDATE exclusion sets under both GC and -gc none.
//
// Supported RFC 5545 profile:
// - FREQ=MONTHLY (required)
// - INTERVAL (>= 1, default 1)
// - COUNT (optional >= 1; conflicts with UNTIL)
// - BYMONTHDAY (optional comma-separated days 1..31, sorted and deduplicated)
// - EXDATE (explicit UTC instants and/or local civil dates via ExDateSet)
//
// Nonexistent calendar dates (e.g. Feb 31, Apr 31, non-leap Feb 29) are silently
// ignored per RFC 5545 Section 3.3.10 and are never shifted forward onto another
// calendar date. DST local wall-time gaps and fall-back ambiguities are handled
// separately by the explicit tasks.schedule.DstPolicy over calendar.ZoneTable.
//
// Runtime dependencies: calendar, base.errors, base.clock, tasks.schedule.
module rrule

import base.clock
import base.errors
import calendar
import tasks.schedule

// Local stable error codes for module calendar.rrule (262200..262299).
// Horizon expiration, invalid horizon bounds, uninitialized ZoneTable, and
// non-minute offsets propagate calendar.err_zone_expired (262002),
// calendar.err_invalid_horizon (262003), calendar.err_uninitialized (262007),
// calendar.err_non_minute_offset (262008), and calendar.err_invalid_zone (262001).
pub const err_invalid_rule = 262201
pub const err_unsupported_part = 262202
pub const err_uninitialized = 262203
pub const err_invalid_input = 262204
pub const err_limit_exceeded = 262205
pub const err_exhausted = 262206
pub const err_policy_mismatch = 262207

// Explicit canonical resource bounds.
pub const max_rule_len = 512
pub const max_exdates = 65536

const max_offset_span_sec = u64(172800)
const max_abs_month = i64(119999) // 9999-12
const year_10000_utc_sec = i64(253402300800) // 10000-01-01T00:00:00Z

// Frequency identifies the recurrence frequency supported by calendar.rrule.
// Zero value is .unset (fail-closed).
pub enum Frequency {
	unset
	monthly
}

// CivilDate represents a Gregorian calendar date (YYYY-MM-DD) for VALUE=DATE EXDATEs.
pub struct CivilDate {
pub:
	year  int
	month int
	day   int
}

// Rule is a parsed, validated RFC 5545 recurrence rule (pure value type, 0 heap allocs).
// Zero value Rule{} has freq == .unset (fail-closed).
pub struct Rule {
	freq            Frequency
	interval        int
	has_count       bool
	count           int
	has_bymonthday  bool
	bymonthday_mask u32
}

// Horizon defines the explicit half-open UTC validity interval [from_utc, until_utc)
// and fail-closed resource bounds for compiling and evaluating a BoundRule.
pub struct Horizon {
pub:
	from_utc        i64
	until_utc       i64
	max_transitions int
	max_candidates  int
}

struct RruleTransition {
	utc_sec        i64
	old_offset_min int
	new_offset_min int
}

struct ExDateSetState {
mut:
	instant_secs []i64
	instant_len  int
	civil_days   []i64
	civil_len    int
}

// ExDateSet holds a validated, sorted, deduplicated set of excluded UTC instants
// (RFC 5545 EXDATE VALUE=DATE-TIME) and/or local civil dates (VALUE=DATE).
// Single-owner opaque handle under -gc none: call destroy() once no longer needed (idempotent).
// Safe for concurrent read-only queries until destroy().
pub struct ExDateSet {
mut:
	state &ExDateSetState = unsafe { nil }
}

struct BoundRuleState {
mut:
	rule                      Rule
	eff_bymonthday_mask       u32
	dtstart                   clock.Timestamp
	dtstart_utc               i64
	dtstart_local_sec         i64
	dtstart_off_min           int
	start_abs_m               i64
	time_of_day_sec           i64
	zone_from_utc             i64
	zone_until_utc            i64
	horizon                   Horizon
	policy                    schedule.DstPolicy
	base_off_min              int
	min_off_min               int
	max_off_min               int
	transitions_local_ordered bool
	transitions               []RruleTransition
	exdate_instants           []i64
	exdate_days               []i64
}

// BoundRule is an immutable, self-contained RFC 5545 monthly recurrence rule bound
// to a ZoneTable transition slice, explicit Horizon, DstPolicy, and optional EXDATEs.
// Owns all transition and EXDATE data copied at compile() time; safe even after the
// source ZoneTable and ExDateSet are destroyed. Call destroy() idempotently under -gc none.
pub struct BoundRule {
mut:
	state &BoundRuleState = unsafe { nil }
}

struct ResolvedInstant {
	valid       bool
	out_of_zone bool
	utc_sec     i64
	offset_min  int
}

fn is_leap_year(y int) bool {
	return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

fn days_in_month(y int, m int) int {
	return match m {
		1, 3, 5, 7, 8, 10, 12 {
			31
		}
		4, 6, 9, 11 {
			30
		}
		2 {
			if is_leap_year(y) {
				29
			} else {
				28
			}
		}
		else {
			0
		}
	}
}

fn days_from_civil(y i64, m i64, d i64) i64 {
	yr := if m <= 2 { y - 1 } else { y }
	era := if yr >= 0 { yr / 400 } else { (yr - 399) / 400 }
	yoe := yr - era * 400
	mp := if m > 2 { m - 3 } else { m + 9 }
	doy := (153 * mp + 2) / 5 + d - 1
	doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468
}

fn civil_from_days(z i64) (i64, int, int) {
	zz := z + 719468
	era := if zz >= 0 { zz / 146097 } else { (zz - 146096) / 146097 }
	doe := zz - era * 146097
	yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
	mut y := yoe + era * 400
	doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
	mp := (5 * doy + 2) / 153
	d := doy - (153 * mp + 2) / 5 + 1
	m := if mp < 10 { mp + 3 } else { mp - 9 }
	if m <= 2 {
		y += 1
	}
	return y, int(m), int(d)
}

fn sat_add_i64(a i64, b i64) i64 {
	if b > 0 && a > max_i64 - b {
		return max_i64
	}
	if b < 0 && a < min_i64 - b {
		return min_i64
	}
	return a + b
}

fn floor_div_86400(a i64) i64 {
	mut q := a / 86400
	if a % 86400 < 0 {
		q--
	}
	return q
}

fn slice_eq(s string, start int, end int, lit string) bool {
	if end - start != lit.len {
		return false
	}
	for i := 0; i < lit.len; i++ {
		if s[start + i] != lit[i] {
			return false
		}
	}
	return true
}

fn parse_pos_i32(s string, start int, end int) !int {
	if start >= end {
		return errors.new_literal(err_invalid_rule, .invalid_input, 'empty positive integer in rrule')
	}
	mut val := i64(0)
	for i := start; i < end; i++ {
		b := s[i]
		if b < `0` || b > `9` {
			return errors.new_literal(err_invalid_rule, .invalid_input, 'non-digit in rrule integer')
		}
		d := i64(b - `0`)
		if val > (i64(max_i32) - d) / 10 {
			return errors.new_literal(err_invalid_rule, .invalid_input, 'rrule integer overflow')
		}
		val = val * 10 + d
	}
	if val <= 0 {
		return errors.new_literal(err_invalid_rule, .invalid_input, 'rrule integer must be >= 1')
	}
	return int(val)
}

fn parse_2_digits_date(s string, pos int) !int {
	if pos < 0 || s.len - pos < 2 {
		return errors.new_literal(err_invalid_input, .invalid_input, 'unexpected end of civil date')
	}
	b0 := s[pos]
	b1 := s[pos + 1]
	if b0 < `0` || b0 > `9` || b1 < `0` || b1 > `9` {
		return errors.new_literal(err_invalid_input, .invalid_input, 'non-digit in civil date')
	}
	return int(b0 - `0`) * 10 + int(b1 - `0`)
}

// is_valid_civil_date reports whether d is a valid Gregorian date in years 0000..9999.
pub fn is_valid_civil_date(d CivilDate) bool {
	if d.year < 0 || d.year > 9999 || d.month < 1 || d.month > 12 {
		return false
	}
	return d.day >= 1 && d.day <= days_in_month(d.year, d.month)
}

// parse_civil_date strictly parses a canonical YYYY-MM-DD Gregorian date with zero heap allocations.
pub fn parse_civil_date(text string) !CivilDate {
	if text.len != 10 || text[4] != `-` || text[7] != `-` {
		return errors.new_literal(err_invalid_input, .invalid_input, 'invalid civil date syntax')
	}
	y_hi := parse_2_digits_date(text, 0)!
	y_lo := parse_2_digits_date(text, 2)!
	year := y_hi * 100 + y_lo
	month := parse_2_digits_date(text, 5)!
	day := parse_2_digits_date(text, 8)!
	d := CivilDate{
		year:  year
		month: month
		day:   day
	}
	if !is_valid_civil_date(d) {
		return errors.new_literal(err_invalid_input, .invalid_input, 'nonexistent gregorian civil date')
	}
	return d
}

fn is_weekday_2(s string, pos int) bool {
	if pos < 0 || s.len - pos < 2 {
		return false
	}
	b0 := s[pos]
	b1 := s[pos + 1]
	return (b0 == `S` && (b1 == `U` || b1 == `A`))
		|| (b0 == `M` && b1 == `O`)
		|| (b0 == `T` && (b1 == `U` || b1 == `H`))
		|| (b0 == `W` && b1 == `E`)
		|| (b0 == `F` && b1 == `R`)
}

fn validate_uint_list(s string, start int, end int, min_v int, max_v int, max_digits int) bool {
	if start >= end {
		return false
	}
	mut item_start := start
	for k := start; k <= end; k++ {
		if k < end && s[k] != `,` {
			continue
		}
		digits := k - item_start
		if digits < 1 || digits > max_digits {
			return false
		}
		mut val := 0
		for j := item_start; j < k; j++ {
			b := s[j]
			if b < `0` || b > `9` {
				return false
			}
			val = val * 10 + int(b - `0`)
		}
		if val < min_v || val > max_v {
			return false
		}
		item_start = k + 1
	}
	return true
}

fn validate_signed_nonzero_list(s string, start int, end int, max_abs int, max_digits int) bool {
	if start >= end {
		return false
	}
	mut item_start := start
	for k := start; k <= end; k++ {
		if k < end && s[k] != `,` {
			continue
		}
		if item_start >= k {
			return false
		}
		mut cur := item_start
		if s[cur] == `+` || s[cur] == `-` {
			cur++
		}
		digits := k - cur
		if digits < 1 || digits > max_digits {
			return false
		}
		mut val := 0
		for j := cur; j < k; j++ {
			b := s[j]
			if b < `0` || b > `9` {
				return false
			}
			val = val * 10 + int(b - `0`)
		}
		if val < 1 || val > max_abs {
			return false
		}
		item_start = k + 1
	}
	return true
}

fn validate_byday_list(s string, start int, end int) bool {
	if start >= end {
		return false
	}
	mut item_start := start
	for k := start; k <= end; k++ {
		if k < end && s[k] != `,` {
			continue
		}
		item_len := k - item_start
		if item_len < 2 || !is_weekday_2(s, k - 2) {
			return false
		}
		if item_len > 2 {
			mut cur := item_start
			if s[cur] == `+` || s[cur] == `-` {
				cur++
			}
			digits := (k - 2) - cur
			if digits < 1 || digits > 2 {
				return false
			}
			mut ord := 0
			for j := cur; j < k - 2; j++ {
				b := s[j]
				if b < `0` || b > `9` {
					return false
				}
				ord = ord * 10 + int(b - `0`)
			}
			if ord < 1 || ord > 53 {
				return false
			}
		}
		item_start = k + 1
	}
	return true
}

fn validate_until_value(s string, start int, end int) bool {
	n := end - start
	if n != 8 && n != 15 && n != 16 {
		return false
	}
	mut y := 0
	for i := 0; i < 4; i++ {
		b := s[start + i]
		if b < `0` || b > `9` {
			return false
		}
		y = y * 10 + int(b - `0`)
	}
	m_b0 := s[start + 4]
	m_b1 := s[start + 5]
	d_b0 := s[start + 6]
	d_b1 := s[start + 7]
	if m_b0 < `0` || m_b0 > `9` || m_b1 < `0` || m_b1 > `9` || d_b0 < `0` || d_b0 > `9`
		|| d_b1 < `0` || d_b1 > `9` {
		return false
	}
	m := int(m_b0 - `0`) * 10 + int(m_b1 - `0`)
	d := int(d_b0 - `0`) * 10 + int(d_b1 - `0`)
	if !is_valid_civil_date(CivilDate{ year: y, month: m, day: d }) {
		return false
	}
	if n == 8 {
		return true
	}
	if s[start + 8] != `T` {
		return false
	}
	if n == 16 && s[start + 15] != `Z` {
		return false
	}
	for i := 9; i < 15; i++ {
		b := s[start + i]
		if b < `0` || b > `9` {
			return false
		}
	}
	hh := int(s[start + 9] - `0`) * 10 + int(s[start + 10] - `0`)
	mm := int(s[start + 11] - `0`) * 10 + int(s[start + 12] - `0`)
	ss := int(s[start + 13] - `0`) * 10 + int(s[start + 14] - `0`)
	return hh >= 0 && hh <= 23 && mm >= 0 && mm <= 59 && ss >= 0 && ss <= 60
}

// parse strictly parses a canonical uppercase RFC 5545 monthly RRULE value string
// (without an 'RRULE:' property prefix and without whitespace or control characters).
// Supported parts: FREQ=MONTHLY (required), INTERVAL (>= 1), COUNT (>= 1),
// BYMONTHDAY (comma-separated positive monthdays 1..31, normalized sorted/deduplicated).
// Recognised unimplemented RFC 5545 parts (DAILY/WEEKLY/YEARLY/HOURLY/MINUTELY/SECONDLY,
// UNTIL, BYDAY, WKST, BYMONTH, BYYEARDAY, BYWEEKNO, BYHOUR, BYMINUTE, BYSECOND, BYSETPOS,
// and negative BYMONTHDAY -1..-31) fail closed with err_unsupported_part (.unsupported).
// Malformed syntax, unknown keys, duplicate keys, COUNT+UNTIL conflicts, invalid ranges,
// or non-ASCII/control bytes fail closed with err_invalid_rule (.invalid_input).
pub fn parse(expr string) !Rule {
	if expr == '' {
		return errors.new_literal(err_invalid_rule, .invalid_input, 'empty rrule expression')
	}
	if expr.len > max_rule_len {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'rrule expression exceeds max length')
	}
	for i := 0; i < expr.len; i++ {
		b := expr[i]
		if b < 0x21 || b > 0x7e {
			return errors.new_literal(err_invalid_rule, .invalid_input, 'rrule contains whitespace, control, or non-ascii byte')
		}
	}

	mut seen_keys := u32(0)
	mut seen_freq := false
	mut seen_count := false
	mut seen_until := false
	mut seen_bymonthday := false
	mut has_unsupported := false
	mut interval := 1
	mut count := 0
	mut bymonthday_mask := u32(0)

	mut seg_start := 0
	for pos := 0; pos <= expr.len; pos++ {
		if pos < expr.len && expr[pos] != `;` {
			continue
		}
		if seg_start >= pos {
			return errors.new_literal(err_invalid_rule, .invalid_input, 'empty rrule segment')
		}
		mut eq := -1
		for k := seg_start; k < pos; k++ {
			if expr[k] == `=` {
				if eq != -1 {
					return errors.new_literal(err_invalid_rule, .invalid_input, 'multiple equals in rrule segment')
				}
				eq = k
			}
		}
		if eq <= seg_start || eq + 1 >= pos {
			return errors.new_literal(err_invalid_rule, .invalid_input, 'malformed rrule key=value pair')
		}
		val_start := eq + 1

		if slice_eq(expr, seg_start, eq, 'FREQ') {
			if seen_freq {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'duplicate FREQ part')
			}
			seen_freq = true
			if slice_eq(expr, val_start, pos, 'MONTHLY') {
				// supported
			} else if slice_eq(expr, val_start, pos, 'SECONDLY')
				|| slice_eq(expr, val_start, pos, 'MINUTELY')
				|| slice_eq(expr, val_start, pos, 'HOURLY')
				|| slice_eq(expr, val_start, pos, 'DAILY')
				|| slice_eq(expr, val_start, pos, 'WEEKLY')
				|| slice_eq(expr, val_start, pos, 'YEARLY') {
				has_unsupported = true
			} else {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'invalid FREQ value')
			}
		} else if slice_eq(expr, seg_start, eq, 'INTERVAL') {
			if (seen_keys & u32(1 << 1)) != 0 {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'duplicate INTERVAL part')
			}
			seen_keys |= u32(1 << 1)
			interval = parse_pos_i32(expr, val_start, pos)!
		} else if slice_eq(expr, seg_start, eq, 'COUNT') {
			if seen_count {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'duplicate COUNT part')
			}
			seen_count = true
			count = parse_pos_i32(expr, val_start, pos)!
		} else if slice_eq(expr, seg_start, eq, 'BYMONTHDAY') {
			if seen_bymonthday {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'duplicate BYMONTHDAY part')
			}
			seen_bymonthday = true
			mut item_start := val_start
			for k := val_start; k <= pos; k++ {
				if k < pos && expr[k] != `,` {
					continue
				}
				if item_start >= k {
					return errors.new_literal(err_invalid_rule, .invalid_input, 'empty item in BYMONTHDAY')
				}
				mut cur := item_start
				mut is_neg := false
				if expr[cur] == `+` {
					cur++
				} else if expr[cur] == `-` {
					is_neg = true
					cur++
				}
				digits := k - cur
				if digits < 1 || digits > 2 {
					return errors.new_literal(err_invalid_rule, .invalid_input, 'invalid BYMONTHDAY number syntax')
				}
				mut day_val := 0
				for j := cur; j < k; j++ {
					b := expr[j]
					if b < `0` || b > `9` {
						return errors.new_literal(err_invalid_rule, .invalid_input, 'non-digit in BYMONTHDAY')
					}
					day_val = day_val * 10 + int(b - `0`)
				}
				if day_val < 1 || day_val > 31 {
					return errors.new_literal(err_invalid_rule, .invalid_input, 'BYMONTHDAY value out of 1..31 range')
				}
				if is_neg {
					has_unsupported = true
				} else {
					bymonthday_mask |= u32(1) << u32(day_val)
				}
				item_start = k + 1
			}
		} else {
			mut known_bit := u32(0)
			mut val_ok := false
			if slice_eq(expr, seg_start, eq, 'UNTIL') {
				known_bit = u32(1 << 4)
				seen_until = true
				val_ok = validate_until_value(expr, val_start, pos)
			} else if slice_eq(expr, seg_start, eq, 'BYSECOND') {
				known_bit = u32(1 << 5)
				val_ok = validate_uint_list(expr, val_start, pos, 0, 60, 2)
			} else if slice_eq(expr, seg_start, eq, 'BYMINUTE') {
				known_bit = u32(1 << 6)
				val_ok = validate_uint_list(expr, val_start, pos, 0, 59, 2)
			} else if slice_eq(expr, seg_start, eq, 'BYHOUR') {
				known_bit = u32(1 << 7)
				val_ok = validate_uint_list(expr, val_start, pos, 0, 23, 2)
			} else if slice_eq(expr, seg_start, eq, 'BYDAY') {
				known_bit = u32(1 << 8)
				val_ok = validate_byday_list(expr, val_start, pos)
			} else if slice_eq(expr, seg_start, eq, 'BYYEARDAY') {
				known_bit = u32(1 << 9)
				val_ok = validate_signed_nonzero_list(expr, val_start, pos, 366, 3)
			} else if slice_eq(expr, seg_start, eq, 'BYWEEKNO') {
				known_bit = u32(1 << 10)
				val_ok = validate_signed_nonzero_list(expr, val_start, pos, 53, 2)
			} else if slice_eq(expr, seg_start, eq, 'BYMONTH') {
				known_bit = u32(1 << 11)
				val_ok = validate_uint_list(expr, val_start, pos, 1, 12, 2)
			} else if slice_eq(expr, seg_start, eq, 'BYSETPOS') {
				known_bit = u32(1 << 12)
				val_ok = validate_signed_nonzero_list(expr, val_start, pos, 366, 3)
			} else if slice_eq(expr, seg_start, eq, 'WKST') {
				known_bit = u32(1 << 13)
				val_ok = pos - val_start == 2 && is_weekday_2(expr, val_start)
			} else {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'unknown rrule part')
			}
			if (seen_keys & known_bit) != 0 {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'duplicate rrule part')
			}
			if !val_ok {
				return errors.new_literal(err_invalid_rule, .invalid_input, 'malformed value for rfc5545 rrule part')
			}
			seen_keys |= known_bit
			has_unsupported = true
		}
		seg_start = pos + 1
	}

	if !seen_freq {
		return errors.new_literal(err_invalid_rule, .invalid_input, 'missing mandatory FREQ part')
	}
	if seen_count && seen_until {
		return errors.new_literal(err_invalid_rule, .invalid_input, 'COUNT and UNTIL cannot both be specified')
	}
	if has_unsupported {
		return errors.new_literal(err_unsupported_part, .unsupported, 'unsupported rfc5545 rrule part')
	}
	return Rule{
		freq:            .monthly
		interval:        interval
		has_count:       seen_count
		count:           count
		has_bymonthday:  seen_bymonthday
		bymonthday_mask: bymonthday_mask
	}
}

// is_valid reports whether r holds a validated Rule.
pub fn (r Rule) is_valid() bool {
	if r.freq != .monthly || r.interval < 1 {
		return false
	}
	if r.has_count && r.count < 1 {
		return false
	}
	if r.has_bymonthday && (r.bymonthday_mask & u32(0xfffffffe)) == 0 {
		return false
	}
	return true
}

// frequency returns the recurrence frequency (.unset on zero-value Rule{}).
pub fn (r Rule) frequency() Frequency {
	return r.freq
}

// interval returns the recurrence interval (>= 1 on valid rules, 0 on zero-value).
pub fn (r Rule) interval() int {
	return r.interval
}

// has_count reports whether COUNT was specified.
pub fn (r Rule) has_count() bool {
	return r.has_count
}

// count returns the configured COUNT (0 if absent or uninitialized).
pub fn (r Rule) count() int {
	return r.count
}

// has_bymonthday reports whether BYMONTHDAY was explicitly specified.
pub fn (r Rule) has_bymonthday() bool {
	return r.has_bymonthday
}

// matches_monthday reports whether day (1..31) is set in BYMONTHDAY.
pub fn (r Rule) matches_monthday(day int) bool {
	if !r.has_bymonthday || day < 1 || day > 31 {
		return false
	}
	return (r.bymonthday_mask & (u32(1) << u32(day))) != 0
}

// bymonthday_count returns the number of distinct days in BYMONTHDAY (0 if omitted).
pub fn (r Rule) bymonthday_count() int {
	if !r.has_bymonthday {
		return 0
	}
	mut n := 0
	for d := 1; d <= 31; d++ {
		if (r.bymonthday_mask & (u32(1) << u32(d))) != 0 {
			n++
		}
	}
	return n
}

// bymonthdays returns a newly allocated sorted, deduplicated slice of explicit BYMONTHDAY values.
// Caller owns the returned slice and must free it under -gc none when len > 0.
pub fn (r Rule) bymonthdays() []int {
	n := r.bymonthday_count()
	if n == 0 {
		return []int{}
	}
	mut out := []int{len: n}
	mut idx := 0
	for d := 1; d <= 31; d++ {
		if (r.bymonthday_mask & (u32(1) << u32(d))) != 0 {
			out[idx] = d
			idx++
		}
	}
	return out
}

fn sift_down_i64(mut a []i64, start int, end int) {
	mut root := start
	for {
		child := root * 2 + 1
		if child > end {
			break
		}
		mut swap_idx := root
		if a[swap_idx] < a[child] {
			swap_idx = child
		}
		if child + 1 <= end && a[swap_idx] < a[child + 1] {
			swap_idx = child + 1
		}
		if swap_idx == root {
			break
		}
		tmp := a[root]
		a[root] = a[swap_idx]
		a[swap_idx] = tmp
		root = swap_idx
	}
}

fn heapsort_i64(mut a []i64) {
	n := a.len
	if n < 2 {
		return
	}
	mut start := (n - 2) / 2
	for start >= 0 {
		sift_down_i64(mut a, start, n - 1)
		if start == 0 {
			break
		}
		start--
	}
	mut end := n - 1
	for end > 0 {
		tmp := a[end]
		a[end] = a[0]
		a[0] = tmp
		end--
		sift_down_i64(mut a, 0, end)
	}
}

fn dedup_sorted_i64(mut a []i64) int {
	if a.len == 0 {
		return 0
	}
	mut write_idx := 1
	for i := 1; i < a.len; i++ {
		if a[i] != a[write_idx - 1] {
			a[write_idx] = a[i]
			write_idx++
		}
	}
	return write_idx
}

fn contains_sorted_i64(a []i64, count int, target i64) bool {
	if count <= 0 {
		return false
	}
	mut lo := 0
	mut hi := count
	for lo < hi {
		mid := lo + ((hi - lo) >> 1)
		v := a[mid]
		if v < target {
			lo = mid + 1
		} else if v > target {
			hi = mid
		} else {
			return true
		}
	}
	return false
}

// new_exdate_set constructs an immutable, sorted, deduplicated ExDateSet owning copies
// of all excluded UTC instants (must have nanoseconds == 0) and Gregorian civil dates.
// Caller retains ownership of input slices; call destroy() idempotently under -gc none.
pub fn new_exdate_set(instants []clock.Timestamp, civil_dates []CivilDate) !ExDateSet {
	total := u64(instants.len) + u64(civil_dates.len)
	if total > u64(max_exdates) {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'exdate count exceeds max_exdates')
	}
	for i := 0; i < instants.len; i++ {
		ts := instants[i]
		if !ts.is_valid() || ts.nanoseconds() != 0 {
			return errors.new_literal(err_invalid_input, .invalid_input, 'invalid or subsecond exdate timestamp')
		}
	}
	for i := 0; i < civil_dates.len; i++ {
		if !is_valid_civil_date(civil_dates[i]) {
			return errors.new_literal(err_invalid_input, .invalid_input, 'invalid exdate civil date')
		}
	}

	mut inst_secs := []i64{}
	mut inst_len := 0
	if instants.len > 0 {
		inst_secs = []i64{len: instants.len}
		for i := 0; i < instants.len; i++ {
			inst_secs[i] = instants[i].unix_seconds()
		}
		heapsort_i64(mut inst_secs)
		inst_len = dedup_sorted_i64(mut inst_secs)
	}

	mut days := []i64{}
	mut day_len := 0
	if civil_dates.len > 0 {
		days = []i64{len: civil_dates.len}
		for i := 0; i < civil_dates.len; i++ {
			d := civil_dates[i]
			days[i] = days_from_civil(i64(d.year), i64(d.month), i64(d.day))
		}
		heapsort_i64(mut days)
		day_len = dedup_sorted_i64(mut days)
	}

	st := &ExDateSetState{
		instant_secs: inst_secs
		instant_len:  inst_len
		civil_days:   days
		civil_len:    day_len
	}
	return ExDateSet{
		state: st
	}
}

// is_initialized reports whether e holds a live validated ExDateSet.
pub fn (e &ExDateSet) is_initialized() bool {
	return e.state != unsafe { nil }
}

// instant_count returns the number of distinct excluded UTC instants in e (0 if uninitialized).
pub fn (e &ExDateSet) instant_count() int {
	if e.state == unsafe { nil } {
		return 0
	}
	return e.state.instant_len
}

// civil_date_count returns the number of distinct excluded civil dates in e (0 if uninitialized).
pub fn (e &ExDateSet) civil_date_count() int {
	if e.state == unsafe { nil } {
		return 0
	}
	return e.state.civil_len
}

// len returns the total number of distinct excluded entries in e (0 if uninitialized).
pub fn (e &ExDateSet) len() int {
	if e.state == unsafe { nil } {
		return 0
	}
	return e.state.instant_len + e.state.civil_len
}

// contains_instant reports whether t's UTC instant is excluded in e.
// Returns false if e is uninitialized or t is invalid/subsecond.
pub fn (e &ExDateSet) contains_instant(t clock.Timestamp) bool {
	if e.state == unsafe { nil } || !t.is_valid() || t.nanoseconds() != 0 {
		return false
	}
	return contains_sorted_i64(e.state.instant_secs, e.state.instant_len, t.unix_seconds())
}

// contains_civil_date reports whether Gregorian civil date d is excluded in e.
// Returns false if e is uninitialized or d is invalid.
pub fn (e &ExDateSet) contains_civil_date(d CivilDate) bool {
	if e.state == unsafe { nil } || !is_valid_civil_date(d) {
		return false
	}
	day_num := days_from_civil(i64(d.year), i64(d.month), i64(d.day))
	return contains_sorted_i64(e.state.civil_days, e.state.civil_len, day_num)
}

// destroy releases all owned storage in e idempotently under -gc none.
pub fn (mut e ExDateSet) destroy() {
	if e.state == unsafe { nil } {
		return
	}
	mut st := e.state
	e.state = unsafe { nil }
	if st.instant_secs.cap > 0 {
		unsafe { st.instant_secs.free() }
	}
	if st.civil_days.cap > 0 {
		unsafe { st.civil_days.free() }
	}
	unsafe { free(st) }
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

fn compile_bound_rule(expr string, dtstart clock.Timestamp, has_exdates bool, ex_st &ExDateSetState, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundRule {
	if !zone.is_initialized() {
		return errors.new_literal(calendar.err_uninitialized, .invalid_input, 'uninitialized zone table')
	}
	if has_exdates && ex_st == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized exdate set')
	}
	if h.from_utc < calendar.min_horizon_utc || h.until_utc > calendar.max_horizon_utc
		|| h.from_utc >= h.until_utc {
		return errors.new_literal(calendar.err_invalid_horizon, .invalid_input, 'invalid rrule horizon')
	}
	if h.max_transitions <= 0 || h.max_candidates <= 0 {
		return errors.new_literal(calendar.err_invalid_horizon, .invalid_input, 'horizon limits must be positive')
	}
	if policy == .unset {
		return errors.new_literal(err_invalid_rule, .invalid_input, 'unset dst policy')
	}
	if h.from_utc < zone.from_utc() || h.until_utc > zone.until_utc() {
		return errors.new_literal(calendar.err_invalid_horizon, .invalid_input, 'horizon outside zone table coverage')
	}
	if !dtstart.is_valid() || dtstart.nanoseconds() != 0 {
		return errors.new_literal(err_invalid_input, .invalid_input, 'invalid or subsecond dtstart timestamp')
	}
	dtstart_utc := dtstart.unix_seconds()
	if dtstart_utc < h.from_utc || dtstart_utc >= h.until_utc {
		return errors.new_literal(calendar.err_zone_expired, .not_found, 'dtstart outside rrule horizon')
	}

	rule := parse(expr)!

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
	// can influence civil-time resolution inside [h.from_utc, h.until_utc).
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

	// Retain bounded successor transitions at/after h.until_utc that can either:
	// (a) overlap any in-horizon spring-forward civil gap (required for both DST policies
	//     to prevent phantom shifted runs or dropped COUNT positions on shortened horizons), or
	// (b) change the active offset at a gap-shifted UTC instant in [tr.utc_sec, tr.utc_sec + delta)
	//     under .shift_forward_and_first_ambiguous (e.g. affecting year-9999 representability).
	mut slice_end := end_idx
	zone_tr_count := zone.transition_count()
	if policy != .fixed_offset && end_idx < zone_tr_count {
		mut has_gap := false
		mut max_gap_local_rel := i64(0)
		mut has_shift_end := false
		mut max_shift_end_utc := i64(0)
		for i := slice_start; i < end_idx; i++ {
			if tr := zone.transition_at(i) {
				if tr.new_offset_sec > tr.old_offset_sec {
					dt := u64(h.until_utc) - u64(tr.utc_sec)
					if dt >= max_offset_span_sec {
						continue
					}
					gap_rel := i64(tr.new_offset_sec) - i64(dt)
					if !has_gap || gap_rel > max_gap_local_rel {
						has_gap = true
						max_gap_local_rel = gap_rel
					}
					if policy == .shift_forward_and_first_ambiguous {
						delta_sec := i64(tr.new_offset_sec) - i64(tr.old_offset_sec)
						shift_end := sat_add_i64(tr.utc_sec, delta_sec)
						if !has_shift_end || shift_end > max_shift_end_utc {
							has_shift_end = true
							max_shift_end_utc = shift_end
						}
					}
				}
			}
		}
		if has_gap || has_shift_end {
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
				overlaps_gap := has_gap && diff > 0 && ahead < u64(diff)
				affects_shifted_utc := has_shift_end && next_tr.utc_sec < max_shift_end_utc
				if overlaps_gap || affects_shifted_utc {
					slice_end = k + 1
				}
			}
		}
	}

	slice_count := slice_end - slice_start
	if slice_count > h.max_transitions {
		return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'retained zone transitions exceed max_transitions')
	}

	mut base_off_sec := zone.initial_offset_sec()
	if slice_start > 0 {
		if prev_tr := zone.transition_at(slice_start - 1) {
			base_off_sec = prev_tr.new_offset_sec
		}
	} else if slice_count == 0 {
		base_off_sec = zone.offset_at_utc(h.from_utc)!
	}
	base_off_min := validate_minute_offset(base_off_sec)!

	dtstart_off_sec := zone.offset_at_utc(dtstart_utc)!
	dtstart_off_min := validate_minute_offset(dtstart_off_sec)!
	dtstart_local_sec := sat_add_i64(dtstart_utc, i64(dtstart_off_min) * 60)
	dtstart_days := floor_div_86400(dtstart_local_sec)
	start_year, start_month, start_day := civil_from_days(dtstart_days)
	if start_year < 0 || start_year > 9999 {
		return errors.new_literal(err_invalid_input, .invalid_input, 'dtstart local civil year outside 0000..9999')
	}
	mut tod := dtstart_local_sec % 86400
	if tod < 0 {
		tod += 86400
	}
	dtstart_off_k := if dtstart_off_min == 0 && policy == .fixed_offset {
		clock.OffsetKind.utc_z
	} else {
		clock.OffsetKind.fixed_offset
	}
	norm_dtstart := clock.new_timestamp(dtstart_utc, 0, dtstart_off_min, dtstart_off_k,
		0, dtstart.source())!

	mut owned_trs := []RruleTransition{}
	mut min_off_min := base_off_min
	mut max_off_min := base_off_min
	mut local_ordered := true
	if slice_count > 0 {
		owned_trs = []RruleTransition{len: slice_count}
		mut prev_hi := min_i64
		for i := 0; i < slice_count; i++ {
			tr := zone.transition_at(slice_start + i) or {
				unsafe { owned_trs.free() }
				return errors.new_literal(err_invalid_rule, .internal, 'missing zone transition')
			}
			old_m := validate_minute_offset(tr.old_offset_sec) or {
				unsafe { owned_trs.free() }
				return err
			}
			new_m := validate_minute_offset(tr.new_offset_sec) or {
				unsafe { owned_trs.free() }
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
			old_local := sat_add_i64(tr.utc_sec, i64(old_m) * 60)
			new_local := sat_add_i64(tr.utc_sec, i64(new_m) * 60)
			lo_local := if old_local < new_local { old_local } else { new_local }
			hi_local := if old_local > new_local { old_local } else { new_local }
			if i > 0 && lo_local < prev_hi {
				local_ordered = false
			}
			prev_hi = hi_local
			owned_trs[i] = RruleTransition{
				utc_sec:        tr.utc_sec
				old_offset_min: old_m
				new_offset_min: new_m
			}
		}
	}

	mut owned_ex_inst := []i64{}
	mut owned_ex_days := []i64{}
	if has_exdates {
		if ex_st.instant_len > 0 {
			owned_ex_inst = []i64{len: ex_st.instant_len}
			for i := 0; i < ex_st.instant_len; i++ {
				owned_ex_inst[i] = ex_st.instant_secs[i]
			}
		}
		if ex_st.civil_len > 0 {
			owned_ex_days = []i64{len: ex_st.civil_len}
			for i := 0; i < ex_st.civil_len; i++ {
				owned_ex_days[i] = ex_st.civil_days[i]
			}
		}
	}

	eff_mask := if rule.has_bymonthday {
		rule.bymonthday_mask
	} else {
		u32(1) << u32(start_day)
	}

	st := &BoundRuleState{
		rule:                      rule
		eff_bymonthday_mask:       eff_mask
		dtstart:                   norm_dtstart
		dtstart_utc:               dtstart_utc
		dtstart_local_sec:         dtstart_local_sec
		dtstart_off_min:           dtstart_off_min
		start_abs_m:               start_year * 12 + i64(start_month - 1)
		time_of_day_sec:           tod
		zone_from_utc:             zone.from_utc()
		zone_until_utc:            zone.until_utc()
		horizon:                   h
		policy:                    policy
		base_off_min:              base_off_min
		min_off_min:               min_off_min
		max_off_min:               max_off_min
		transitions_local_ordered: local_ordered
		transitions:               owned_trs
		exdate_instants:           owned_ex_inst
		exdate_days:               owned_ex_days
	}
	return BoundRule{
		state: st
	}
}

// compile validates expr, dtstart, zone, h, and policy, extracts minute-aligned
// transitions over [h.from_utc, h.until_utc), and returns an owned BoundRule with no EXDATEs.
pub fn compile(expr string, dtstart clock.Timestamp, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundRule {
	return compile_bound_rule(expr, dtstart, false, unsafe { nil }, zone, h, policy)
}

// compile_with_exdates validates expr, dtstart, exdates, zone, h, and policy, copies all
// retained transitions and EXDATE entries into an owned BoundRule, and fails closed if
// exdates is uninitialized. Destroying zone or exdates afterward leaves BoundRule valid.
pub fn compile_with_exdates(expr string, dtstart clock.Timestamp, exdates &ExDateSet, zone &calendar.ZoneTable, h Horizon, policy schedule.DstPolicy) !BoundRule {
	if exdates == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized exdate set')
	}
	return compile_bound_rule(expr, dtstart, true, exdates.state, zone, h, policy)
}

// is_initialized reports whether r holds a live compiled BoundRule.
pub fn (r &BoundRule) is_initialized() bool {
	return r.state != unsafe { nil }
}

// rule returns the parsed Rule of r (zero-value if uninitialized).
pub fn (r &BoundRule) rule() Rule {
	if r.state == unsafe { nil } {
		return Rule{}
	}
	return r.state.rule
}

// dtstart returns the zone-normalized dtstart Timestamp of r (zero-value if uninitialized).
pub fn (r &BoundRule) dtstart() clock.Timestamp {
	if r.state == unsafe { nil } {
		return clock.Timestamp{}
	}
	return r.state.dtstart
}

// horizon returns the configured Horizon of r (zeroed if uninitialized).
pub fn (r &BoundRule) horizon() Horizon {
	if r.state == unsafe { nil } {
		return Horizon{}
	}
	return r.state.horizon
}

// policy returns the configured DstPolicy of r (.unset if uninitialized).
pub fn (r &BoundRule) policy() schedule.DstPolicy {
	if r.state == unsafe { nil } {
		return .unset
	}
	return r.state.policy
}

fn (st &BoundRuleState) offset_min_at_utc(utc_sec i64) int {
	n := st.transitions.len
	if st.policy == .fixed_offset || n == 0 {
		return st.base_off_min
	}
	if utc_sec < st.transitions[0].utc_sec {
		return st.transitions[0].old_offset_min
	}
	mut lo := 0
	mut hi := n - 1
	for lo < hi {
		mid := lo + ((hi - lo + 1) >> 1)
		if st.transitions[mid].utc_sec <= utc_sec {
			lo = mid
		} else {
			hi = mid - 1
		}
	}
	return st.transitions[lo].new_offset_min
}

fn (st &BoundRuleState) resolve_local_sec(local_naive_sec i64) ResolvedInstant {
	n := st.transitions.len
	if st.policy == .fixed_offset || n == 0 {
		off_m := st.base_off_min
		cand_utc := local_naive_sec - i64(off_m) * 60
		if cand_utc < st.zone_from_utc {
			return ResolvedInstant{}
		}
		if cand_utc >= st.zone_until_utc {
			return ResolvedInstant{
				valid:       true
				out_of_zone: true
				utc_sec:     cand_utc
				offset_min:  off_m
			}
		}
		return ResolvedInstant{
			valid:      true
			utc_sec:    cand_utc
			offset_min: off_m
		}
	}
	if st.transitions_local_ordered {
		mut lo := 0
		mut hi := n
		for lo < hi {
			mid := lo + ((hi - lo) >> 1)
			tr := st.transitions[mid]
			old_local := tr.utc_sec + i64(tr.old_offset_min) * 60
			new_local := tr.utc_sec + i64(tr.new_offset_min) * 60
			hi_local := if old_local > new_local { old_local } else { new_local }
			if hi_local <= local_naive_sec {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		if lo == n {
			off_m := st.transitions[n - 1].new_offset_min
			cand_utc := local_naive_sec - i64(off_m) * 60
			if cand_utc < st.zone_from_utc {
				return ResolvedInstant{}
			}
			if cand_utc >= st.zone_until_utc {
				return ResolvedInstant{
					valid:       true
					out_of_zone: true
					utc_sec:     cand_utc
					offset_min:  off_m
				}
			}
			return ResolvedInstant{
				valid:      true
				utc_sec:    cand_utc
				offset_min: off_m
			}
		}
		tr := st.transitions[lo]
		old_local := tr.utc_sec + i64(tr.old_offset_min) * 60
		new_local := tr.utc_sec + i64(tr.new_offset_min) * 60
		lo_local := if old_local < new_local { old_local } else { new_local }
		if local_naive_sec < lo_local {
			off_m := tr.old_offset_min
			cand_utc := local_naive_sec - i64(off_m) * 60
			if cand_utc < st.zone_from_utc {
				return ResolvedInstant{}
			}
			return ResolvedInstant{
				valid:      true
				utc_sec:    cand_utc
				offset_min: off_m
			}
		}
		if tr.new_offset_min > tr.old_offset_min {
			if st.policy == .skip_nonexistent_and_first_ambiguous {
				return ResolvedInstant{}
			}
			cand_utc := local_naive_sec - i64(tr.old_offset_min) * 60
			if cand_utc >= st.zone_until_utc {
				// Shifted UTC instant lies outside source ZoneTable coverage:
				// never extrapolate an unverified offset past zone_until_utc.
				return ResolvedInstant{
					valid:       true
					out_of_zone: true
					utc_sec:     cand_utc
				}
			}
			cand_off := st.offset_min_at_utc(cand_utc)
			return ResolvedInstant{
				valid:      true
				utc_sec:    cand_utc
				offset_min: cand_off
			}
		}
		// Fall-back ambiguity: prefer the earlier pre-transition occurrence when it lies
		// inside source ZoneTable coverage (>= zone_from_utc); otherwise select the
		// post-transition occurrence (enforcing zone_until_utc).
		first_utc := local_naive_sec - i64(tr.old_offset_min) * 60
		if first_utc >= st.zone_from_utc {
			return ResolvedInstant{
				valid:      true
				utc_sec:    first_utc
				offset_min: tr.old_offset_min
			}
		}
		second_utc := local_naive_sec - i64(tr.new_offset_min) * 60
		if second_utc >= st.zone_from_utc {
			if second_utc >= st.zone_until_utc {
				return ResolvedInstant{
					valid:       true
					out_of_zone: true
					utc_sec:     second_utc
					offset_min:  tr.new_offset_min
				}
			}
			return ResolvedInstant{
				valid:      true
				utc_sec:    second_utc
				offset_min: tr.new_offset_min
			}
		}
		return ResolvedInstant{}
	}

	// Fallback for overlapping synthetic transitions: scan UTC segments in strictly
	// ascending UTC order within source ZoneTable coverage [zone_from_utc, zone_until_utc)
	// to select the earliest real UTC occurrence before gap policy.
	min_off_sec := i64(st.min_off_min) * 60
	max_off_sec := i64(st.max_off_min) * 60
	mut first_idx := 0
	mut hi1 := n
	for first_idx < hi1 {
		mid := first_idx + ((hi1 - first_idx) >> 1)
		if st.transitions[mid].utc_sec + max_off_sec <= local_naive_sec {
			first_idx = mid + 1
		} else {
			hi1 = mid
		}
	}
	mut end_idx := first_idx
	mut hi2 := n
	for end_idx < hi2 {
		mid := end_idx + ((hi2 - end_idx) >> 1)
		if st.transitions[mid].utc_sec + min_off_sec <= local_naive_sec {
			end_idx = mid + 1
		} else {
			hi2 = mid
		}
	}
	mut final_seg_past_end := false
	mut final_seg_utc := i64(0)
	for seg := first_idx; seg <= end_idx; seg++ {
		mut seg_off := st.base_off_min
		mut seg_start := st.zone_from_utc
		mut seg_end := st.zone_until_utc
		if seg == 0 {
			seg_off = st.transitions[0].old_offset_min
			seg_end = st.transitions[0].utc_sec
		} else {
			seg_off = st.transitions[seg - 1].new_offset_min
			seg_start = if st.transitions[seg - 1].utc_sec > st.zone_from_utc {
				st.transitions[seg - 1].utc_sec
			} else {
				st.zone_from_utc
			}
			if seg < n {
				seg_end = st.transitions[seg].utc_sec
			}
		}
		cand_utc := local_naive_sec - i64(seg_off) * 60
		if cand_utc >= seg_start && cand_utc < seg_end {
			return ResolvedInstant{
				valid:      true
				utc_sec:    cand_utc
				offset_min: seg_off
			}
		}
		if seg == n && cand_utc >= st.zone_until_utc {
			final_seg_past_end = true
			final_seg_utc = cand_utc
		}
	}
	for i := first_idx; i < end_idx; i++ {
		tr := st.transitions[i]
		if tr.new_offset_min > tr.old_offset_min {
			old_local := tr.utc_sec + i64(tr.old_offset_min) * 60
			new_local := tr.utc_sec + i64(tr.new_offset_min) * 60
			if local_naive_sec >= old_local && local_naive_sec < new_local {
				if st.policy == .skip_nonexistent_and_first_ambiguous {
					return ResolvedInstant{}
				}
				cand_utc := local_naive_sec - i64(tr.old_offset_min) * 60
				if cand_utc >= st.zone_until_utc {
					return ResolvedInstant{
						valid:       true
						out_of_zone: true
						utc_sec:     cand_utc
					}
				}
				cand_off := st.offset_min_at_utc(cand_utc)
				return ResolvedInstant{
					valid:      true
					utc_sec:    cand_utc
					offset_min: cand_off
				}
			}
		}
	}
	if final_seg_past_end {
		return ResolvedInstant{
			valid:       true
			out_of_zone: true
			utc_sec:     final_seg_utc
		}
	}
	return ResolvedInstant{}
}

fn (st &BoundRuleState) is_excluded(utc_sec i64, off_min int) bool {
	if st.exdate_instants.len > 0
		&& contains_sorted_i64(st.exdate_instants, st.exdate_instants.len, utc_sec) {
		return true
	}
	if st.exdate_days.len > 0 {
		local_sec := sat_add_i64(utc_sec, i64(off_min) * 60)
		local_day := floor_div_86400(local_sec)
		if contains_sorted_i64(st.exdate_days, st.exdate_days.len, local_day) {
			return true
		}
	}
	return false
}

fn build_output_timestamp(st &BoundRuleState, best_utc i64, best_off int, src clock.TimeSource) !clock.Timestamp {
	if best_utc < st.horizon.from_utc || best_utc >= st.horizon.until_utc {
		return errors.new_literal(calendar.err_zone_expired, .not_found, 'next occurrence exceeds rrule horizon')
	}
	off_k := if best_off == 0 && st.policy == .fixed_offset {
		clock.OffsetKind.utc_z
	} else {
		clock.OffsetKind.fixed_offset
	}
	return clock.new_timestamp(best_utc, 0, best_off, off_k, 0, src)
}

fn eval_occurrence(st &BoundRuleState, strict_after bool, after_utc i64, src clock.TimeSource) !clock.Timestamp {
	min_off_sec := i64(st.min_off_min) * 60
	max_off_sec := i64(st.max_off_min) * 60
	until_local_cutoff := sat_add_i64(st.horizon.until_utc, max_off_sec)
	step := i64(st.rule.interval)

	eff_floor_utc := if strict_after && after_utc >= st.dtstart_utc {
		sat_add_i64(after_utc, 1)
	} else {
		st.dtstart_utc
	}

	mut abs_m := st.start_abs_m
	if !st.rule.has_count {
		min_local := sat_add_i64(eff_floor_utc, min_off_sec)
		min_days := floor_div_86400(min_local)
		min_y, min_m, _ := civil_from_days(min_days)
		if min_y > 9999 {
			abs_m = max_abs_month + 1
		} else if min_y >= 0 {
			min_abs_m := min_y * 12 + i64(min_m - 1)
			if min_abs_m > st.start_abs_m {
				diff := min_abs_m - st.start_abs_m
				q := (diff + step - 1) / step
				abs_m = st.start_abs_m + q * step
			}
		}
	}

	mut candidates_used := 0
	mut rrule_emitted := 0
	mut has_prev_utc := false
	mut prev_utc := i64(0)
	mut saw_post_horizon := false
	mut has_best := false
	mut best_utc := i64(0)
	mut best_off := 0

	for {
		if abs_m > max_abs_month {
			if has_best {
				return build_output_timestamp(st, best_utc, best_off, src)
			}
			if saw_post_horizon || year_10000_utc_sec >= until_local_cutoff {
				return errors.new_literal(calendar.err_zone_expired, .not_found, 'no occurrence within rrule horizon')
			}
			return errors.new_literal(err_exhausted, .not_found, 'recurrence series exhausted calendar range')
		}

		year := abs_m / 12
		month := int(abs_m % 12) + 1
		month_start_local := days_from_civil(year, i64(month), 1) * 86400

		if has_best && month_start_local >= sat_add_i64(best_utc, max_off_sec) {
			return build_output_timestamp(st, best_utc, best_off, src)
		}
		if !has_best && month_start_local >= until_local_cutoff {
			return errors.new_literal(calendar.err_zone_expired, .not_found, 'no occurrence within rrule horizon')
		}

		dim := days_in_month(int(year), month)
		for d := 1; d <= 31; d++ {
			if (st.eff_bymonthday_mask & (u32(1) << u32(d))) == 0 {
				continue
			}

			mut local_sec := i64(0)
			if d <= dim {
				local_sec = days_from_civil(year, i64(month), i64(d)) * 86400 + st.time_of_day_sec
				if local_sec < st.dtstart_local_sec {
					// Nominal civil date strictly precedes DTSTART in the starting month;
					// never resolve or count it toward COUNT even under >24h jumps.
					continue
				}
				if has_best && local_sec >= sat_add_i64(best_utc, max_off_sec) {
					return build_output_timestamp(st, best_utc, best_off, src)
				}
				if !has_best && local_sec >= until_local_cutoff {
					return errors.new_literal(calendar.err_zone_expired, .not_found, 'no occurrence within rrule horizon')
				}
			} else {
				next_month_local := (days_from_civil(year, i64(month), i64(dim)) + 1) * 86400
				if has_best && next_month_local >= sat_add_i64(best_utc, max_off_sec) {
					return build_output_timestamp(st, best_utc, best_off, src)
				}
				if !has_best && next_month_local >= until_local_cutoff {
					return errors.new_literal(calendar.err_zone_expired, .not_found, 'no occurrence within rrule horizon')
				}
			}

			if candidates_used >= st.horizon.max_candidates {
				return errors.new_literal(err_limit_exceeded, .limit_exceeded, 'rrule candidate evaluation budget exceeded')
			}
			candidates_used++

			if d > dim {
				// RFC 5545 Section 3.3.10: nonexistent calendar date silently ignored.
				continue
			}

			// Preserve DTSTART's exact verified instant and offset when its local civil
			// date matches the rule (including when DTSTART lies in a fall-back repeated hour).
			res := if local_sec == st.dtstart_local_sec {
				ResolvedInstant{
					valid:      true
					utc_sec:    st.dtstart_utc
					offset_min: st.dtstart_off_min
				}
			} else {
				st.resolve_local_sec(local_sec)
			}
			if !res.valid {
				// Nonexistent DST wall time skipped under .skip_nonexistent_and_first_ambiguous.
				continue
			}
			// For in-coverage resolutions, reject resolved local wall times outside
			// Gregorian 0000..9999 (e.g. a 9999-12-31 spring-forward shifting into local
			// year 10000). Never use an unverified offset past zone_until_utc to discard
			// an out-of-coverage candidate or release its COUNT position.
			if !res.out_of_zone {
				res_local := sat_add_i64(res.utc_sec, i64(res.offset_min) * 60)
				res_y, _, _ := civil_from_days(floor_div_86400(res_local))
				if res_y < 0 || res_y > 9999 {
					continue
				}
			}
			if res.utc_sec < st.dtstart_utc {
				continue
			}
			// Deduplicate identical UTC instants (e.g. 24-hour spring-forward jump such as
			// Pacific/Apia 2011-12-30 shifting day D onto day D+1's exact instant). Because
			// |off_a - off_b| <= 172680 < 2*86400, only adjacent days can collide.
			if has_prev_utc && res.utc_sec == prev_utc {
				continue
			}
			has_prev_utc = true
			prev_utc = res.utc_sec

			if st.rule.has_count {
				rrule_emitted++
			}
			qualifies := if strict_after { res.utc_sec > after_utc } else { true }
			if qualifies {
				if res.utc_sec >= st.horizon.until_utc {
					// Never admit out-of-horizon candidates into has_best, and remember
					// horizon expiration so EXDATE cannot mask it as COUNT exhaustion.
					saw_post_horizon = true
				} else if res.utc_sec >= st.horizon.from_utc
					&& !st.is_excluded(res.utc_sec, res.offset_min) {
					if !has_best || res.utc_sec < best_utc {
						has_best = true
						best_utc = res.utc_sec
						best_off = res.offset_min
					}
				}
			}
			if st.rule.has_count && rrule_emitted >= st.rule.count {
				if has_best {
					return build_output_timestamp(st, best_utc, best_off, src)
				}
				if saw_post_horizon {
					return errors.new_literal(calendar.err_zone_expired, .not_found, 'next occurrence exceeds rrule horizon')
				}
				return errors.new_literal(err_exhausted, .not_found, 'recurrence COUNT exhausted')
			}
		}

		abs_m += step
	}
	return errors.new_literal(err_exhausted, .not_found, 'recurrence series exhausted')
}

// first returns the earliest non-excluded occurrence at or after dtstart within
// [horizon.from_utc, horizon.until_utc), bounded by horizon.max_candidates.
// When BYMONTHDAY is specified and dtstart's local civil day is not in BYMONTHDAY,
// occurrences are generated strictly from BYMONTHDAY candidates at or after dtstart's
// local civil time; when dtstart's local civil day matches the rule (including in a
// fall-back repeated hour), dtstart's exact instant and offset are preserved as the
// first counted occurrence.
pub fn (r &BoundRule) first() !clock.Timestamp {
	if r.state == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized bound rule')
	}
	return eval_occurrence(r.state, false, 0, r.state.dtstart.source())
}

// next_after returns the earliest non-excluded occurrence strictly after `after`
// (and at or after dtstart) within [horizon.from_utc, horizon.until_utc),
// bounded by horizon.max_candidates.
// For rules without COUNT, next_after jumps in O(1) directly to the earliest
// candidate month reachable from `after`. For COUNT-bounded rules, stateless
// next_after walks from dtstart to maintain exact COUNT accounting, so callers
// must size horizon.max_candidates to cover all (month, day) probes from dtstart
// through the queried occurrence.
// Fails closed with err_uninitialized on zero/destroyed BoundRule, err_invalid_input
// on invalid Timestamp, calendar.err_zone_expired outside [from_utc, until_utc) or when
// the next occurrence reaches/exceeds until_utc, err_limit_exceeded when max_candidates
// is exhausted before confirming the earliest occurrence, and err_exhausted when COUNT
// or Gregorian year 9999 is exhausted.
pub fn (r &BoundRule) next_after(after clock.Timestamp) !clock.Timestamp {
	if r.state == unsafe { nil } {
		return errors.new_literal(err_uninitialized, .invalid_input, 'uninitialized bound rule')
	}
	if !after.is_valid() {
		return errors.new_literal(err_invalid_input, .invalid_input, 'invalid timestamp')
	}
	after_utc := after.unix_seconds()
	if after_utc < r.state.horizon.from_utc || after_utc >= r.state.horizon.until_utc {
		return errors.new_literal(calendar.err_zone_expired, .not_found, 'timestamp outside rrule horizon')
	}
	return eval_occurrence(r.state, true, after_utc, after.source())
}

// destroy releases all owned storage in r idempotently under -gc none.
pub fn (mut r BoundRule) destroy() {
	if r.state == unsafe { nil } {
		return
	}
	mut st := r.state
	r.state = unsafe { nil }
	if st.transitions.cap > 0 {
		unsafe { st.transitions.free() }
	}
	if st.exdate_instants.cap > 0 {
		unsafe { st.exdate_instants.free() }
	}
	if st.exdate_days.cap > 0 {
		unsafe { st.exdate_days.free() }
	}
	unsafe { free(st) }
}
