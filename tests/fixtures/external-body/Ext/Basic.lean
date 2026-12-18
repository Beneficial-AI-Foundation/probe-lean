import Ext.Attr

/-! Constants of an ordinary module that the models of `Ext.OkExternal` use. -/

/-- A `def` with a `sorry`: a direct carrier, `unverified`. -/
def holey : Nat := sorry

/-- A lemma a human vouches for (rule 2), with a `sorry` proof and a clean statement:
`trusted`, `["vouched"]`. -/
@[externally_verified] theorem vouched : (2 : Nat) + 2 = 4 := by sorry
