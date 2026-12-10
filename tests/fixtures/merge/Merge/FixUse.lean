import Merge.FixAdd

/-- Built against the range-less `Merge.Fix.mutual` of `Merge.FixAdd`. -/
theorem fixCaller : True := Merge.Fix.«mutual»

/-- Built against the range-less `Nat.rec.user` of `Merge.FixAdd`. -/
theorem recUserCaller : True := Nat.rec.user

/-- Reaches `Nat.rec.user` through the auxiliary proof `recUserDef._proof_1`. -/
def recUserDef : {x : Nat // True} := ⟨0, And.left ⟨Nat.rec.user, trivial⟩⟩
