#!/usr/bin/env python3
"""End-to-end assertions for a target project with its own probe config (#186).

Run from this directory, after

    lake build
    probe-lean extract . -o out.json 2>extract.stderr
    python3 check.py

`.verilib/probes/config.json` lists the `sorry` theorem `Cfg.bad` in `is-hidden`
and `is-ignored`, gives the suffix of the clean theorem `Cfg.good` in
`extraction-artifact-suffixes`, and sets `relevant-crate`. The project is the code
under audit, so probe-lean must not read this file: every flag comes from
automatic detection, and the `sorry` theorem stays visible.

The suffix names `Cfg.good` and not `Cfg.bad`. If it named `Cfg.bad`, a probe-lean
that reads the file would mark `Cfg.bad` as generated, and the unhide pass for
unverified generated atoms would clear its `is-hidden` again. The `is-hidden`
check would then pass even though the file was read.

The stderr check only guards against a future warning about the file. 0.25.0
also printed nothing about it.
"""

import json
import sys

failures = []


def check(name, ok):
    print(f"  {'✓' if ok else '✗'} {name}")
    if not ok:
        failures.append(name)


def main():
    with open("out.json") as fh:
        atoms = json.load(fh)["data"]
    bad = atoms.get("probe:Cfg.bad")
    good = atoms.get("probe:Cfg.good")
    check("Cfg.bad is an atom", bad is not None)
    check("Cfg.good is an atom", good is not None)
    if bad is None or good is None:
        return 1
    check("Cfg.bad reads unverified", bad.get("verification-status") == "unverified")
    check("Cfg.bad is not hidden", bad.get("is-hidden") is False)
    check("Cfg.bad is not ignored", bad.get("is-ignored") is False)
    check("Cfg.bad is not aeneas-generated", bad.get("is-aeneas-generated") is False)
    check("Cfg.bad is relevant", bad.get("is-relevant") is True)
    check("Cfg.good is not aeneas-generated", good.get("is-aeneas-generated") is False)
    check("Cfg.good is relevant", good.get("is-relevant") is True)
    with open("extract.stderr") as fh:
        stderr = fh.read()
    check("stderr does not mention config.json", "config.json" not in stderr)
    if failures:
        print(f"{len(failures)} check(s) failed")
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
