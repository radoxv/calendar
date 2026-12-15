module main

import base.clock as bclock
import base.errors
import calendar
import calendar.cron

fn run() ! {
	// 2026 Europe/Rome transitions:
	// - Spring-forward: 2026-03-29T01:00:00Z (1774746000) CET (+3600) -> CEST (+7200)
	// - Fall-back:      2026-10-25T01:00:00Z (1792890000) CEST (+7200) -> CET (+3600)
	from_utc := i64(1767225600) // 2026-01-01T00:00:00Z
	until_utc := i64(1798761600) // 2027-01-01T00:00:00Z

	mut rome_trs := []calendar.ZoneTransition{len: 2}
	defer {
		unsafe { rome_trs.free() }
	}
	rome_trs[0] = calendar.ZoneTransition{
		utc_sec:        1774746000
		old_offset_sec: 3600
		new_offset_sec: 7200
	}
	rome_trs[1] = calendar.ZoneTransition{
		utc_sec:        1792890000
		old_offset_sec: 7200
		new_offset_sec: 3600
	}

	mut rome := calendar.new_zone_table('Europe/Rome', '2026a', from_utc, until_utc, 3600,
		rome_trs)!
	defer {
		rome.destroy()
	}

	// Canonical RTZ1 encode + SHA-256 verified open_zone_table round-trip.
	blob := rome.encode()!
	defer {
		unsafe { blob.free() }
	}
	dig := rome.digest()
	mut expected := []u8{len: 32}
	defer {
		unsafe { expected.free() }
	}
	for i in 0 .. 32 {
		expected[i] = dig[i]
	}

	mut verified := calendar.open_zone_table(blob, expected, 8)!
	defer {
		verified.destroy()
	}

	h := cron.Horizon{
		from_utc:        from_utc
		until_utc:       until_utc
		max_transitions: 8
		max_candidates:  400
	}

	// 1. Europe/Rome 2026-03-29 02:30 nonexistent gap -> shifts forward to 03:30+02:00 (01:30Z).
	mut gap_sched := cron.compile('30 2 29 3 *', &verified, h, .shift_forward_and_first_ambiguous)!
	defer {
		gap_sched.destroy()
	}
	before_gap := bclock.parse('2026-03-29T00:00:00Z')!
	gap_run := gap_sched.next_after(before_gap)!
	gap_str := gap_run.format_rfc3339()!
	defer {
		unsafe { gap_str.free() }
	}
	assert gap_str == '2026-03-29T03:30:00+02:00'

	// 2. Europe/Rome 2026-10-25 02:30 ambiguous fall-back -> first occurrence 02:30+02:00 (00:30Z).
	mut amb_sched := cron.compile('30 2 25 10 *', &verified, h, .shift_forward_and_first_ambiguous)!
	defer {
		amb_sched.destroy()
	}
	before_amb := bclock.parse('2026-10-25T00:00:00Z')!
	amb_run := amb_sched.next_after(before_amb)!
	amb_str := amb_run.format_rfc3339()!
	defer {
		unsafe { amb_str.free() }
	}
	assert amb_str == '2026-10-25T02:30:00+02:00'

	// 3. Edition divergence: simulate a policy edition removing DST after spring.
	mut alt_trs := []calendar.ZoneTransition{len: 1}
	defer {
		unsafe { alt_trs.free() }
	}
	alt_trs[0] = rome_trs[0]
	mut rome_alt := calendar.new_zone_table('Europe/Rome', '2026b-nodst', from_utc, until_utc,
		3600, alt_trs)!
	defer {
		rome_alt.destroy()
	}

	start := bclock.parse('2026-10-20T00:00:00Z')!
	diff := cron.first_divergence('0 9 * * *', &verified, &rome_alt, h, .shift_forward_and_first_ambiguous,
		start, 30)!
	assert diff.status == .diverged
	assert diff.divergence_index == 5

	hex := calendar.digest_hex(dig)
	defer {
		unsafe { hex.free() }
	}
	println('calendar basic example ok')
}

fn main() {
	run() or {
		errors.destroy_error(err)
		eprintln('calendar example failed')
		exit(1)
	}
}
