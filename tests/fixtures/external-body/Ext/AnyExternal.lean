/-! Case J of issue #182: the type `(α : Sort u) → α` is not a proposition for every
`u`, so rule 3 labels the model. At `u = 0` it proves every proposition. Its `sorry`
makes it `unverified`. -/

def anything.{u} (α : Sort u) : α := sorry
