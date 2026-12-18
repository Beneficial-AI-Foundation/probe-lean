import Lean
/-!
Generated-declaration fixtures (issue #170). probe-lean imports with
`loadExts := false`, so the matcher, auxiliary-recursor and `noConfusion` records
must come from the per-module extension entries. Every declaration here is
sorry-free and untrusted. `AuxFoldCheck.lean` asserts the atoms and the edges.
-/
namespace Gen

def pick (n : Option Nat) (m : Nat) : Nat :=
  match n, m with
  | some k, 0 => k
  | _, _ => 1

structure Point where
  x : Nat
  y : Nat

/-- Not a structure: its constructor `Box.mk` stays an edge. -/
inductive Box where
  | mk (n : Nat)

/-- Five equations: `five.eq_5` is generated. The old suffix list stopped at `eq_3`. -/
def five : Nat → Nat
  | 0 => 0
  | 1 => 1
  | 2 => 2
  | 3 => 3
  | _ => 4

/-- Human-written declarations whose names end like generated ones. -/
def Holder.mk : Nat := 1
def Holder.elim : Nat := 2
theorem Holder.bar.inj : True := trivial
def Point.mk.foo : Nat := 0
theorem Box.rec.user : True := trivial

/-- Lean makes no `ctorIdx` for a `Prop`-valued inductive, so this one is written. -/
inductive Token : Prop
  | tok
theorem Token.ctorIdx : True := trivial

/-- References each kind once. Kept edges: `Holder.mk`, `Holder.elim`,
    `Holder.bar.inj`, `Box.rec.user`, `Token.ctorIdx`, `Box.mk`, `False.elim`.
    Dropped edges: `Point.mk`, `five.eq_5`. -/
theorem useAll (h : False) :
    Holder.mk + Holder.elim = 3 ∧ (Box.mk 1 = Box.mk 1) ∧ (Point.mk 1 2).x = 1 ∧
      five 4 = 4 ∧ True ∧ True ∧ True ∧ (1 = 2) := by
  refine ⟨rfl, rfl, rfl, five.eq_5 4 (by omega) (by omega) (by omega) (by omega),
    Holder.bar.inj, Box.rec.user, Token.ctorIdx, ?_⟩
  exact False.elim h

theorem useCongr (a b : Nat) (h : a = b) : Point.mk a 0 = Point.mk b 0 :=
  Point.mk.congr_simp a b h 0 0 rfl

/-- A recursive inductive predicate. Lean makes `Ev.below` without a tag. -/
inductive Ev : Nat → Prop
  | zero : Ev 0
  | step (n : Nat) : Ev n → Ev (n + 2)

/-- Documented generated `below`: `add_decl_doc` gives it a range, and it stays generated. -/
add_decl_doc Ev.below

/-- A non-recursive predicate: Lean makes no `below` for it. -/
inductive Flag : Nat → Prop
  | on : Flag 0

/-- A hand-written lookalike of a `below` inductive. It stays an atom and an edge. -/
inductive Flag.below : Prop
  | mk

theorem useBelow (_h : @Ev.below (fun _ _ => True) 0 Ev.zero) (_f : Flag.below) : True :=
  trivial

/-- A recursive definition. `add_decl_doc` realizes `gsize.eq_1` and gives it a range
    in the `.olean`. It stays a generated equation lemma. -/
def gsize : List Nat → Nat
  | [] => 0
  | _ :: t => gsize t + 1

/-- Documented equation lemma. -/
add_decl_doc gsize.eq_1

/-- A recursive `class inductive` predicate: Lean makes no `brecOn` for a class, so
    `CP.brecOn` is hand-written. It stays an atom and an edge. -/
class inductive CP : Nat → Prop
  | base : CP 0
  | step (n : Nat) : CP n → CP (n + 1)

inductive CP.below : CP 0 → Prop
  | mk (h : CP 0) : CP.below h

theorem CP.brecOn (h : CP 0) (_ : CP.below h) : CP 0 := h

/-- A hand-written `below` with the binder names and count of a generated one, but
    its `motive` is a `Prop`, not a predicate. It stays an atom. -/
class inductive CQ : Nat → Prop
  | base : CQ 0
  | step (n : Nat) : CQ n → CQ (n + 1)

inductive CQ.below (motive : Prop) (n : Nat) (h : CQ n) : Prop
  | mk : CQ.below motive n h

/-- `sigF.eq_1 : sigF 0 = sigG 0` names `sigG`. `useSig` names only `SigP` and the
    equation lemma, so its edges to `sigF` and `sigG` come from the statement of
    the lemma. -/
def sigG (n : Nat) : Nat := n
def sigF : Nat → Nat
  | 0 => sigG 0
  | n + 1 => sigF n
def SigP : Prop := sigF 0 = sigG 0
theorem useSig : True := (fun (_ : SigP) => trivial) sigF.eq_1

/-- A nested recursive predicate: Lean makes `NP.brecOn_1`, not `NP.brecOn_01`. -/
inductive NP : Prop
  | leaf : NP
  | node : And NP NP → NP

theorem NP.brecOn_01 : True := trivial

/-- A hand-written `early.eq_9` written before `early`. Lean checks only `eq_1`,
    `eq_def` and `eq_unfold` when it declares `early`, so this name is free. -/
theorem early.eq_9 : True := trivial

def early : Nat → Nat
  | 0 => 0
  | n + 1 => n

/-- A definition with a matcher, and a hand-written lookalike of a matcher
    equation. Lean does not reserve it, so it stays an atom. -/
def pickH (n : Nat) : Nat :=
  match n with
  | 0 => 1
  | _ => 2

/-- A matcher whose equation `Demo.GeneratedUse` realizes and documents. -/
def pickD (n : Nat) (m : Option Nat) : Nat :=
  match m, n with
  | some k, 1 => k
  | _, _ => 2

theorem pickH.match_1.eq_unfold : @pickH.match_1.{1} = @pickH.match_1.{1} := rfl

/-- Documented generated matcher equation: Lean stores it as the private
    `_private.Demo.Generated.0.Gen.pickH.match_1.eq_1`, and `add_decl_doc` gives it a
    range. It stays generated. -/
add_decl_doc pickH.match_1.eq_1

/-- A private definition. `Demo.GeneratedUse` adds a range-less theorem
    `_private.Demo.GeneratedUse.0.Gen.privF.eq_9 : True` that does not name it. -/
private def privF : Nat → Nat
  | 0 => 0
  | n + 1 => privF n

theorem useReserved (h : CP 0) (b : CP.below h) :
    gsize [] = 0 ∧ CP 0 ∧ True ∧ True ∧ @pickH.match_1.{1} = @pickH.match_1.{1} :=
  ⟨gsize.eq_1, CP.brecOn h b, NP.brecOn_01, early.eq_9, pickH.match_1.eq_unfold⟩

/-- The dependency under the range-less `Box.rec.machine`. -/
theorem machineTarget : True := trivial

-- A metaprogram adds `Box.rec.machine` under the recursor `Box.rec`, with no
-- declaration range. It is a generated `auxiliary`: the edge to it is dropped, and
-- the fold reaches `machineTarget` through it.
open Lean Elab Command in
run_cmd liftCoreM <| addDecl (.thmDecl
  { name := `Gen.Box.rec.machine, levelParams := [], type := mkConst ``True,
    value := mkConst `Gen.machineTarget })

theorem useMachine : True := Box.rec.machine

end Gen
