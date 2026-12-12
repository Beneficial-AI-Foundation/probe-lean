/-!
Rule 3 of the trusted base: a non-proof declared in a `*External` module is
trusted (reason `external`); theorems, and any other declaration whose type is a
proposition, are not. The walk follows the body of a model too (issue #182), so the
models here have clean bodies. `tests/fixtures/external-body` covers models with a
`sorry` body.
-/

/-- Trusted by the module convention: a model with a clean body. -/
def externalOp : Nat := 42

/-- Its statement names the trusted `externalOp`: clean modulo the trusted base. -/
theorem usesExternal : externalOp = externalOp := rfl

/-- A theorem in an `External` module gets its normal status: `unverified`. -/
theorem extThm : (0 : Nat) < 1 := by sorry

/-- A proof in disguise: a `def` whose *type* is a proposition. Rule 3 excludes it, since
the convention trusts models of external functions and types, not admitted facts:
`unverified`. -/
def admittedFact : (0 : Nat) < 1 := by sorry

/-- A Prop-*valued* definition — its type is `Prop`, which is not itself a
proposition — is a model like any other: `trusted`. -/
def externalPred : Prop := True

/-- A model structure. Its type, constructor and data field are trusted by the module
convention. The projection of its Prop field is a proof (Lean compiles it as a
theorem, its kind is `projection`), so it gets its normal status (issue #115). -/
structure ExtBundle where
  val : Nat
  pos : 0 < val
