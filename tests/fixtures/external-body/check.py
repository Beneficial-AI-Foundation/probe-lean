#!/usr/bin/env python3
"""End-to-end assertions for models with a `sorry` body (issue #182).

Run from this directory, after

    lake build
    probe-lean extract . 2>extract.stderr
    probe-lean check-axioms . > check-axioms.out
    python3 check.py

Rule 3 puts every non-proof of a `*External` module that rules 1 and 2 do not trust in T
as a model (reason
`external`), but the walks follow its type and value. A clean model reads `trusted`
with `trusted-reason: "external"`. A tainted model has no `trusted-reason`, and only
its T line in `check-axioms` shows `[external]`. Cases H (`Ext.CheatExternal`),
J (`Ext.AnyExternal`) and K (`Ext.ClaimExternal`) each hide a `sorry` in a model and
use it to prove `(1 : Nat) = 2` in `Ext.Use`. Each model must be `unverified` and each
proof tainted. Probe-lean 0.26.0 and earlier read the models `trusted` and the proofs
`transitively-verified`, and fail here. The T lines of H, J and K must still show
`[external]`, so the check also fails if a model does not enter T by rule 3.
"""
import glob
import json
import sys

KT = "kernel-taint"
# Atom -> (status, status-origin, trusted-reason, assumptions).
EXPECTED = {
    "cheatModel": ("unverified", None, None, ["sorryAx"]),
    "anything": ("unverified", None, None, ["sorryAx"]),
    "claim": ("unverified", None, None, ["sorryAx"]),
    "PropAlias": ("trusted", None, "external", []),
    "Claim": ("trusted", None, "external", []),
    "oneEqTwoH": ("verified", KT, None, ["sorryAx"]),
    "oneEqTwoJ": ("verified", KT, None, ["sorryAx"]),
    "oneEqTwoK": ("verified", KT, None, ["sorryAx"]),
    "holey": ("unverified", None, None, ["sorryAx"]),
    "vouched": ("trusted", None, "externally_verified", ["vouched"]),
    "cleanModel": ("trusted", None, "external", []),
    "indirectModel": ("verified", KT, None, ["sorryAx"]),
    "useVouched": ("trusted", None, "external", ["vouched"]),
    "viaClean": ("transitively-verified", None, None, []),
    "viaIndirect": ("verified", KT, None, ["sorryAx"]),
    "viaUseVouched": ("transitively-verified", None, None, ["vouched"]),
}

# The tainted list of `check-axioms`, in order.
TAINTED = [
    "  anything [direct]",
    "  cheatModel [direct]",
    "  claim [direct]",
    "  holey [direct]",
    "  indirectModel",
    "  oneEqTwoH",
    "  oneEqTwoJ",
    "  oneEqTwoK",
    "  viaIndirect",
]

# T lines that must be present: rule 3 still labels the tainted models, with the
# ` [tainted]` suffix, and the clean ones without it.
T_LINES = [
    "  anything [external] Ext.AnyExternal : (α : Sort u) → α [tainted]",
    "  cheatModel [external] Ext.CheatExternal : PLift False [tainted]",
    "  claim [external] Ext.ClaimExternal : Claim [tainted]",
    "  indirectModel [external] Ext.OkExternal : Nat [tainted]",
    "  cleanModel [external] Ext.OkExternal : Nat",
    "  useVouched [external] Ext.OkExternal : Nat",
    "  vouched [externally_verified] Ext.Basic",
]

failures = []


def check(name, ok):
    print(f"  {'✓' if ok else '✗'} {name}")
    if not ok:
        failures.append(name)


def section(lines, header_suffix):
    """The indented lines under the first header that ends with `header_suffix`."""
    for i, l in enumerate(lines):
        if l.endswith(header_suffix):
            out = []
            for m in lines[i + 1:]:
                if not m.startswith("  "):
                    break
                out.append(m)
            return out
    return None


def check_atoms(data):
    print("Statuses, trusted-reason and assumptions")
    for name, exp in EXPECTED.items():
        a = data.get("probe:" + name)
        if a is None:
            check(f"{name}: atom exists", False)
            continue
        got = (a.get("verification-status"), a.get("status-origin"), a.get("trusted-reason"),
               a.get("assumptions"))
        check(f"{name}: {exp}", got == exp)
    check("no proof of (1 : Nat) = 2 reads transitively-verified",
          all(data.get("probe:" + n, {}).get("verification-status") != "transitively-verified"
              for n in ("oneEqTwoH", "oneEqTwoJ", "oneEqTwoK")))


def check_report(lines):
    print("check-axioms")
    tainted = section(lines, " constant(s) rest on an unexcused project sorry:")
    check("the tainted list exists", tainted is not None)
    check(f"the tainted list is {TAINTED}", tainted == TAINTED)
    trusted = section(lines, " trusted constant(s) (T):")
    check("the T listing exists", trusted is not None)
    for line in T_LINES:
        check(f"T line: {line.strip()}", trusted is not None and line in trusted)
    check("no T line carries the rule-1/2 suffix",
          trusted is not None and not any(l.endswith(" [statement tainted]") for l in trusted))
    check("no rule-3 name is in the assumption section",
          not any("[trusted (external)]" in l for l in lines))


def main():
    paths = glob.glob(".verilib/probes/lean_*.json")
    if len(paths) != 1:
        print(f"expected exactly one .verilib/probes/lean_*.json, found {len(paths)}")
        return 2
    with open(paths[0]) as fh:
        data = json.load(fh)["data"]
    with open("check-axioms.out") as fh:
        lines = fh.read().splitlines()
    check_atoms(data)
    check_report(lines)
    print(f"{len(failures)} failure(s)" if failures else "all external-body checks pass")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
