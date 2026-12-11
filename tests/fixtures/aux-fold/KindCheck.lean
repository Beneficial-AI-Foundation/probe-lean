import Lean
import ProbeLean.Analysis

/-!
Runs probe-lean's own `generatedKind` and `classifyFoldCandidate` on the built fixture,
imported the way `extract` imports it (`OLeanLevel.private`, no `loadExts`), issue #170.
The output checks in `AuxFoldCheck.lean` cannot tell a `member` from an `auxiliary` for
the private matcher equation: both drop the edge, and its proof reaches no project name.

Run from this directory with probe-lean's build on the search path:

    LEAN_PATH=<probe-lean>/.lake/build/lib/lean:.lake/build/lib/lean lean --run KindCheck.lean
-/

open Lean ProbeLean

def main : IO UInt32 := do
  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Demo }] {} 0 (level := OLeanLevel.private)
  let privEq := mkPrivateNameCore `Demo.GeneratedUse `Gen.pick.match_1.eq_1
  let isProject (n : Name) := (privateToUserName n).getRoot == `Gen
  let checks : List (String × Bool) := [
    ("the imported private matcher equation is a member",
      generatedKind env privEq == some .member),
    ("the fold ignores the imported private matcher equation",
      classifyFoldCandidate env isProject privEq == .ignored),
    ("the imported matcher is auxiliary", generatedKind env `Gen.pick.match_1 == some .auxiliary),
    ("the imported range-less Gen.Box.rec.machine is auxiliary",
      generatedKind env `Gen.Box.rec.machine == some .auxiliary),
    ("the imported Gen.Box.mk is human-written", generatedKind env `Gen.Box.mk == none),
    ("the imported documented Gen.Ev.below is a member",
      generatedKind env `Gen.Ev.below == some .member),
    ("the imported hand-written Gen.Flag.below is human-written",
      generatedKind env `Gen.Flag.below == none),
    ("the imported documented Gen.gsize.eq_1 is a member",
      generatedKind env `Gen.gsize.eq_1 == some .member),
    ("the imported hand-written Gen.CP.brecOn is human-written",
      generatedKind env `Gen.CP.brecOn == none),
    ("the imported hand-written Gen.NP.brecOn_01 is human-written",
      generatedKind env `Gen.NP.brecOn_01 == none),
    ("the imported hand-written Gen.CP.below is human-written",
      generatedKind env `Gen.CP.below == none),
    ("the imported hand-written Gen.CQ.below with a Prop motive is human-written",
      generatedKind env `Gen.CQ.below == none),
    ("the imported Gen.sigF.eq_1 is a member", generatedKind env `Gen.sigF.eq_1 == some .member),
    ("the documented matcher equation realized in another module has a range",
      (declRangeExt.find? env
        (mkPrivateNameCore `Demo.GeneratedUse `Gen.pickD.match_1.eq_1)).isSome),
    ("the documented matcher equation realized in another module is a member",
      generatedKind env (mkPrivateNameCore `Demo.GeneratedUse `Gen.pickD.match_1.eq_1)
        == some .member),
    ("the imported Gen.five.eq_9 with a range from another module is human-written",
      generatedKind env `Gen.five.eq_9 (hasRange := true) == none),
    ("the imported private Gen.five.eq_7 with a range from another module is human-written",
      generatedKind env (mkPrivateNameCore `Demo.GeneratedUse `Gen.five.eq_7)
        (hasRange := true) == none),
    ("the imported documented private matcher equation is a member",
      generatedKind env (mkPrivateNameCore `Demo.Generated `Gen.pickH.match_1.eq_1) == some .member),
    ("the imported range-less privF.eq_9 that does not name privF is not generated",
      generatedKind env (mkPrivateNameCore `Demo.GeneratedUse `Gen.privF.eq_9) == none),
    ("the imported hand-written Gen.early.eq_9 is human-written",
      generatedKind env `Gen.early.eq_9 == none),
    ("the imported hand-written Gen.pickH.match_1.eq_unfold is human-written",
      generatedKind env `Gen.pickH.match_1.eq_unfold == none),
    ("the imported Gen.Point.mk is a member", generatedKind env `Gen.Point.mk == some .member)]
  let mut failed := 0
  for (name, ok) in checks do
    IO.println s!"  {if ok then "✓" else "✗"} {name}"
    unless ok do failed := failed + 1
  if failed == 0 then
    IO.println "KindCheck: all assertions passed"
    return 0
  IO.println s!"KindCheck: {failed} assertion(s) failed"
  return 1
