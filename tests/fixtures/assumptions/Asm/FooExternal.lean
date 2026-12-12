import Asm.Basic

/-! A `*External` module: rule 3 trusts every non-proof that rules 1 and 2 do not trust as
a model, but the walks follow its type and value (#182). Its name never enters a set. -/

/-- A hand-written model with `sorry`: `unverified`, `["sorryAx"]`. -/
def ext_add (a b : Nat) : Nat := sorry

/-- A vouched `sorry` about `ext_add`. Its statement names the tainted `ext_add`:
`verified` with `kernel-taint`, `["add_spec", "sorryAx"]`. -/
@[externally_verified] theorem add_spec (a b : Nat) : ext_add a b = ext_add b a := by sorry

/-- A model without its own `sorry` that calls `ext_add`: tainted, `["sorryAx"]`. -/
def mul (a b : Nat) : Nat := ext_add a b

/-- A vouched lemma with a full proof through `add_spec`. Its statement names the
tainted `mul`. The proof reaches `sorryAx` through `add_spec`, so the lemma's own name
is added: `["add_spec", "mul_spec", "sorryAx"]`. -/
@[externally_verified] theorem mul_spec (a b : Nat) : mul a b = mul b a := add_spec a b

/-- Not trusted (a theorem): `["add_spec", "mul_spec", "sorryAx"]`. -/
theorem caller_spec (a b : Nat) : mul a b = mul b a := mul_spec a b

/-- An External def without axioms: `[]`. -/
def ext_id (a : Nat) : Nat := a

/-- A rule-3 `opaque` whose value holds `sorry`: `unverified`, `["sorryAx"]`. -/
opaque extOpaque : Nat → Nat := fun _ => sorry

/-- A trusted inductive whose constructor type rests on the unexcused `holeyDef`:
`verified` with `kernel-taint`, `["sorryAx"]`. -/
inductive BadBox where
  | mk (h : holeyDef = 0)

mutual
/-- Trusted inductives in one kernel cycle (each names the other through its
constructors) that reach the axiom `T`: `["T"]` each. -/
inductive EvenE where
  | zero
  | succ (o : OddE)
/-- See `EvenE`. -/
inductive OddE where
  | succ (e : EvenE) (t : T)
end
