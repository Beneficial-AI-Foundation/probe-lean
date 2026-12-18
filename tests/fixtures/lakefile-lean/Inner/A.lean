-- Decoy (issue #176): Lake compiles src/Lib/Inner/A.lean for `Inner.A`, never this
-- file. `code-path` and `code-text` must not point here.
def innerVal : Nat := 1

theorem inner_thm : innerVal = 2 := sorry
