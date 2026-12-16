#!/usr/bin/env python3
"""Offline RFC 8536 / RFC 9636 TZif v2/v3/v4 to canonical RTZ1 ZoneTable compiler.

Mechanism-only, stdlib-only, fail-closed:
- No hardcoded filesystem paths, zone names, releases, or horizon defaults.
- Rejects v1-only files, leap-second files (leapcnt != 0), structurally invalid
  TZif v2+ blocks, rule-less DST footers, inconsistent footers, and horizons
  extending into unspecified local time.
- Expands RFC 8536 / POSIX TZ footer rules strictly bounded to [from_utc, until_utc).
- Emits deterministic big-endian RTZ1 bytes verified by calendar.open_zone_table
  using kernels.bytes.sha256.
- Optional --verify-zoneinfo performs a sampled cross-check of from_utc,
  until_utc - 1, both t - 1 and t of every emitted transition, and interval
  midpoints against Python's zoneinfo.ZoneInfo.from_file before writing output.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import struct
import sys
import zoneinfo

RTZ_MAGIC = b'RTZ1'
RTZ_VERSION = 1
RTZ_FLAGS = 0
MIN_OFFSET_SEC = -86400
MAX_OFFSET_SEC = 86400
MIN_HORIZON_UTC = -(1 << 63) + 86400
MAX_HORIZON_UTC = (1 << 63) - 1 - 86400
MAX_ZONE_NAME_LEN = 255
MAX_RELEASE_LEN = 64
MAX_POSIX_EXPANSION_YEARS = 1000
MIN_POSIX_RULE_YEAR = -9999
MAX_POSIX_RULE_YEAR = 99999

# Complete set of all 14 distinct Gregorian calendar year shapes
# (7 Jan-1 weekdays x non-leap and leap), making hemisphere classification
# mathematically invariant to the caller's requested horizon window.
_CANONICAL_GREGORIAN_YEARS = (
    2001, 2002, 2003, 2009, 2010, 2005, 2006,  # non-leap: Mon..Sun
    2024, 2008, 2020, 2004, 2016, 2000, 2012,  # leap:     Mon..Sun
)

TZIF_HEADER_FMT = '>4sc15s6I'
TZIF_HEADER_SIZE = struct.calcsize(TZIF_HEADER_FMT)
RTZ_HEADER_FMT = '>4sHHqqiHHI'
RTZ_TRANSITION_FMT = '>qii'


class CompileError(ValueError):
    """Fail-closed error raised on invalid TZif input, bounds, or verification mismatch."""


@dataclass(frozen=True)
class Transition:
    utc_sec: int
    old_offset_sec: int
    new_offset_sec: int


@dataclass(frozen=True)
class PosixRuleDate:
    kind: str  # 'J', 'n', 'M'
    val1: int  # day (for J/n) or month (for M)
    val2: int = 0  # week (for M)
    val3: int = 0  # weekday 0=Sun..6=Sat (for M)
    time_sec: int = 7200  # default 02:00:00


@dataclass(frozen=True)
class PosixTz:
    std_offset_sec: int  # UTC offset east of UTC (sign already inverted from POSIX)
    dst_offset_sec: int | None
    start_rule: PosixRuleDate | None
    end_rule: PosixRuleDate | None
    std_unspecified: bool = False
    dst_unspecified: bool = False


@dataclass(frozen=True)
class CompiledZone:
    name: str
    release: str
    from_utc: int
    until_utc: int
    initial_offset_sec: int
    transitions: tuple[Transition, ...]
    payload: bytes
    sha256_hex: str


def validate_ascii_token(value: str, max_len: int, label: str) -> bytes:
    if not value or len(value) > max_len:
        raise CompileError(f'{label} must be 1..{max_len} printable ASCII bytes')
    try:
        raw = value.encode('ascii', errors='strict')
    except UnicodeEncodeError as exc:
        raise CompileError(f'{label} contains non-ASCII character') from exc
    for b in raw:
        if b < 0x21 or b > 0x7E:
            raise CompileError(f'{label} contains invalid byte 0x{b:02x}')
    return raw


def _parse_tz_designation(s: str, pos: int) -> tuple[str, int]:
    if pos >= len(s):
        raise CompileError('unexpected end of POSIX TZ string expecting designation')
    if s[pos] == '<':
        end = s.find('>', pos + 1)
        if end == -1:
            raise CompileError('unterminated quoted designation in POSIX TZ string')
        desig = s[pos + 1:end]
        if len(desig) < 3 or not re.fullmatch(r'[A-Za-z0-9+-]+', desig, re.ASCII):
            raise CompileError(f'invalid quoted designation <{desig}> in POSIX TZ string')
        return desig, end + 1
    m = re.match(r'[A-Za-z]{3,}', s[pos:], re.ASCII)
    if not m:
        raise CompileError(f'invalid designation at offset {pos} in POSIX TZ string')
    return m.group(0), pos + m.end()


def _parse_hms(s: str, pos: int, max_hours: int, allow_sign: bool) -> tuple[int, int]:
    if pos >= len(s):
        raise CompileError('unexpected end of POSIX TZ string expecting time/offset')
    sign = 1
    if s[pos] == '+':
        if not allow_sign:
            raise CompileError('explicit sign not allowed here in POSIX TZ string')
        pos += 1
    elif s[pos] == '-':
        if not allow_sign:
            raise CompileError('negative time not allowed here in POSIX TZ string')
        sign = -1
        pos += 1
    m = re.match(r'(\d{1,3})(?::(\d{1,2})(?::(\d{1,2}))?)?', s[pos:], re.ASCII)
    if not m:
        raise CompileError(f'invalid HMS field at offset {pos} in POSIX TZ string')
    hours = int(m.group(1))
    minutes = int(m.group(2)) if m.group(2) is not None else 0
    seconds = int(m.group(3)) if m.group(3) is not None else 0
    if hours > max_hours or minutes > 59 or seconds > 59:
        raise CompileError(f'HMS field out of range: {m.group(0)}')
    total = sign * (hours * 3600 + minutes * 60 + seconds)
    return total, pos + m.end()


def _parse_rule_date(s: str, pos: int, tzif_version: bytes = b'3') -> tuple[PosixRuleDate, int]:
    if pos >= len(s):
        raise CompileError('missing DST rule date in POSIX TZ string')
    if s[pos] == 'J':
        m = re.match(r'J(\d{1,3})', s[pos:], re.ASCII)
        if not m:
            raise CompileError('invalid Julian rule in POSIX TZ string')
        day = int(m.group(1))
        if day < 1 or day > 365:
            raise CompileError(f'Julian rule J{day} out of range 1..365')
        pos += m.end()
        rule = PosixRuleDate(kind='J', val1=day)
    elif s[pos] == 'M':
        m = re.match(r'M(\d{1,2})\.(\d)\.(\d)', s[pos:], re.ASCII)
        if not m:
            raise CompileError('invalid Mm.w.d rule in POSIX TZ string')
        month, week, dow = int(m.group(1)), int(m.group(2)), int(m.group(3))
        if not (1 <= month <= 12 and 1 <= week <= 5 and 0 <= dow <= 6):
            raise CompileError(f'Mm.w.d rule out of range: {m.group(0)}')
        pos += m.end()
        rule = PosixRuleDate(kind='M', val1=month, val2=week, val3=dow)
    elif '0' <= s[pos] <= '9':
        m = re.match(r'(\d{1,3})', s[pos:], re.ASCII)
        if not m:
            raise CompileError('invalid zero-based Julian rule in POSIX TZ string')
        day = int(m.group(1))
        if day < 0 or day > 365:
            raise CompileError(f'zero-based Julian rule {day} out of range 0..365')
        pos += m.end()
        rule = PosixRuleDate(kind='n', val1=day)
    else:
        raise CompileError(f'unsupported DST rule syntax at offset {pos}: {s[pos:]}')

    time_sec = 7200
    if pos < len(s) and s[pos] == '/':
        pos += 1
        # RFC 8536 §3.3.1: v2 uses unsigned POSIX.1-2017 transition times (0..24:59:59);
        # v3/v4 extends transition times to signed -167..+167 hours.
        if tzif_version == b'2':
            time_sec, pos = _parse_hms(s, pos, max_hours=24, allow_sign=False)
        else:
            time_sec, pos = _parse_hms(s, pos, max_hours=167, allow_sign=True)
    return PosixRuleDate(
        kind=rule.kind,
        val1=rule.val1,
        val2=rule.val2,
        val3=rule.val3,
        time_sec=time_sec,
    ), pos


def parse_posix_tz(footer: str, tzif_version: bytes = b'3') -> PosixTz:
    if not footer:
        raise CompileError('empty POSIX TZ footer')
    if not footer.isascii():
        raise CompileError('POSIX TZ footer contains non-ASCII characters')
    pos = 0
    std_desig, pos = _parse_tz_designation(footer, pos)
    std_posix, pos = _parse_hms(footer, pos, max_hours=24, allow_sign=True)
    std_utoff = -std_posix
    if not (MIN_OFFSET_SEC <= std_utoff <= MAX_OFFSET_SEC):
        raise CompileError(f'POSIX standard offset {std_utoff} out of bounds')
    std_unspec = std_desig == '-00'
    if pos == len(footer):
        return PosixTz(
            std_offset_sec=std_utoff,
            dst_offset_sec=None,
            start_rule=None,
            end_rule=None,
            std_unspecified=std_unspec,
            dst_unspecified=False,
        )

    dst_desig, pos = _parse_tz_designation(footer, pos)
    if pos < len(footer) and footer[pos] != ',':
        dst_posix, pos = _parse_hms(footer, pos, max_hours=24, allow_sign=True)
        dst_utoff = -dst_posix
    else:
        dst_utoff = std_utoff + 3600
    if not (MIN_OFFSET_SEC <= dst_utoff <= MAX_OFFSET_SEC):
        raise CompileError(f'POSIX DST offset {dst_utoff} out of bounds')
    dst_unspec = dst_desig == '-00'

    if pos == len(footer):
        raise CompileError(f'POSIX TZ footer specifies DST without transition rules: {footer!r}')
    if footer[pos] != ',':
        raise CompileError(f'expected "," before DST rules at offset {pos} in {footer!r}')
    pos += 1
    start_rule, pos = _parse_rule_date(footer, pos, tzif_version=tzif_version)
    if pos >= len(footer) or footer[pos] != ',':
        raise CompileError(f'expected "," between start and end DST rules in {footer!r}')
    pos += 1
    end_rule, pos = _parse_rule_date(footer, pos, tzif_version=tzif_version)
    if pos != len(footer):
        raise CompileError(f'trailing characters in POSIX TZ footer: {footer[pos:]!r}')
    return PosixTz(
        std_offset_sec=std_utoff,
        dst_offset_sec=dst_utoff,
        start_rule=start_rule,
        end_rule=end_rule,
        std_unspecified=std_unspec,
        dst_unspecified=dst_unspec,
    )


def _is_leap(year: int) -> bool:
    return (year % 4 == 0 and year % 100 != 0) or (year % 400 == 0)


def _days_in_month(year: int, month: int) -> int:
    if month in (1, 3, 5, 7, 8, 10, 12):
        return 31
    if month in (4, 6, 9, 11):
        return 30
    return 29 if _is_leap(year) else 28


def _days_from_civil(year: int, month: int, day: int) -> int:
    yr = year - 1 if month <= 2 else year
    era = yr // 400
    yoe = yr - era * 400
    mp = month - 3 if month > 2 else month + 9
    doy = (153 * mp + 2) // 5 + day - 1
    doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def _civil_year_from_utc(utc_sec: int) -> int:
    z = utc_sec // 86400
    zz = z + 719468
    era = zz // 146097
    doe = zz - era * 146097
    yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    y = yoe + era * 400
    doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    mp = (5 * doy + 2) // 153
    m = mp + 3 if mp < 10 else mp - 9
    if m <= 2:
        y += 1
    return y


def _rule_local_midnight_sec(year: int, rule: PosixRuleDate) -> int:
    jan1_days = _days_from_civil(year, 1, 1)
    if rule.kind == 'n':
        return (jan1_days + rule.val1) * 86400
    if rule.kind == 'J':
        day_offset = rule.val1 - 1
        if _is_leap(year) and rule.val1 >= 60:
            day_offset += 1
        return (jan1_days + day_offset) * 86400
    # rule.kind == 'M'
    first_days = _days_from_civil(year, rule.val1, 1)
    first_dow = (first_days + 4) % 7  # 1970-01-01 was Thursday (4)
    delta = (rule.val3 - first_dow) % 7
    day = 1 + delta + (rule.val2 - 1) * 7
    dim = _days_in_month(year, rule.val1)
    if rule.val2 == 5 and day > dim:
        day -= 7
    if day < 1 or day > dim:
        raise CompileError(f'computed invalid day {day} for year={year} rule={rule}')
    return (_days_from_civil(year, rule.val1, day)) * 86400


def _merge_intervals(intervals: list[tuple[int, int]]) -> list[tuple[int, int]]:
    non_empty = sorted((lo, hi) for lo, hi in intervals if lo < hi)
    if not non_empty:
        return []
    merged: list[tuple[int, int]] = [non_empty[0]]
    for lo, hi in non_empty[1:]:
        prev_lo, prev_hi = merged[-1]
        if lo <= prev_hi:
            if hi > prev_hi:
                merged[-1] = (prev_lo, hi)
        else:
            merged.append((lo, hi))
    return merged


def _classify_posix_hemisphere(tz: PosixTz) -> str:
    """Classify a rule-bearing PosixTz as 'north' or 'south' over all 14 Gregorian year shapes.

    Horizon-independent: fails closed on rules that cross between start < end and
    end <= start across calendar years.
    """
    assert tz.dst_offset_sec is not None and tz.start_rule is not None and tz.end_rule is not None
    has_north = False
    has_south = False
    for y in _CANONICAL_GREGORIAN_YEARS:
        start_utc = _rule_local_midnight_sec(y, tz.start_rule) + tz.start_rule.time_sec - tz.std_offset_sec
        end_utc = _rule_local_midnight_sec(y, tz.end_rule) + tz.end_rule.time_sec - tz.dst_offset_sec
        if start_utc < end_utc:
            has_north = True
        else:
            has_south = True
    if has_north and has_south:
        raise CompileError('ambiguous POSIX TZ rule crosses start/end ordering across calendar years')
    return 'north' if has_north else 'south'


def _expand_posix_schedule(
    tz: PosixTz, start_year: int, end_year: int
) -> tuple[int, int, int, int, list[tuple[int, int]]]:
    """Return (baseline_off, baseline_isdst, interval_off, interval_isdst, merged_disjoint_intervals)."""
    if tz.dst_offset_sec is None or tz.start_rule is None or tz.end_rule is None:
        return tz.std_offset_sec, 0, tz.std_offset_sec, 0, []
    hemisphere = _classify_posix_hemisphere(tz)
    raw_intervals: list[tuple[int, int]] = []
    for y in range(start_year, end_year + 1):
        start_utc = _rule_local_midnight_sec(y, tz.start_rule) + tz.start_rule.time_sec - tz.std_offset_sec
        end_utc = _rule_local_midnight_sec(y, tz.end_rule) + tz.end_rule.time_sec - tz.dst_offset_sec
        if hemisphere == 'north':
            raw_intervals.append((start_utc, end_utc))
        else:
            raw_intervals.append((end_utc, start_utc))
    merged = _merge_intervals(raw_intervals)
    if hemisphere == 'north':
        return tz.std_offset_sec, 0, tz.dst_offset_sec, 1, merged
    return tz.dst_offset_sec, 1, tz.std_offset_sec, 0, merged


def _state_from_posix_schedule(
    schedule: tuple[int, int, int, int, list[tuple[int, int]]], t_utc: int
) -> tuple[int, int]:
    baseline_off, baseline_isdst, interval_off, interval_isdst, intervals = schedule
    if not intervals:
        return baseline_off, baseline_isdst
    lo_idx, hi_idx = 0, len(intervals) - 1
    while lo_idx <= hi_idx:
        mid = (lo_idx + hi_idx) >> 1
        iv_lo, iv_hi = intervals[mid]
        if t_utc < iv_lo:
            hi_idx = mid - 1
        elif t_utc >= iv_hi:
            lo_idx = mid + 1
        else:
            return interval_off, interval_isdst
    return baseline_off, baseline_isdst


def _offset_from_posix_schedule(
    schedule: tuple[int, int, int, int, list[tuple[int, int]]], t_utc: int
) -> int:
    return _state_from_posix_schedule(schedule, t_utc)[0]


def _events_from_posix_schedule(
    schedule: tuple[int, int, int, int, list[tuple[int, int]]]
) -> list[tuple[int, int]]:
    baseline_off, _, interval_off, _, intervals = schedule
    if baseline_off == interval_off:
        return []
    events: list[tuple[int, int]] = []
    for iv_lo, iv_hi in intervals:
        events.append((iv_lo, interval_off))
        events.append((iv_hi, baseline_off))
    return events


def expand_posix_rules(tz: PosixTz, start_year: int, end_year: int) -> list[tuple[int, int]]:
    return _events_from_posix_schedule(_expand_posix_schedule(tz, start_year, end_year))


@dataclass(frozen=True)
class ParsedTzif:
    version: bytes
    initial_offset_sec: int
    initial_isdst: int
    initial_unspecified: bool
    explicit: tuple[tuple[int, int, int, bool], ...]  # (utc_sec, utoff, isdst, is_unspecified_minus00)
    posix_footer: PosixTz | None


def _posix_state_at(tz: PosixTz, t_utc: int) -> tuple[int, int]:
    if tz.dst_offset_sec is None or tz.start_rule is None or tz.end_rule is None:
        return tz.std_offset_sec, 0
    y = _civil_year_from_utc(t_utc)
    if y < MIN_POSIX_RULE_YEAR or y > MAX_POSIX_RULE_YEAR:
        raise CompileError(f'timestamp year {y} outside POSIX rule evaluation range')
    return _state_from_posix_schedule(_expand_posix_schedule(tz, y - 2, y + 2), t_utc)


def _posix_offset_at(tz: PosixTz, t_utc: int) -> int:
    return _posix_state_at(tz, t_utc)[0]


def _validate_posix_year_bounds(start_year: int, end_year: int) -> None:
    if start_year < MIN_POSIX_RULE_YEAR or end_year > MAX_POSIX_RULE_YEAR:
        raise CompileError(f'horizon years {start_year}..{end_year} outside POSIX rule range')
    span_years = end_year - start_year + 1
    if span_years > MAX_POSIX_EXPANSION_YEARS:
        raise CompileError(
            f'POSIX rule horizon span ({span_years} years) exceeds limit {MAX_POSIX_EXPANSION_YEARS}'
        )


def parse_tzif_v2plus(raw: bytes) -> ParsedTzif:
    """Parse RFC 8536 / RFC 9636 TZif v2/v3/v4 bytes with full structural validation."""
    if len(raw) < TZIF_HEADER_SIZE:
        raise CompileError('TZif input truncated before v1 header')
    magic, ver, _, isut1, isstd1, leap1, time1, type1, char1 = struct.unpack_from(TZIF_HEADER_FMT, raw, 0)
    if magic != b'TZif':
        raise CompileError('invalid TZif magic')
    if ver not in (b'2', b'3', b'4'):
        raise CompileError(f'unsupported TZif version {ver!r}; v2/v3/v4 required')

    v1_body_len = time1 * 4 + time1 + type1 * 6 + char1 + leap1 * 8 + isstd1 + isut1
    off2 = TZIF_HEADER_SIZE + v1_body_len
    if off2 + TZIF_HEADER_SIZE > len(raw):
        raise CompileError('TZif input truncated before v2+ header')

    magic2, ver2, _, isut2, isstd2, leap2, time2, type2, char2 = struct.unpack_from(TZIF_HEADER_FMT, raw, off2)
    if magic2 != b'TZif' or ver2 != ver:
        raise CompileError('mismatched v2+ TZif header')
    if leap2 != 0:
        raise CompileError(
            f'leap-second TZif files (leapcnt={leap2}) are not supported; supply POSIX (non-right) TZif input'
        )
    if type2 < 1:
        raise CompileError('TZif v2+ block has zero local time types')
    if char2 < 1:
        raise CompileError('TZif v2+ block has zero designation bytes')
    if isstd2 not in (0, type2):
        raise CompileError(f'TZif v2+ isstdcnt={isstd2} must be 0 or typecnt ({type2})')
    if isut2 not in (0, type2):
        raise CompileError(f'TZif v2+ isutcnt={isut2} must be 0 or typecnt ({type2})')

    pos = off2 + TZIF_HEADER_SIZE
    need = time2 * 8 + time2 + type2 * 6 + char2 + leap2 * 12 + isstd2 + isut2
    if pos + need > len(raw):
        raise CompileError('TZif v2+ data block truncated')

    tr_times = list(struct.unpack_from(f'>{time2}q', raw, pos)) if time2 else []
    pos += time2 * 8
    tr_type_idx = list(raw[pos:pos + time2])
    pos += time2

    raw_types: list[tuple[int, int, int]] = []
    for i in range(type2):
        utoff, isdst, desigidx = struct.unpack_from('>iBB', raw, pos)
        pos += 6
        if not (MIN_OFFSET_SEC <= utoff <= MAX_OFFSET_SEC):
            raise CompileError(f'TZif local time offset {utoff} out of bounds')
        if isdst not in (0, 1):
            raise CompileError(f'TZif local time type[{i}] invalid isdst={isdst}')
        if desigidx >= char2:
            raise CompileError(f'TZif local time type[{i}] desigidx={desigidx} >= charcnt ({char2})')
        raw_types.append((utoff, isdst, desigidx))

    desig_block = raw[pos:pos + char2]
    pos += char2
    if desig_block[-1] != 0:
        raise CompileError('TZif v2+ designation block is not NUL-terminated')

    utoffs: list[int] = []
    isdsts: list[int] = []
    unspec_flags: list[bool] = []
    for utoff, isdst, desigidx in raw_types:
        nul = desig_block.find(b'\x00', desigidx)
        if nul == -1:
            raise CompileError('TZif designation string missing NUL terminator')
        try:
            desig_str = desig_block[desigidx:nul].decode('ascii', errors='strict')
        except UnicodeDecodeError as exc:
            raise CompileError('TZif designation string contains non-ASCII bytes') from exc
        utoffs.append(utoff)
        isdsts.append(isdst)
        unspec_flags.append(desig_str == '-00')

    isstd_bytes = raw[pos:pos + isstd2]
    pos += isstd2
    isut_bytes = raw[pos:pos + isut2]
    pos += isut2
    for b in isstd_bytes:
        if b not in (0, 1):
            raise CompileError(f'TZif invalid isstd indicator byte {b}')
    for b in isut_bytes:
        if b not in (0, 1):
            raise CompileError(f'TZif invalid isut indicator byte {b}')
    if isut2 > 0:
        for i in range(type2):
            std_flag = isstd_bytes[i] if isstd2 > 0 else 0
            if isut_bytes[i] == 1 and std_flag == 0:
                raise CompileError(f'TZif type[{i}] has isut=1 with isstd=0 (RFC 8536 violation)')

    footer_raw = raw[pos:]
    if len(footer_raw) < 2 or footer_raw[:1] != b'\n' or footer_raw[-1:] != b'\n':
        raise CompileError('TZif v2+ footer missing framing newlines')
    footer_inner = footer_raw[1:-1]
    if b'\n' in footer_inner or b'\r' in footer_inner:
        raise CompileError('TZif v2+ footer contains embedded line break')
    try:
        footer_text = footer_inner.decode('ascii', errors='strict')
    except UnicodeDecodeError as exc:
        raise CompileError('TZif v2+ footer contains non-ASCII bytes') from exc
    posix_tz = parse_posix_tz(footer_text, tzif_version=ver) if footer_text else None

    explicit: list[tuple[int, int, int, bool]] = []
    for i in range(time2):
        idx = tr_type_idx[i]
        if idx >= type2:
            raise CompileError(f'TZif transition type index {idx} out of range (typecnt={type2})')
        t_sec = tr_times[i]
        if i > 0 and t_sec <= tr_times[i - 1]:
            raise CompileError('TZif transition timestamps are not strictly ascending')
        explicit.append((t_sec, utoffs[idx], isdsts[idx], unspec_flags[idx]))

    return ParsedTzif(
        version=ver,
        initial_offset_sec=utoffs[0],
        initial_isdst=isdsts[0],
        initial_unspecified=unspec_flags[0],
        explicit=tuple(explicit),
        posix_footer=posix_tz,
    )


def encode_rtz1(
    name: str,
    release: str,
    from_utc: int,
    until_utc: int,
    initial_offset_sec: int,
    transitions: list[Transition],
) -> bytes:
    name_bytes = validate_ascii_token(name, MAX_ZONE_NAME_LEN, 'zone name')
    rel_bytes = validate_ascii_token(release, MAX_RELEASE_LEN, 'release')
    if from_utc < MIN_HORIZON_UTC or until_utc > MAX_HORIZON_UTC or from_utc >= until_utc:
        raise CompileError('invalid horizon [from_utc, until_utc)')
    if not (MIN_OFFSET_SEC <= initial_offset_sec <= MAX_OFFSET_SEC):
        raise CompileError(f'initial_offset_sec {initial_offset_sec} out of bounds')
    if len(transitions) > 0xFFFFFFFF:
        raise CompileError('transition count exceeds RTZ1 u32 limit')

    expected_old = initial_offset_sec
    for i, tr in enumerate(transitions):
        if tr.utc_sec < from_utc or tr.utc_sec >= until_utc:
            raise CompileError(f'transition {tr.utc_sec} outside [{from_utc}, {until_utc})')
        if not (MIN_OFFSET_SEC <= tr.old_offset_sec <= MAX_OFFSET_SEC) or not (
            MIN_OFFSET_SEC <= tr.new_offset_sec <= MAX_OFFSET_SEC
        ):
            raise CompileError('transition offset out of bounds')
        if tr.old_offset_sec != expected_old:
            raise CompileError('discontinuous transition offset chain')
        if tr.old_offset_sec == tr.new_offset_sec:
            raise CompileError('zero-delta transition')
        if i > 0 and tr.utc_sec <= transitions[i - 1].utc_sec:
            raise CompileError('transitions must be strictly sorted')
        expected_old = tr.new_offset_sec

    parts = [
        struct.pack(
            RTZ_HEADER_FMT,
            RTZ_MAGIC,
            RTZ_VERSION,
            RTZ_FLAGS,
            from_utc,
            until_utc,
            initial_offset_sec,
            len(name_bytes),
            len(rel_bytes),
            len(transitions),
        ),
        name_bytes,
        rel_bytes,
    ]
    for tr in transitions:
        parts.append(struct.pack(RTZ_TRANSITION_FMT, tr.utc_sec, tr.old_offset_sec, tr.new_offset_sec))
    return b''.join(parts)


def offset_at_compiled(compiled: CompiledZone, t_utc: int) -> int:
    if t_utc < compiled.from_utc or t_utc >= compiled.until_utc:
        raise CompileError(f'timestamp {t_utc} outside [{compiled.from_utc}, {compiled.until_utc})')
    trs = compiled.transitions
    if not trs or t_utc < trs[0].utc_sec:
        return compiled.initial_offset_sec
    lo, hi = 0, len(trs) - 1
    while lo < hi:
        mid = lo + ((hi - lo + 1) >> 1)
        if trs[mid].utc_sec <= t_utc:
            lo = mid
        else:
            hi = mid - 1
    return trs[lo].new_offset_sec


def verify_against_zoneinfo(tzif_path: Path, compiled: CompiledZone) -> None:
    try:
        with tzif_path.open('rb') as handle:
            zi = zoneinfo.ZoneInfo.from_file(handle, key=compiled.name)
    except (ValueError, KeyError, OSError) as exc:
        raise CompileError(f'zoneinfo failed to load TZif file {tzif_path}: {exc}') from exc

    def zi_offset(utc_sec: int) -> int:
        try:
            dt = datetime.fromtimestamp(utc_sec, tz=timezone.utc).astimezone(zi)
            off = dt.utcoffset()
        except (ValueError, OverflowError, OSError) as exc:
            raise CompileError(
                f'timestamp {utc_sec} outside Python datetime/zoneinfo verification range: {exc}'
            ) from exc
        if off is None:
            raise CompileError(f'zoneinfo returned None utcoffset at {utc_sec}')
        return int(off.total_seconds())

    def check_instant(utc_sec: int, expected_off: int, label: str) -> None:
        got = zi_offset(utc_sec)
        if got != expected_off:
            raise CompileError(
                f'zoneinfo mismatch at {label} (utc={utc_sec}): compiled={expected_off}s zoneinfo={got}s'
            )

    check_instant(compiled.from_utc, offset_at_compiled(compiled, compiled.from_utc), 'from_utc')
    check_instant(
        compiled.until_utc - 1,
        offset_at_compiled(compiled, compiled.until_utc - 1),
        'until_utc-1',
    )

    prev_anchor = compiled.from_utc
    for idx, tr in enumerate(compiled.transitions):
        # Always verify both t - 1 and t of every emitted transition.
        check_instant(tr.utc_sec - 1, tr.old_offset_sec, f'transition[{idx}]-1')
        check_instant(tr.utc_sec, tr.new_offset_sec, f'transition[{idx}]')
        if tr.utc_sec - prev_anchor > 2:
            mid = prev_anchor + (tr.utc_sec - prev_anchor) // 2
            check_instant(mid, offset_at_compiled(compiled, mid), f'midpoint[{idx}]')
        prev_anchor = tr.utc_sec

    if compiled.until_utc - 1 - prev_anchor > 2:
        mid = prev_anchor + (compiled.until_utc - 1 - prev_anchor) // 2
        check_instant(mid, offset_at_compiled(compiled, mid), 'tail-midpoint')


def compile_tzif_bytes(
    raw: bytes,
    zone_name: str,
    release: str,
    from_utc: int,
    until_utc: int,
) -> CompiledZone:
    if from_utc < MIN_HORIZON_UTC or until_utc > MAX_HORIZON_UTC or from_utc >= until_utc:
        raise CompileError('invalid horizon [from_utc, until_utc)')

    parsed = parse_tzif_v2plus(raw)
    explicit = parsed.explicit
    posix_tz = parsed.posix_footer

    # Validate footer consistency and unspecified-region coverage fail-closed.
    if explicit:
        last_explicit_utc, last_explicit_off, last_explicit_isdst, last_explicit_unspec = explicit[-1]
        if posix_tz is None:
            if until_utc > last_explicit_utc:
                raise CompileError(
                    'TZif has an empty footer; requested horizon extends past last explicit transition'
                )
        else:
            footer_off, footer_isdst = _posix_state_at(posix_tz, last_explicit_utc)
            if footer_off != last_explicit_off or footer_isdst != last_explicit_isdst:
                raise CompileError(
                    f'TZif footer state (offset={footer_off}s, isdst={footer_isdst}) contradicts '
                    f'last explicit transition (offset={last_explicit_off}s, isdst={last_explicit_isdst}) '
                    f'at utc={last_explicit_utc}'
                )
        if last_explicit_unspec and until_utc > last_explicit_utc:
            raise CompileError('requested horizon extends into unspecified local time (-00)')
        if posix_tz is not None and (posix_tz.std_unspecified or posix_tz.dst_unspecified) and until_utc > last_explicit_utc:
            raise CompileError('requested horizon extends into unspecified POSIX footer local time (-00)')
    else:
        if parsed.initial_unspecified:
            raise CompileError('TZif local time type 0 is unspecified (-00)')
        if posix_tz is not None and (posix_tz.std_unspecified or posix_tz.dst_unspecified):
            raise CompileError('TZif POSIX footer specifies unspecified local time (-00)')
        if posix_tz is not None and posix_tz.start_rule is None:
            if posix_tz.std_offset_sec != parsed.initial_offset_sec or parsed.initial_isdst != 0:
                raise CompileError(
                    f'TZif fixed footer (offset={posix_tz.std_offset_sec}s, isdst=0) contradicts '
                    f'type 0 (offset={parsed.initial_offset_sec}s, isdst={parsed.initial_isdst})'
                )

    has_posix_rules = (
        posix_tz is not None and posix_tz.start_rule is not None and posix_tz.end_rule is not None
    )

    # Determine initial_offset_sec and transitions strictly bounded to [from_utc, until_utc).
    if not explicit:
        if has_posix_rules:
            assert posix_tz is not None
            from_year = _civil_year_from_utc(from_utc)
            until_year = _civil_year_from_utc(until_utc - 1)
            _validate_posix_year_bounds(from_year, until_year)
            sched = _expand_posix_schedule(posix_tz, from_year - 2, until_year + 2)
            footer_events = _events_from_posix_schedule(sched)
            cur_off = _offset_from_posix_schedule(sched, from_utc - 1)
            initial_offset_sec = cur_off
            emitted: list[Transition] = []
            for t_sec, new_off in footer_events:
                if t_sec < from_utc:
                    continue
                if t_sec >= until_utc:
                    break
                if new_off != cur_off:
                    emitted.append(Transition(utc_sec=t_sec, old_offset_sec=cur_off, new_offset_sec=new_off))
                    cur_off = new_off
        else:
            initial_offset_sec = parsed.initial_offset_sec
            emitted = []
    else:
        last_explicit_utc = explicit[-1][0]
        if from_utc > last_explicit_utc:
            # Horizon lies strictly past the explicit TZif table: expand ONLY the requested horizon years.
            assert posix_tz is not None
            if has_posix_rules:
                from_year = _civil_year_from_utc(from_utc)
                until_year = _civil_year_from_utc(until_utc - 1)
                _validate_posix_year_bounds(from_year, until_year)
                sched = _expand_posix_schedule(posix_tz, from_year - 2, until_year + 2)
                footer_events = _events_from_posix_schedule(sched)
                cur_off = _offset_from_posix_schedule(sched, from_utc - 1)
                initial_offset_sec = cur_off
                emitted = []
                for t_sec, new_off in footer_events:
                    if t_sec <= last_explicit_utc or t_sec < from_utc:
                        continue
                    if t_sec >= until_utc:
                        break
                    if new_off != cur_off:
                        emitted.append(Transition(utc_sec=t_sec, old_offset_sec=cur_off, new_offset_sec=new_off))
                        cur_off = new_off
            else:
                initial_offset_sec = explicit[-1][1]
                emitted = []
        else:
            # Walk explicit transitions up to until_utc, rejecting unspecified (-00) segments in horizon.
            cur_off = parsed.initial_offset_sec
            cur_unspec = parsed.initial_unspecified
            for t_sec, new_off, _, new_unspec in explicit:
                if t_sec < from_utc:
                    cur_off = new_off
                    cur_unspec = new_unspec
                else:
                    break
            at_from_tr = next(((t, off, uns) for t, off, _, uns in explicit if t == from_utc), None)
            if cur_unspec:
                if at_from_tr is None or at_from_tr[2]:
                    raise CompileError('requested horizon begins in unspecified local time (-00)')
                # Horizon starts right where unspecified (-00) time ends: initialize directly from
                # the first specified offset without fabricating a transition from an unspecified offset.
                cur_off = at_from_tr[1]

            initial_offset_sec = cur_off
            emitted = []
            for t_sec, new_off, _, new_unspec in explicit:
                if t_sec < from_utc:
                    continue
                if t_sec >= until_utc:
                    break
                if new_unspec:
                    raise CompileError(f'requested horizon enters unspecified local time (-00) at utc={t_sec}')
                if new_off != cur_off:
                    emitted.append(Transition(utc_sec=t_sec, old_offset_sec=cur_off, new_offset_sec=new_off))
                    cur_off = new_off

            if has_posix_rules and until_utc > last_explicit_utc:
                assert posix_tz is not None
                exp_start_year = _civil_year_from_utc(last_explicit_utc)
                until_year = _civil_year_from_utc(until_utc - 1)
                _validate_posix_year_bounds(exp_start_year, until_year)
                footer_events = expand_posix_rules(posix_tz, exp_start_year - 2, until_year + 2)
                for t_sec, new_off in footer_events:
                    if t_sec <= last_explicit_utc or t_sec < from_utc:
                        continue
                    if t_sec >= until_utc:
                        break
                    if new_off != cur_off:
                        emitted.append(Transition(utc_sec=t_sec, old_offset_sec=cur_off, new_offset_sec=new_off))
                        cur_off = new_off

    payload = encode_rtz1(zone_name, release, from_utc, until_utc, initial_offset_sec, emitted)
    digest_hex = hashlib.sha256(payload).hexdigest()
    return CompiledZone(
        name=zone_name,
        release=release,
        from_utc=from_utc,
        until_utc=until_utc,
        initial_offset_sec=initial_offset_sec,
        transitions=tuple(emitted),
        payload=payload,
        sha256_hex=digest_hex,
    )


def build_arg_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description='Compile an RFC 8536 TZif v2/v3/v4 file into a canonical RTZ1 ZoneTable.'
    )
    p.add_argument('--tzif', required=True, type=Path, help='Path to input RFC 8536 TZif file')
    p.add_argument('--zone', required=True, help='Zone identifier stored in the RTZ1 header')
    p.add_argument('--release', required=True, help='IANA tzdb edition identifier (e.g. 2026a)')
    p.add_argument('--from-utc', required=True, type=int, help='Inclusive UTC lower bound (seconds)')
    p.add_argument('--until-utc', required=True, type=int, help='Exclusive UTC upper bound (seconds)')
    p.add_argument('--out', required=True, type=Path, help='Output path for canonical RTZ1 binary')
    p.add_argument(
        '--verify-zoneinfo',
        action='store_true',
        help='Cross-check boundaries and every transition (t-1 and t) against zoneinfo.ZoneInfo',
    )
    p.add_argument('--digest-out', type=Path, default=None, help='Optional file path for SHA-256 hex digest')
    p.add_argument('--json-summary', action='store_true', help='Print JSON summary to stdout')
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_arg_parser().parse_args(argv)
    try:
        if not args.tzif.is_file():
            raise CompileError(f'TZif input file does not exist: {args.tzif}')
        raw = args.tzif.read_bytes()
        compiled = compile_tzif_bytes(raw, args.zone, args.release, args.from_utc, args.until_utc)
        if args.verify_zoneinfo:
            verify_against_zoneinfo(args.tzif, compiled)
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_bytes(compiled.payload)
        if args.digest_out is not None:
            args.digest_out.parent.mkdir(parents=True, exist_ok=True)
            args.digest_out.write_bytes((compiled.sha256_hex + '\n').encode('ascii'))
        if args.json_summary:
            print(
                json.dumps(
                    {
                        'zone': compiled.name,
                        'release': compiled.release,
                        'from_utc': compiled.from_utc,
                        'until_utc': compiled.until_utc,
                        'initial_offset_sec': compiled.initial_offset_sec,
                        'transition_count': len(compiled.transitions),
                        'byte_length': len(compiled.payload),
                        'sha256': compiled.sha256_hex,
                        'verified_zoneinfo': bool(args.verify_zoneinfo),
                    },
                    indent=2,
                )
            )
        else:
            print(compiled.sha256_hex)
        return 0
    except (CompileError, OSError, UnicodeError) as exc:
        print(f'[compile_zone] ERROR: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
