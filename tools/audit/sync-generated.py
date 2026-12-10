#!/usr/bin/env python3
"""Copy the generated-declaration test of ProbeLean/Analysis.lean into the audit scripts.

The audit scripts in this directory run on the target's toolchain without probe-lean,
so each one holds a copy of the block from `/-- How Lean generated a declaration.` up
to the end of `isGeneratedDecl`. Run this script after a change to that block.
With --check, it changes nothing and exits 1 if a copy differs.
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
START = '/-- How Lean generated a declaration.'
END = '/-- The module name of a constant, against a module-name array fetched once.'
HEADER = '-- Copy of the generated-declaration test in `ProbeLean/Analysis.lean`'
SCRIPTS = ['Audit.lean', 'Audit2.lean', 'Audit4.lean', 'Audit5.lean', 'Audit6.lean']


def synced(src_block: str, text: str) -> str:
    a = text.index(START, text.index(HEADER))
    k = text.index('def isGeneratedDecl', a)
    b = text.index('\n\n', k) + 1
    return text[:a] + src_block + text[b:]


def main() -> int:
    check = '--check' in sys.argv[1:]
    src = (ROOT / 'ProbeLean/Analysis.lean').read_text()
    i, j = src.index(START), src.index(END)
    block = src[i:j].rstrip() + '\n'
    stale = []
    for name in SCRIPTS:
        path = ROOT / 'tools/audit' / name
        old = path.read_text()
        new = synced(block, old)
        if new != old:
            stale.append(name)
            if not check:
                path.write_text(new)
    if check and stale:
        print('Stale copies of the generated-declaration test: ' + ', '.join(stale))
        print('Run: python3 tools/audit/sync-generated.py')
        return 1
    print(('Updated: ' + ', '.join(stale)) if stale else 'All copies are up to date')
    return 0


if __name__ == '__main__':
    sys.exit(main())
