import Ext.Basic

/-! Models without a `sorry` of their own. -/

/-- A clean model: `trusted`, reason `external`, `[]`. -/
def cleanModel : Nat := 7

/-- A model that reaches a `sorry` through the project `def` `holey`: `verified` with
`kernel-taint`, no `trusted-reason`, `["sorryAx"]`. -/
def indirectModel : Nat := holey + 1

/-- A model that uses a vouched lemma. Rule 2 excuses the lemma's proof: `trusted`,
`["vouched"]`. -/
def useVouched : Nat := (fun (_ : (2 : Nat) + 2 = 4) => 1) vouched
