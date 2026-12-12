#!/usr/bin/env python3
"""End-to-end assertions for the rule-3 module names (#185).

Run from this directory, after

    lake build
    probe-lean extract . 2>extract.stderr
    probe-lean check-axioms . >check-axioms.out 2>check-axioms.err
    python3 check.py

Rule 3 trusts the non-proofs of a module only if its last name component is
`FunsExternal` or `TypesExternal`. `Toy.a`, in the module `Toy.FunsExternal`, is a
trusted `sorry` model. `Toy.b`, in the module `Toy.NotExternal`, is not, because its
module only ends with `External`. Each of `extract` and `check-axioms` prints exactly
two `Note(rule 3):` lines on stderr, one for the covered module and one for the near
miss.
"""

import glob
import json
import sys

failures = []

COVERED = ("Note(rule 3): 1 project module(s) named FunsExternal or TypesExternal; "
           "rule 3 applies to their non-proof declarations: Toy.FunsExternal")
NEAR_MISS = ("Note(rule 3): 1 project module(s) end with External but are not "
             "FunsExternal or TypesExternal; rule 3 does not trust them: Toy.NotExternal")


def check(name, ok):
    print(f"  {'✓' if ok else '✗'} {name}")
    if not ok:
        failures.append(name)


def rule3_lines(path):
    with open(path) as fh:
        return [l.rstrip("\n") for l in fh if l.startswith("Note(rule 3):")]


def main():
    paths = glob.glob(".verilib/probes/lean_*.json")
    if len(paths) != 1:
        print(f"expected exactly one .verilib/probes/lean_*.json, found {len(paths)}")
        return 2
    with open(paths[0]) as fh:
        data = json.load(fh)["data"]

    def atom(n):
        return data.get(f"probe:Toy.{n}", {})

    print("extract statuses")
    a = atom("a")
    check("a is trusted with reason external",
          a.get("verification-status") == "trusted" and a.get("trusted-reason") == "external")
    b = atom("b")
    check("b is unverified, not trusted",
          b.get("verification-status") == "unverified" and "trusted-reason" not in b)
    check("useA is transitively-verified",
          atom("useA").get("verification-status") == "transitively-verified")
    use_b = atom("useB")
    check("useB is verified with status-origin kernel-taint",
          use_b.get("verification-status") == "verified"
          and use_b.get("status-origin") == "kernel-taint")

    print("rule-3 notes")
    expected = [COVERED, NEAR_MISS]
    got = rule3_lines("extract.stderr")
    check(f"extract stderr has exactly the two notes (got {got})", got == expected)
    got = rule3_lines("check-axioms.err")
    check(f"check-axioms stderr has exactly the two notes (got {got})", got == expected)
    got = rule3_lines("check-axioms.out")
    check(f"check-axioms stdout has no rule-3 note (got {got})", got == [])

    print()
    if failures:
        print(f"rule-3 names end-to-end check: {len(failures)} assertion(s) failed:")
        for f in failures:
            print(f"  {f}")
        return 1
    print("rule-3 names end-to-end check: all assertions passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
