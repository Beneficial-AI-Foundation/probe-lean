/-! A module name that ends with `External` but is not `FunsExternal` or
`TypesExternal`: rule 3 does not apply, so the `sorry` is not excused (#185). -/

namespace Toy

/-- A `sorry` model in a module rule 3 does not accept: `unverified`. -/
def b : Nat := sorry

end Toy
