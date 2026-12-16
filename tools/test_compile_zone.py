#!/usr/bin/env python3
"""Unit tests for tools/compile_zone.py (self-contained fixtures + system TZif when present)."""

from __future__ import annotations

from datetime import datetime, timezone
import hashlib
import io
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
import zoneinfo

TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import compile_zone as cz  # noqa: E402


def build_synthetic_tzif(
    version: bytes,
    transitions: list[tuple[int, int]],
    types: list[tuple[int, int, str]],
    footer: str,
) -> bytes:
    """Construct a valid minimal RFC 8536 TZif v2/v3 file in memory."""
    assert version in (b'2', b'3', b'4')
    desig_bytes = bytearray()
    desig_offsets: list[int] = []
    for _, _, abbr in types:
        desig_offsets.append(len(desig_bytes))
        desig_bytes.extend(abbr.encode('ascii') + b'\x00')

    # Empty v1 32-bit block with 1 type, full v2+ 64-bit block.
    v1_hdr = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', version, b'\x00' * 15, 0, 0, 0, 0, len(types), len(desig_bytes))
    v1_types = b''.join(struct.pack('>iBB', u, d, o) for (u, d, _), o in zip(types, desig_offsets))
    v1_block = v1_hdr + v1_types + bytes(desig_bytes)

    v2_hdr = struct.pack(
        cz.TZIF_HEADER_FMT,
        b'TZif',
        version,
        b'\x00' * 15,
        0,
        0,
        0,
        len(transitions),
        len(types),
        len(desig_bytes),
    )
    v2_times = b''.join(struct.pack('>q', t) for t, _ in transitions)
    v2_idx = bytes(idx for _, idx in transitions)
    v2_types = b''.join(struct.pack('>iBB', u, d, o) for (u, d, _), o in zip(types, desig_offsets))
    footer_bytes = b'\n' + footer.encode('ascii') + b'\n'
    return v1_block + v2_hdr + v2_times + v2_idx + v2_types + bytes(desig_bytes) + footer_bytes


def utc_ts(year: int, month: int, day: int, hour: int = 0, minute: int = 0, second: int = 0) -> int:
    return int(datetime(year, month, day, hour, minute, second, tzinfo=timezone.utc).timestamp())


class TestCompileZoneSynthetic(unittest.TestCase):
    def test_synthetic_europe_rome_2026_and_zoneinfo_verify(self) -> None:
        t_spring = utc_ts(2026, 3, 29, 1, 0, 0)
        t_fall = utc_ts(2026, 10, 25, 1, 0, 0)
        tzif = build_synthetic_tzif(
            b'2',
            transitions=[(t_spring, 1), (t_fall, 0)],
            types=[(3600, 0, 'CET'), (7200, 1, 'CEST')],
            footer='CET-1CEST,M3.5.0,M10.5.0/3',
        )
        from_utc = utc_ts(2026, 1, 1)
        until_utc = utc_ts(2028, 1, 1)  # spans beyond explicit transitions into POSIX footer 2027!
        compiled = cz.compile_tzif_bytes(tzif, 'Europe/Rome', '2026a', from_utc, until_utc)
        self.assertEqual(compiled.initial_offset_sec, 3600)
        self.assertEqual(len(compiled.transitions), 4)
        self.assertEqual(compiled.transitions[0], cz.Transition(t_spring, 3600, 7200))
        self.assertEqual(compiled.transitions[1], cz.Transition(t_fall, 7200, 3600))
        # 2027 footer expansion: last Sun March = 2027-03-28 01:00Z, last Sun Oct = 2027-10-31 01:00Z
        self.assertEqual(compiled.transitions[2], cz.Transition(utc_ts(2027, 3, 28, 1, 0, 0), 3600, 7200))
        self.assertEqual(compiled.transitions[3], cz.Transition(utc_ts(2027, 10, 31, 1, 0, 0), 7200, 3600))
        self.assertEqual(compiled.sha256_hex, hashlib.sha256(compiled.payload).hexdigest())

        with tempfile.TemporaryDirectory() as tmp:
            tz_path = Path(tmp) / 'Rome.tzif'
            out_path = Path(tmp) / 'rome.rtz1'
            dig_path = Path(tmp) / 'rome.sha256'
            tz_path.write_bytes(tzif)
            rc = cz.main([
                '--tzif', str(tz_path),
                '--zone', 'Europe/Rome',
                '--release', '2026a',
                '--from-utc', str(from_utc),
                '--until-utc', str(until_utc),
                '--out', str(out_path),
                '--digest-out', str(dig_path),
                '--verify-zoneinfo',
                '--json-summary',
            ])
            self.assertEqual(rc, 0)
            self.assertEqual(out_path.read_bytes(), compiled.payload)
            self.assertEqual(dig_path.read_text(encoding='utf-8').strip(), compiled.sha256_hex)

    def test_synthetic_southern_hemisphere_lord_howe_30min(self) -> None:
        # Footer-only TZif v2 for Australia/Lord_Howe (30-min DST, Southern Hemisphere)
        tzif = build_synthetic_tzif(
            b'2',
            transitions=[],
            types=[(37800, 0, '+1030'), (39600, 1, '+11')],
            footer='<+1030>-10:30<+11>-11,M10.1.0,M4.1.0',
        )
        from_utc = utc_ts(2026, 1, 1)
        until_utc = utc_ts(2027, 1, 1)
        compiled = cz.compile_tzif_bytes(tzif, 'Australia/Lord_Howe', '2026a', from_utc, until_utc)
        # Jan 1 2026 is summer (+11:00 = 39600) -> Apr 5 2026 02:00 LHDT (= Apr 4 15:00Z) -> +10:30 (37800)
        # -> Oct 4 2026 02:00 LHST (= Oct 3 15:30Z) -> +11:00 (39600)
        self.assertEqual(compiled.initial_offset_sec, 39600)
        self.assertEqual(len(compiled.transitions), 2)
        self.assertEqual(compiled.transitions[0], cz.Transition(utc_ts(2026, 4, 4, 15, 0, 0), 39600, 37800))
        self.assertEqual(compiled.transitions[1], cz.Transition(utc_ts(2026, 10, 3, 15, 30, 0), 37800, 39600))
        with tempfile.TemporaryDirectory() as tmp:
            tz_path = Path(tmp) / 'LordHowe.tzif'
            tz_path.write_bytes(tzif)
            cz.verify_against_zoneinfo(tz_path, compiled)

    def test_synthetic_negative_dst_and_permanent_dst_v3(self) -> None:
        # Negative DST (Europe/Dublin style): IST (+1) standard, GMT (0) "DST"
        dublin = build_synthetic_tzif(
            b'2',
            transitions=[],
            types=[(3600, 0, 'IST'), (0, 1, 'GMT')],
            footer='IST-1GMT0,M10.5.0,M3.5.0/1',
        )
        c_dub = cz.compile_tzif_bytes(dublin, 'Europe/Dublin', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        self.assertEqual(c_dub.initial_offset_sec, 0)
        self.assertEqual(len(c_dub.transitions), 2)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'Dublin.tzif'
            p.write_bytes(dublin)
            cz.verify_against_zoneinfo(p, c_dub)

        # Permanent DST TZif v3 rule (0/0,J365/25) -> zero emitted transitions, constant +7200
        perm = build_synthetic_tzif(
            b'3',
            transitions=[],
            types=[(3600, 0, '+01'), (7200, 1, '+02')],
            footer='<+01>-1<+02>,0/0,J365/25',
        )
        c_perm = cz.compile_tzif_bytes(perm, 'Test/PermDST', '2026a', utc_ts(2026, 1, 1), utc_ts(2029, 1, 1))
        self.assertEqual(c_perm.initial_offset_sec, 7200)
        self.assertEqual(len(c_perm.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'Perm.tzif'
            p.write_bytes(perm)
            cz.verify_against_zoneinfo(p, c_perm)

    def test_synthetic_zero_delta_coalescing_and_negative_epoch(self) -> None:
        t_neg = utc_ts(1965, 6, 1, 0, 0, 0)
        t_noop = utc_ts(1968, 1, 1, 0, 0, 0)
        t_pos = utc_ts(1972, 3, 26, 1, 0, 0)
        tzif = build_synthetic_tzif(
            b'2',
            transitions=[(t_neg, 1), (t_noop, 2), (t_pos, 0)],
            types=[(0, 0, 'GMT'), (3600, 1, 'BST'), (3600, 0, 'CET')],
            footer='GMT0',
        )
        compiled = cz.compile_tzif_bytes(tzif, 'Test/NegEpoch', '1975a', utc_ts(1960, 1, 1), utc_ts(1975, 1, 1))
        self.assertEqual(compiled.initial_offset_sec, 0)
        # Zero-delta transition at t_noop (+3600 -> +3600) must be coalesced out.
        self.assertEqual(
            compiled.transitions,
            (
                cz.Transition(t_neg, 0, 3600),
                cz.Transition(t_pos, 3600, 0),
            ),
        )
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'Neg.tzif'
            p.write_bytes(tzif)
            cz.verify_against_zoneinfo(p, compiled)

    def test_transition_exactly_at_from_utc_and_until_utc(self) -> None:
        t1 = utc_ts(2026, 3, 29, 1, 0, 0)
        t2 = utc_ts(2026, 10, 25, 1, 0, 0)
        tzif = build_synthetic_tzif(
            b'2',
            transitions=[(t1, 1), (t2, 0)],
            types=[(3600, 0, 'CET'), (7200, 1, 'CEST')],
            footer='CET-1CEST,M3.5.0,M10.5.0/3',
        )
        # [t1, t2): t1 is INCLUDED (initial_offset_sec = 3600, tr[0] at t1 -> 7200); t2 is EXCLUDED!
        compiled = cz.compile_tzif_bytes(tzif, 'Europe/Rome', '2026a', t1, t2)
        self.assertEqual(compiled.initial_offset_sec, 3600)
        self.assertEqual(compiled.transitions, (cz.Transition(t1, 3600, 7200),))
        self.assertEqual(cz.offset_at_compiled(compiled, t1), 7200)
        self.assertEqual(cz.offset_at_compiled(compiled, t2 - 1), 7200)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'Bound.tzif'
            p.write_bytes(tzif)
            cz.verify_against_zoneinfo(p, compiled)

    def test_fail_closed_invalid_inputs(self) -> None:
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(b'BAD!')
        # v1-only TZif must be rejected
        v1_only = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'\x00', b'\x00' * 15, 0, 0, 0, 0, 1, 4) + b'\x00' * 10
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1_only)
        # Inverted horizon rejected
        tzif = build_synthetic_tzif(b'2', [], [(0, 0, 'UTC')], 'UTC0')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, 'UTC', '2026a', 100, 100)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, 'UTC', '2026a', 200, 100)
        # Invalid zone/release tokens rejected
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, '', '2026a', 0, 100)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, 'Europe Rome', '2026a', 0, 100)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, 'UTC', '', 0, 100)

    def test_reject_leap_second_and_structural_violations(self) -> None:
        # 1. Leap-second TZif (leapcnt = 1) must be rejected fail-closed.
        v1 = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 0, 0, 0, 1, 4)
        v1 += struct.pack('>iBB', 0, 0, 0) + b'UTC\x00'
        v2 = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 0, 1, 0, 1, 4)
        v2 += struct.pack('>iBB', 0, 0, 0) + b'UTC\x00' + struct.pack('>qi', 78796800, 1) + b'\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2)

        # 2. charcnt == 0 rejected.
        v2_nochar = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 0, 0, 0, 1, 0)
        v2_nochar += struct.pack('>iBB', 0, 0, 0) + b'\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2_nochar)

        # 3. isstdcnt mismatch (neither 0 nor typecnt) rejected.
        v2_badstd = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 2, 0, 0, 1, 4)
        v2_badstd += struct.pack('>iBB', 0, 0, 0) + b'UTC\x00' + b'\x00\x00\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2_badstd)

        # 4. Invalid isdst == 2 rejected.
        v2_isdst = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 0, 0, 0, 1, 4)
        v2_isdst += struct.pack('>iBB', 0, 2, 0) + b'UTC\x00\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2_isdst)

        # 5. desigidx >= charcnt rejected.
        v2_desig = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 0, 0, 0, 1, 4)
        v2_desig += struct.pack('>iBB', 0, 0, 4) + b'UTC\x00\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2_desig)

        # 6. Missing NUL terminator in designation block rejected.
        v2_nonul = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 0, 0, 0, 0, 1, 3)
        v2_nonul += struct.pack('>iBB', 0, 0, 0) + b'UTC\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2_nonul)

        # 7. isut=1 with isstd=0 rejected (RFC 8536 §3.2).
        v2_utstd = struct.pack(cz.TZIF_HEADER_FMT, b'TZif', b'2', b'\x00' * 15, 1, 1, 0, 0, 1, 4)
        v2_utstd += struct.pack('>iBB', 0, 0, 0) + b'UTC\x00\x00\x01\nUTC0\n'
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(v1 + v2_utstd)

        # 8. Unspecified local time (-00) rejected.
        factory = build_synthetic_tzif(b'2', [], [(0, 0, '-00')], '')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(factory, 'Factory', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))

    def test_reject_undefined_inconsistent_and_version_mismatched_footers(self) -> None:
        t1 = utc_ts(2026, 3, 29, 1, 0, 0)
        # 1. Empty footer with horizon extending past last explicit transition -> rejected.
        empty_ftr = build_synthetic_tzif(b'2', [(t1, 1)], [(3600, 0, 'CET'), (7200, 1, 'CEST')], '')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(empty_ftr, 'Test/Empty', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        # Horizon strictly before last explicit transition succeeds.
        ok_before = cz.compile_tzif_bytes(empty_ftr, 'Test/Empty', '2026a', utc_ts(2026, 1, 1), t1)
        self.assertEqual(ok_before.initial_offset_sec, 3600)
        self.assertEqual(len(ok_before.transitions), 0)

        # 2. Rule-less DST footer (CET-1CEST) -> rejected.
        ruleless = build_synthetic_tzif(b'2', [], [(3600, 0, 'CET')], 'CET-1CEST')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(ruleless, 'Test/Ruleless', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))

        # 3. Footer contradicting last explicit transition -> rejected.
        contra_exp = build_synthetic_tzif(b'2', [(t1, 1)], [(3600, 0, 'CET'), (7200, 1, 'CEST')], 'EST5')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(contra_exp, 'Test/Contra', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))

        # 4. Fixed footer contradicting type 0 when timecnt == 0 -> rejected.
        contra_t0 = build_synthetic_tzif(b'2', [], [(3600, 0, 'CET')], 'EST5')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(contra_t0, 'Test/Contra0', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))

        # 5. Version-specific POSIX grammar: negative/extended hours rejected in v2, accepted in v3.
        v2_ext = build_synthetic_tzif(b'2', [], [(7200, 0, 'IST'), (10800, 1, 'IDT')], 'IST-2IDT,M3.4.4/26,M10.5.0')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(v2_ext, 'Test/V2Ext', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        v3_ext = build_synthetic_tzif(b'3', [], [(7200, 0, 'IST'), (10800, 1, 'IDT')], 'IST-2IDT,M3.4.4/26,M10.5.0')
        c_v3 = cz.compile_tzif_bytes(v3_ext, 'Test/V3Ext', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        self.assertEqual(len(c_v3.transitions), 2)

    def test_bounded_posix_expansion_lf_digest_out_and_verify_range_error(self) -> None:
        # Narrow 1-year horizon in year 2500 far after a 2026 explicit transition runs in O(horizon).
        t1 = utc_ts(2026, 10, 25, 1, 0, 0)
        tzif = build_synthetic_tzif(
            b'2',
            transitions=[(t1, 0)],
            types=[(3600, 0, 'CET'), (7200, 1, 'CEST')],
            footer='CET-1CEST,M3.5.0,M10.5.0/3',
        )
        c2500 = cz.compile_tzif_bytes(tzif, 'Europe/Rome', '2026a', utc_ts(2500, 1, 1), utc_ts(2501, 1, 1))
        self.assertEqual(c2500.initial_offset_sec, 3600)
        self.assertEqual(len(c2500.transitions), 2)
        # Last Sun Mar 2500 = 2500-03-28 01:00Z; Last Sun Oct 2500 = 2500-10-31 01:00Z.
        self.assertEqual(c2500.transitions[0], cz.Transition(utc_ts(2500, 3, 28, 1, 0, 0), 3600, 7200))
        self.assertEqual(c2500.transitions[1], cz.Transition(utc_ts(2500, 10, 31, 1, 0, 0), 7200, 3600))

        # Excessive rule expansion span (> 1000 years) rejected fail-closed.
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, 'Europe/Rome', '2026a', utc_ts(2026, 1, 1), utc_ts(3500, 1, 1))

        # --verify-zoneinfo on timestamp outside Python datetime 1..9999 raises CompileError (not ValueError).
        fixed = build_synthetic_tzif(b'2', [], [(0, 0, 'UTC')], 'UTC0')
        c_ancient = cz.compile_tzif_bytes(fixed, 'UTC', '2026a', -70000000000, -69999900000)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'UTC.tzif'
            p.write_bytes(fixed)
            with self.assertRaises(cz.CompileError):
                cz.verify_against_zoneinfo(p, c_ancient)

            # --digest-out writes exact 65 bytes (64 lowercase hex + LF).
            out_p = Path(tmp) / 'utc.rtz1'
            dig_p = Path(tmp) / 'utc.sha256'
            rc = cz.main([
                '--tzif', str(p),
                '--zone', 'UTC',
                '--release', '2026a',
                '--from-utc', '0',
                '--until-utc', '86400',
                '--out', str(out_p),
                '--digest-out', str(dig_p),
            ])
            self.assertEqual(rc, 0)
            dig_raw = dig_p.read_bytes()
            self.assertEqual(len(dig_raw), 65)
            self.assertTrue(dig_raw.endswith(b'\n') and not dig_raw.endswith(b'\r\n'))

    def test_v3_overlapping_and_zero_length_posix_rules(self) -> None:
        # 1. Overlapping Northern v3 permanent DST: M1.1.0/-167,M12.5.0/167 -> constant -7200, 0 transitions.
        v3_perm_dst = build_synthetic_tzif(
            b'3',
            [],
            [(-10800, 0, '-03'), (-7200, 1, '-02')],
            '<-03>3<-02>,M1.1.0/-167,M12.5.0/167',
        )
        c1 = cz.compile_tzif_bytes(v3_perm_dst, 'Test/V3PermDST', '2026a', utc_ts(2025, 12, 15), utc_ts(2027, 1, 15))
        self.assertEqual(c1.initial_offset_sec, -7200)
        self.assertEqual(len(c1.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'V3PermDST.tzif'
            p.write_bytes(v3_perm_dst)
            cz.verify_against_zoneinfo(p, c1)

        # 2. Overlapping zero-based Julian 365 permanent DST across leap (2024) and non-leap (2025/2026).
        n365_perm = build_synthetic_tzif(
            b'3',
            [],
            [(3600, 0, '+01'), (7200, 1, '+02')],
            '<+01>-1<+02>,0/0,365/25',
        )
        c2 = cz.compile_tzif_bytes(n365_perm, 'Test/N365Perm', '2026a', utc_ts(2023, 12, 25), utc_ts(2026, 6, 1))
        self.assertEqual(c2.initial_offset_sec, 7200)
        self.assertEqual(len(c2.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'N365Perm.tzif'
            p.write_bytes(n365_perm)
            cz.verify_against_zoneinfo(p, c2)

        # 3. Overlapping Southern permanent STD: M12.5.0/167,M1.1.0/-167 -> constant -10800, 0 transitions.
        v3_perm_std = build_synthetic_tzif(
            b'3',
            [],
            [(-10800, 0, '-03'), (-7200, 1, '-02')],
            '<-03>3<-02>,M12.5.0/167,M1.1.0/-167',
        )
        c3 = cz.compile_tzif_bytes(v3_perm_std, 'Test/V3PermSTD', '2026a', utc_ts(2025, 12, 15), utc_ts(2027, 1, 15))
        self.assertEqual(c3.initial_offset_sec, -10800)
        self.assertEqual(len(c3.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'V3PermSTD.tzif'
            p.write_bytes(v3_perm_std)
            cz.verify_against_zoneinfo(p, c3)

        # 4. Touching Southern permanent STD: J365/25,0/0 -> constant 3600, 0 transitions.
        south_perm_std = build_synthetic_tzif(
            b'3',
            [],
            [(3600, 0, '+01'), (7200, 1, '+02')],
            '<+01>-1<+02>,J365/25,0/0',
        )
        c4 = cz.compile_tzif_bytes(south_perm_std, 'Test/SouthPermSTD', '2026a', utc_ts(2024, 1, 1), utc_ts(2027, 1, 1))
        self.assertEqual(c4.initial_offset_sec, 3600)
        self.assertEqual(len(c4.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'SouthPermSTD.tzif'
            p.write_bytes(south_perm_std)
            cz.verify_against_zoneinfo(p, c4)

        # 5. Coincident start == end (STD0DST-1,M1.1.0/2,M1.1.0/3): perpetual DST (+3600),
        # matching zoneinfo and main (Rev B1).
        same_ts = build_synthetic_tzif(
            b'2',
            [],
            [(0, 0, 'STD'), (3600, 1, 'DST')],
            'STD0DST-1,M1.1.0/2,M1.1.0/3',
        )
        c5 = cz.compile_tzif_bytes(same_ts, 'Test/SameStartEnd', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        self.assertEqual(c5.initial_offset_sec, 3600)
        self.assertEqual(len(c5.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'SameStartEnd.tzif'
            p.write_bytes(same_ts)
            cz.verify_against_zoneinfo(p, c5)

        # 6. Pure southern rule with one coincident start == end year (2029: M3.5.0 == J84 == Mar 25)
        # and strictly southern years on all other 13 Gregorian calendar shapes (Rev B2).
        south_touch = build_synthetic_tzif(
            b'2',
            [],
            [(3600, 0, 'CET'), (7200, 1, 'CEST')],
            'CET-1CEST,M3.5.0,J84/3',
        )
        c6 = cz.compile_tzif_bytes(south_touch, 'Test/SouthTouch', '2026a', utc_ts(2028, 1, 1), utc_ts(2031, 1, 1))
        self.assertEqual(c6.initial_offset_sec, 7200)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'SouthTouch.tzif'
            p.write_bytes(south_touch)
            cz.verify_against_zoneinfo(p, c6)

        # 7. Horizon-independent fail-closed rejection on crossing start/end rules (Adv B2 / Rev B2):
        # both M3.5.0 vs J85 (Mar 25..31 vs Mar 26) and J1/-24 vs M1.1.0/-46 cross order across years.
        crossing_j85 = build_synthetic_tzif(
            b'2',
            [],
            [(3600, 0, 'CET'), (7200, 1, 'CEST')],
            'CET-1CEST,M3.5.0,J85/3',
        )
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(crossing_j85, 'Test/CrossJ85', '2026a', utc_ts(2023, 1, 1), utc_ts(2028, 1, 1))

        crossing = build_synthetic_tzif(
            b'3',
            [],
            [(0, 0, 'STD'), (3600, 1, 'DST')],
            'STD0DST,J1/-24,M1.1.0/-46',
        )
        t_cross = utc_ts(2026, 12, 31, 12, 0, 0)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(crossing, 'Test/CrossShort', '2026a', t_cross, t_cross + 1)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(crossing, 'Test/CrossLong', '2026a', t_cross, utc_ts(2035, 1, 1))

        # 8. Explicit transitions + overlapping v3 permanent-DST footer across both
        # straddling (from_utc <= last_explicit < until_utc) and post-explicit horizons (Rev N4).
        t_exp = utc_ts(2025, 6, 1, 0, 0, 0)
        exp_plus_v3 = build_synthetic_tzif(
            b'3',
            [(t_exp, 1)],
            [(-10800, 0, '-03'), (-7200, 1, '-02')],
            '<-03>3<-02>,M1.1.0/-167,M12.5.0/167',
        )
        c8_straddle = cz.compile_tzif_bytes(
            exp_plus_v3, 'Test/ExpV3Straddle', '2026a', utc_ts(2025, 1, 1), utc_ts(2027, 1, 1)
        )
        self.assertEqual(c8_straddle.initial_offset_sec, -10800)
        self.assertEqual(c8_straddle.transitions, (cz.Transition(t_exp, -10800, -7200),))
        c8_post = cz.compile_tzif_bytes(
            exp_plus_v3, 'Test/ExpV3Post', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1)
        )
        self.assertEqual(c8_post.initial_offset_sec, -7200)
        self.assertEqual(len(c8_post.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'ExpV3.tzif'
            p.write_bytes(exp_plus_v3)
            cz.verify_against_zoneinfo(p, c8_straddle)
            cz.verify_against_zoneinfo(p, c8_post)

    def test_reject_unspecified_footer_non_ascii_and_malformed_tzif(self) -> None:
        t1 = utc_ts(2025, 1, 1)
        # 1. Unspecified -00 by designation (RFC 9636 §3.2) rejected across types and footers (Adv B3 / Rev N4).
        ftr_unspec = build_synthetic_tzif(b'2', [(t1, 0)], [(0, 0, 'UTC')], '<-00>0')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(ftr_unspec, 'Test/FtrUnspec', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        # Horizon ending at or before last explicit transition does not consult the <-00>0 footer.
        ok_before = cz.compile_tzif_bytes(ftr_unspec, 'Test/FtrUnspec', '2026a', utc_ts(2024, 1, 1), t1)
        self.assertEqual(ok_before.initial_offset_sec, 0)

        for label, ver, types, ftr in [
            ('FtrUnspec0', b'2', [(0, 0, 'UTC')], '<-00>0'),
            ('TypeUnspecDst', b'2', [(0, 1, '-00')], ''),
            ('TypeUnspecOff', b'2', [(3600, 0, '-00')], ''),
            ('FtrUnspecNonZero', b'2', [(3600, 0, 'UTC')], '<-00>-1'),
            ('FtrUnspecImplicitDst', b'3', [(0, 0, 'STD'), (3600, 1, 'DST')], 'STD0<-00>,0/0,J365/25'),
            ('FtrUnspecExplicitDst', b'2', [(-3600, 0, 'XXX'), (0, 1, 'YYY')], 'XXX1<-00>0,M3.5.0,M10.5.0'),
        ]:
            with self.subTest(case=label):
                tzif = build_synthetic_tzif(ver, [], types, ftr)
                with self.assertRaises(cz.CompileError):
                    cz.compile_tzif_bytes(tzif, f'Test/{label}', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))

        # 2. Transition at from_utc leaving unspecified (-00) initializes directly from the
        # first specified offset without fabricating a transition from an unspecified offset (Adv R2 B1).
        unspec_to_spec = build_synthetic_tzif(
            b'2',
            [(0, 1)],
            [(3600, 0, '-00'), (7200, 0, 'STD')],
            'STD-2',
        )
        c_u2s = cz.compile_tzif_bytes(unspec_to_spec, 'Test/UnspecToSpec', '2026a', 0, 3600)
        self.assertEqual(c_u2s.initial_offset_sec, 7200)
        self.assertEqual(len(c_u2s.transitions), 0)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'UnspecToSpec.tzif'
            p.write_bytes(unspec_to_spec)
            cz.verify_against_zoneinfo(p, c_u2s)

        # 3. verify_against_zoneinfo normalizes +/-86400s dt.utcoffset() ValueError into CompileError (Adv R2 N3).
        for sign_label, off_sec, ftr in [('P86400', 86400, 'STD-24'), ('M86400', -86400, 'STD24')]:
            tz_86400 = build_synthetic_tzif(b'2', [], [(off_sec, 0, 'STD')], ftr)
            c_86400 = cz.compile_tzif_bytes(tz_86400, f'Test/{sign_label}', '2026a', 0, 3600)
            with tempfile.TemporaryDirectory() as tmp:
                p = Path(tmp) / f'{sign_label}.tzif'
                p.write_bytes(tz_86400)
                with self.assertRaises(cz.CompileError):
                    cz.verify_against_zoneinfo(p, c_86400)

        # 4. Final explicit transition isdst mismatch against footer rejected (Adv N3).
        isdst_mismatch = build_synthetic_tzif(b'2', [(t1, 1)], [(0, 0, 'UTC'), (0, 1, 'UTC')], 'UTC0')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(isdst_mismatch, 'Test/IsdstMismatch', '2026a', utc_ts(2025, 1, 1), utc_ts(2026, 1, 1))

        # 3. v2 signed + transition time rejected; non-ASCII digits rejected directly in parse_posix_tz;
        # verify_against_zoneinfo normalizes ZoneInfo.from_file ValueError into CompileError (Adv N5).
        v2_plus = build_synthetic_tzif(b'2', [], [(0, 0, 'UTC'), (3600, 1, 'DST')], 'UTC0DST,M3.2.0/+2,M11.1.0')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(v2_plus, 'Test/V2Plus', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        with self.assertRaises(cz.CompileError):
            cz.parse_posix_tz('UTC\u0660')
        odd_hms = build_synthetic_tzif(b'2', [], [(0, 0, 'STD'), (3600, 1, 'DST')], 'STD0DST,J1/1:2,J2/2')
        c_odd = cz.compile_tzif_bytes(odd_hms, 'Test/OddHms', '2026a', utc_ts(2026, 1, 1), utc_ts(2027, 1, 1))
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'OddHms.tzif'
            p.write_bytes(odd_hms)
            with self.assertRaises(cz.CompileError):
                cz.verify_against_zoneinfo(p, c_odd)

        # 4. Non-ASCII bytes in zone_name, release, designation block, and footer raise CompileError (not UnicodeError).
        good = build_synthetic_tzif(b'2', [], [(0, 0, 'UTC')], 'UTC0')
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(good, 'Eur\u00f6pe/Rome', '2026a', 0, 86400)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(good, 'UTC', '2026\u00e4', 0, 86400)
        bad_desig = good.replace(b'UTC\x00', b'UT\xff\x00')
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(bad_desig)
        bad_footer = good.replace(b'\nUTC0\n', b'\nUT\xff0\n')
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(bad_footer)

        # 5. Embedded newline in footer rejected cleanly.
        multi_line_footer = good.replace(b'\nUTC0\n', b'\nUTC0\nUTC0\n')
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(multi_line_footer)

        # 6. Truncated v2 header, truncated v2 body, unsorted/duplicate transitions, bad type index, out-of-range offset.
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(good[:44])
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(good[:-3])
        unsorted = build_synthetic_tzif(
            b'2',
            [(200, 1), (100, 0)],
            [(0, 0, 'UTC'), (3600, 1, 'BST')],
            'UTC0',
        )
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(unsorted)
        duplicate = build_synthetic_tzif(
            b'2',
            [(200, 1), (200, 0)],
            [(0, 0, 'UTC'), (3600, 1, 'BST')],
            'UTC0',
        )
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(duplicate)
        bad_idx = build_synthetic_tzif(b'2', [(200, 1)], [(0, 0, 'UTC')], 'UTC0')
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(bad_idx)
        bad_off = build_synthetic_tzif(b'2', [], [(86401, 0, 'BAD')], 'UTC0')
        with self.assertRaises(cz.CompileError):
            cz.parse_tzif_v2plus(bad_off)

    def test_min_posix_rule_year_boundary_and_proleptic_gregorian_invariants(self) -> None:
        # Exact MIN_POSIX_RULE_YEAR (-9999-01-01T00:00:00Z) must compile cleanly without failing on from_utc - 1.
        tzif = build_synthetic_tzif(
            b'2',
            [],
            [(3600, 0, 'CET'), (7200, 1, 'CEST')],
            'CET-1CEST,M3.5.0,M10.5.0/3',
        )
        y_min_jan1 = cz._days_from_civil(cz.MIN_POSIX_RULE_YEAR, 1, 1) * 86400
        y_min_next = cz._days_from_civil(cz.MIN_POSIX_RULE_YEAR + 1, 1, 1) * 86400
        c_min = cz.compile_tzif_bytes(tzif, 'Europe/Rome', 'proleptic', y_min_jan1, y_min_next)
        self.assertEqual(c_min.initial_offset_sec, 3600)
        self.assertEqual(len(c_min.transitions), 2)

        # Exact MAX_POSIX_EXPANSION_YEARS (1000 inclusive years) passes; 1001 inclusive years fails (Adv N6).
        c_1000 = cz.compile_tzif_bytes(tzif, 'Europe/Rome', '1000y', utc_ts(2000, 1, 1), utc_ts(3000, 1, 1))
        self.assertEqual(len(c_1000.transitions), 2000)
        with self.assertRaises(cz.CompileError):
            cz.compile_tzif_bytes(tzif, 'Europe/Rome', '1001y', utc_ts(2000, 1, 1), utc_ts(3001, 1, 1))

        # Verify proleptic Gregorian century & year 0 / -1 leap invariants.
        self.assertFalse(cz._is_leap(1900))
        self.assertTrue(cz._is_leap(2000))
        self.assertFalse(cz._is_leap(2100))
        self.assertTrue(cz._is_leap(0))
        self.assertFalse(cz._is_leap(-1))
        self.assertEqual(cz._days_from_civil(0, 1, 1) * 86400, -62167219200)
        self.assertEqual(cz._civil_year_from_utc(-62167219200), 0)
        self.assertEqual(cz._civil_year_from_utc(-62167219201), -1)


class TestCompileZoneSystemTzif(unittest.TestCase):
    def test_system_zoneinfo_real_files_when_present(self) -> None:
        zi_root = Path('/usr/share/zoneinfo')
        if not zi_root.is_dir():
            self.skipTest('/usr/share/zoneinfo not present on this platform')
        zones = [
            'UTC',
            'Europe/Rome',
            'Australia/Lord_Howe',
            'America/New_York',
            'Europe/Dublin',
            'Asia/Tokyo',
        ]
        # Horizon 2020..2045 exercises BOTH explicit TZif records AND POSIX footer expansion!
        from_utc = utc_ts(2020, 1, 1)
        until_utc = utc_ts(2045, 1, 1)
        for zname in zones:
            tz_path = zi_root / zname
            if not tz_path.is_file():
                continue
            with self.subTest(zone=zname):
                compiled = cz.compile_tzif_bytes(tz_path.read_bytes(), zname, 'sys', from_utc, until_utc)
                cz.verify_against_zoneinfo(tz_path, compiled)
                # Confirm exact 2026 offsets for key acceptance zones
                if zname == 'Europe/Rome':
                    self.assertEqual(cz.offset_at_compiled(compiled, utc_ts(2026, 3, 29, 0, 59, 59)), 3600)
                    self.assertEqual(cz.offset_at_compiled(compiled, utc_ts(2026, 3, 29, 1, 0, 0)), 7200)
                    self.assertEqual(cz.offset_at_compiled(compiled, utc_ts(2026, 10, 25, 0, 59, 59)), 7200)
                    self.assertEqual(cz.offset_at_compiled(compiled, utc_ts(2026, 10, 25, 1, 0, 0)), 3600)
                elif zname == 'Australia/Lord_Howe':
                    self.assertEqual(cz.offset_at_compiled(compiled, utc_ts(2026, 10, 3, 15, 29, 59)), 37800)
                    self.assertEqual(cz.offset_at_compiled(compiled, utc_ts(2026, 10, 3, 15, 30, 0)), 39600)


if __name__ == '__main__':
    unittest.main()
