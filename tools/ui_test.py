#!/usr/bin/env python3
# Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

"""Draw Rotation Master in Addon Mockery Forever and fail on anything it reports as a problem.

  python3 tools/ui_test.py [--out dist/ui.html] [--require]

Needs node and a checkout of Addon Mockery Forever (ADDON_MOCKERY, default ~/src/AddonMockeryForever). Without
them it says so and succeeds, unless --require. The scenes page shows the main window as drawn
with the game's art, if the simulator can find a Forever install. It runs addon code, so use only a copy that has
the host-access fix (os.execute removed) if you load code you do not trust.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def mockery():
    folder = Path(os.environ.get('ADDON_MOCKERY', '~/src/AddonMockeryForever')).expanduser()
    script = folder / 'src/addonmock.js'
    return script if script.exists() and shutil.which('node') else None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--out', type=Path, default=ROOT / 'dist/ui.html')
    parser.add_argument('--require', action='store_true')
    args = parser.parse_args(argv)
    script = mockery()
    if not script:
        print('UI test skipped: node or Addon Mockery Forever not found (set ADDON_MOCKERY)')
        return 1 if args.require else 0
    args.out.parent.mkdir(parents=True, exist_ok=True)
    commands = ['/rm config']
    run = ['node', str(script), str(ROOT), '--out', str(args.out.resolve())]
    for command in commands:
        run += ['--run', command]
    done = subprocess.run(run, capture_output=True, text=True, timeout=600)
    output = done.stdout + done.stderr
    if done.returncode or 'problems: 0' not in output:
        print(output)
        return 1
    print(f'UI drawn with no problems: {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
