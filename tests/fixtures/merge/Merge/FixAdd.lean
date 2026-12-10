import Lean

/-!
A merged `.mutual` name (issue #135). This module adds `Merge.Fix.mutual` with
`addDecl` and no declaration range, the shape of a generated `partial_fixpoint` body.
`Merge.FixRestate` states the same theorem in source, with a range. In the merged
environment this module owns the name, but `extract` emits the atom from
`Merge.FixRestate`. So an edge to it does not dangle and must stay. Lean's importer
merges only theorems, so the constant is a theorem here.
-/

open Lean Elab Command in
run_cmd liftCoreM <| addDecl (.thmDecl
  { name := `Merge.Fix.mutual, levelParams := [], type := mkConst ``True,
    value := mkConst ``True.intro })

-- The same shape under a generated parent (the recursor `Nat.rec`). The name rules of
-- `generatedKind` apply only without a range, so `extract` must decide with the range
-- of the selected `Merge.FixRestate` (issue #170).
/-- The proof of the range-less `Nat.rec.user` below. The fold must not reach it
through `Nat.rec.user`, which `extract` emits as an atom. -/
theorem recUserTarget : True := True.intro

open Lean Elab Command in
run_cmd liftCoreM <| addDecl (.thmDecl
  { name := `Nat.rec.user, levelParams := [], type := mkConst ``True,
    value := mkConst ``recUserTarget })
