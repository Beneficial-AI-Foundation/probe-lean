import Demo.Generated
import Lean
/-!
Uses the matcher of `Gen.pick` from another module (issue #170). Lean realizes the
matcher's equation lemma here as a private copy,
`_private.Demo.GeneratedUse.0.Gen.pick.match_1.eq_1`. Its parent `Gen.pick.match_1`
is registered in `Demo.Generated`, so the check must read that module's entries.
-/
namespace Gen

/-- Refers to the matcher's equation lemma, which Lean realizes here as a private
    copy. The edge to it is dropped. -/
theorem pickMatchEq : True := by
  have := @Gen.pick.match_1.eq_1.{1}
  trivial

-- A range-less theorem `_private.Demo.GeneratedUse.0.Gen.privF.eq_9`: the name of an
-- equation lemma that this module could realize for the private `privF` of
-- `Demo.Generated`, but its statement does not name `privF`. It is not generated, so
-- the fold does not stop there (issue #170).
open Lean Elab Command in
run_cmd liftCoreM <| addDecl (.thmDecl
  { name := mkPrivateNameCore `Demo.GeneratedUse `Gen.privF.eq_9, levelParams := [],
    type := mkConst ``True, value := mkConst ``Gen.machineTarget })

end Gen
