/-! Case H of issue #182: `PLift False` is a type, not a proposition, so rule 3 labels
the model. Its `sorry` makes it `unverified`. -/

def cheatModel : PLift False := sorry
