import Merge.FixAdd

/-- Built against the range-less `Merge.Fix.mutual` of `Merge.FixAdd`. -/
theorem fixCaller : True := Merge.Fix.«mutual»

/-- Built against the range-less `Nat.rec.user` of `Merge.FixAdd`. -/
theorem recUserCaller : True := Nat.rec.user
