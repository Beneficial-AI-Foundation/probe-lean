import Ext.CheatExternal
import Ext.AnyExternal
import Ext.ClaimExternal
import Ext.OkExternal

/-! Callers of the models. -/

/-- Case H: `verified` with `kernel-taint`, `["sorryAx"]`. -/
theorem oneEqTwoH : (1 : Nat) = 2 := cheatModel.down.elim

/-- Case J: `verified` with `kernel-taint`, `["sorryAx"]`. -/
theorem oneEqTwoJ : (1 : Nat) = 2 := anything _

/-- Case K: `verified` with `kernel-taint`, `["sorryAx"]`. -/
theorem oneEqTwoK : (1 : Nat) = 2 := (claim : False).elim

/-- A caller of the clean model: `transitively-verified`, `[]`. -/
theorem viaClean : cleanModel = cleanModel := rfl

/-- A caller of the tainted model: `verified` with `kernel-taint`, `["sorryAx"]`. -/
theorem viaIndirect : indirectModel = indirectModel := rfl

/-- A caller of the model that uses a vouched lemma: `transitively-verified`,
`["vouched"]`. -/
theorem viaUseVouched : useVouched = useVouched := rfl
