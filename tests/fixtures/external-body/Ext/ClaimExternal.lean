/-! Case K of issue #182: `Claim` is `False`, and its sort `PropAlias` is `Prop`. After
the last line `PropAlias` is irreducible, the proof test (`Meta.isProp`) cannot see
that `claim` is a proof, and rule 3 labels it. Its `sorry` makes it `unverified`.
`PropAlias` and `Claim` are clean models: `trusted`. -/

def PropAlias : Type := Prop

def Claim : PropAlias := False

def claim : Claim := sorry

attribute [irreducible] PropAlias
