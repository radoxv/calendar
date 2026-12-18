# Mathematical Laws & Invariants — `radoxv/calendar`

All three production modules carry dedicated law suites (`calendar_laws_test.v`,
`cron/cron_laws_test.v`, and `rrule/rrule_laws_test.v`) validating algebraic and
oracle-equivalence properties under both default GC and `-gc none`
ASan/LSan/UBSan.

## Root `calendar` Laws (`calendar_laws_test.v`)

1. **Binary-search oracle equivalence:**
   For any valid `ZoneTable` with `T in {0, 1, 2, 7, 16, 63, 256, 1000}`
   transitions and any `t` in `[from_utc, until_utc)` (including `from_utc`,
   `until_utc - 1`, and `tr.utc_sec - 1`, `tr.utc_sec`, `tr.utc_sec + 1` for
   every transition):
   `z.offset_at_utc(t) == linear_offset_oracle(initial, transitions, t)`.
2. **Half-open horizon partition:**
   `z.is_in_horizon(t)` holds iff `from_utc <= t && t < until_utc`, and
   `z.offset_at_utc(t)` returns `err_zone_expired` iff `!z.is_in_horizon(t)`.
3. **Canonical `RTZ1` round-trip invariance:**
   For any valid `ZoneTable` `z`, letting `b = z.encode()` and `d = z.digest()`:
   `z2 = open_zone_table(b, d, z.transition_count())` succeeds,
   `z2.digest() == d`, and `z2.encode() == b` byte-for-byte.
4. **Single-bit tamper rejection (SHA-256 integrity):**
   For every byte index `i` in `0 .. b.len`, flipping a bit in `b[i]` causes
   `open_zone_table(b_mutated, d, ...)` to fail closed with
   `err_digest_mismatch` (`262005`).

## `calendar.cron` Laws (`cron/cron_laws_test.v`)

1. **Strict UTC monotonicity & horizon containment:**
   Repeated `next_after` calls produce a strictly increasing sequence
   `t_0 < t_1 < ... < t_k` satisfying `from_utc <= t_i < until_utc`, terminating
   with `calendar.err_zone_expired`.
2. **Sub-horizon restriction consistency:**
   For any sub-horizon `H_sub = [a, b)` inside `H_full = [from_utc, until_utc)`,
   every occurrence emitted by `compile(expr, z, H_sub, policy)` inside `[a, b)`
   equals the corresponding occurrence from `compile(expr, z, H_full, policy)`
   in both UTC instant and display offset.
3. **Brute-force civil oracle equivalence across DST:**
   Across 30-minute (`Australia/Lord_Howe`) and 60-minute (`Europe/Rome`) DST
   boundaries under `.skip_nonexistent_and_first_ambiguous`, `BoundSchedule`
   matches a minute-by-minute brute-force `ZoneTable.offset_at_utc` oracle at
   every minute.
4. **`first_divergence` reflexivity & symmetry:**
   - Reflexivity: `first_divergence(expr, z, z, h, policy, after, n)` never
     returns `.diverged` (always `.agreed` or `.horizon_exhausted`).
   - Symmetry: `ab = first_divergence(expr, a, b, ...)` and
     `ba = first_divergence(expr, b, a, ...)` report identical `status` and
     `divergence_index`, with `ab.a_timestamp == ba.b_timestamp` and
     `ab.b_timestamp == ba.a_timestamp`.

## `calendar.rrule` Laws (`rrule/rrule_laws_test.v`)

1. **Strict UTC monotonicity, horizon containment, and `ZoneTable` offset parity:**
   `first()` followed by repeated `next_after` produces a strictly increasing
   sequence `dtstart <= t_0 < t_1 < ... < t_k < until_utc` where every `t_i`
   agrees with `zone.offset_at_utc(t_i)`, terminating with `err_zone_expired`
   or `err_exhausted`.
2. **Independent Gregorian + `ZoneTable` oracle equivalence across DST:**
   Across `Europe/Rome` (60-minute DST) and `Australia/Lord_Howe` (30-minute
   DST) under `.skip_nonexistent_and_first_ambiguous`, `BoundRule` matches an
   independent `ZoneTable.offset_at_utc` civil-date oracle on every occurrence.
3. **Sub-horizon restriction consistency:**
   For any sub-horizon `[a, b) ⊆ [from_utc, until_utc)` containing `dtstart`,
   every occurrence emitted inside `[a, b)` matches the full-horizon rule in
   both exact UTC instant and display offset.
4. **`EXDATE` exact set-difference algebra & `BYMONTHDAY` invariance:**
   `BYMONTHDAY` permutations and duplicates (`15,31` vs `31,15,31,+15`) emit
   identical sequences, and adding any subset `S` to `ExDateSet` removes `S`
   and only `S` from the emitted series (`RecurrenceSet = RRULE \ EXDATE`).
