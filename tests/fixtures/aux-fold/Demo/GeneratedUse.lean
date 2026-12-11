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

/-- Realizes the equation of the matcher of `Gen.pickD` here, as a private copy. -/
theorem pickDMatchEq : True := by
  have := @Gen.pickD.match_1.eq_1.{1}
  trivial

/-- Documented generated matcher equation, realized in this module: `add_decl_doc`
    gives the private copy a range. It stays generated. -/
add_decl_doc Gen.pickD.match_1.eq_1

-- A range-less theorem `_private.Demo.GeneratedUse.0.Gen.privF.eq_9`: the name of an
-- equation lemma that this module could realize for the private `privF` of
-- `Demo.Generated`, but its statement does not name `privF`. It is not generated, so
-- the fold does not stop there (issue #170).
open Lean Elab Command in
run_cmd liftCoreM <| addDecl (.thmDecl
  { name := mkPrivateNameCore `Demo.GeneratedUse `Gen.privF.eq_9, levelParams := [],
    type := mkConst ``True, value := mkConst ``Gen.machineTarget })

-- `Gen.five.eq_9 : Gen.five = Gen.five` with a range, declared in this module, not
-- in the module of `five`. With the module system, Lean reserves only a private
-- name for an equation of an imported `five` whose body is not exposed, so a human
-- can write this public theorem. It stays an atom (issue #170).
open Lean Elab Command in
run_cmd liftCoreM do
  let ty : Expr := .forallE `x (mkConst ``Nat) (mkConst ``Nat) .default
  addDecl (.thmDecl
    { name := `Gen.five.eq_9, levelParams := [],
      type := mkApp3 (mkConst ``Eq [1]) ty (mkConst ``Gen.five) (mkConst ``Gen.five),
      value := mkApp2 (mkConst ``Eq.refl [1]) ty (mkConst ``Gen.five) })
  addDeclarationRanges `Gen.five.eq_9 { range := default, selectionRange := default }

-- The private form `_private.Demo.GeneratedUse.0.Gen.five.eq_7` with a range. With
-- the module system, Lean 4.36.0 accepts `private theorem fh.eq_9 : fh = fh` in a
-- module that imports an `fh` whose body is not exposed. It stays an atom.
open Lean Elab Command in
run_cmd liftCoreM do
  let ty : Expr := .forallE `x (mkConst ``Nat) (mkConst ``Nat) .default
  let n := mkPrivateNameCore `Demo.GeneratedUse `Gen.five.eq_7
  addDecl (.thmDecl
    { name := n, levelParams := [],
      type := mkApp3 (mkConst ``Eq [1]) ty (mkConst ``Gen.five) (mkConst ``Gen.five),
      value := mkApp2 (mkConst ``Eq.refl [1]) ty (mkConst ``Gen.five) })
  addDeclarationRanges n { range := default, selectionRange := default }

end Gen
