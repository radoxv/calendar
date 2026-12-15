#!/usr/bin/env python3
"""Optional curated radoxv/calendar mutation probe (manual review only, not a release gate)."""
import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MUTANTS = {
    'horizon_includes_upper': ('zone.v', 'return t_utc >= z.state.from_utc && t_utc < z.state.until_utc', 'return t_utc >= z.state.from_utc && t_utc <= z.state.until_utc'),
    'cron_allows_until_utc': ('cron/cron.v', 'if cand_utc < st.horizon.from_utc || cand_utc >= st.horizon.until_utc {', 'if cand_utc < st.horizon.from_utc || cand_utc > st.horizon.until_utc {'),
    'digest_skip_byte_diff': ('format.v', 'diff |= actual[i] ^ expected_digest[i]', 'diff |= 0'),
}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--run', action='store_true', help='execute baseline and mutants with installed V')
    a = p.parse_args()
    if not a.run:
        print(json.dumps(MUTANTS, indent=2))
        return
    if not shutil.which('v'):
        raise SystemExit('V is required')
    for rel, old, _ in MUTANTS.values():
        code = (ROOT / rel).read_text(encoding='utf-8')
        if code.count(old) != 1:
            raise SystemExit(f'Mutant anchor not unique in {rel}: review curated mutations')
    env = dict(os.environ, V_C_ERROR_BUG_REPORT_DISABLED='1')
    vmodules = os.pathsep.join([str(ROOT.parent), str(Path.home() / '.vmodules')])
    env['VMODULES'] = vmodules
    baseline = subprocess.run(['python3', 'tools/test.py'], cwd=ROOT, env=env)
    if baseline.returncode:
        raise SystemExit('Baseline failed; no mutation result')
    (ROOT / '.drift-work').mkdir(exist_ok=True)
    result_dir = Path(tempfile.mkdtemp(prefix='mutation.', dir=ROOT / '.drift-work'))
    results = []
    copy_items = ['v.mod', 'calendar.v', 'zone.v', 'format.v', 'calendar_test.v', 'calendar_laws_test.v', 'cron', 'examples', 'tools']
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / 'calendar'
        target.mkdir()
        for item in copy_items:
            src = ROOT / item
            if src.is_dir():
                shutil.copytree(src, target / item)
            elif src.is_file():
                shutil.copyfile(src, target / item)
        for name, (rel, old, new) in MUTANTS.items():
            path = target / rel
            orig = path.read_text(encoding='utf-8')
            path.write_text(orig.replace(old, new, 1), encoding='utf-8')
            try:
                proc = subprocess.run(['python3', 'tools/test.py'], cwd=target, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
                (result_dir / (name + '.log')).write_bytes(proc.stdout)
                status = 'survived' if proc.returncode == 0 else 'nonzero_unclassified'
                results.append({'mutant': name, 'status': status, 'exit_code': proc.returncode})
            except subprocess.TimeoutExpired:
                results.append({'mutant': name, 'status': 'timeout_unclassified'})
            finally:
                path.write_text(orig, encoding='utf-8')
    (result_dir / 'results.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
    print(result_dir)
    print('Review nonzero outcomes manually; do not infer a mutation score.')
    if any(x['status'] == 'survived' for x in results):
        raise SystemExit(1)
    raise SystemExit('Manual classification required; no release verdict')


if __name__ == '__main__':
    main()
