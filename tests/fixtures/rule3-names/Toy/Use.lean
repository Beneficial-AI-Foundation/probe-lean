import Toy.FunsExternal
import Toy.NotExternal

namespace Toy

/-- Rests on the trusted model `a`: `transitively-verified`. -/
def useA : Nat := a + 1

/-- Rests on the unexcused `sorry` of `b`: `verified` with `status-origin: "kernel-taint"`. -/
def useB : Nat := b + 1

end Toy
