/-- A `sorry` theorem that the project's own config lists in every flag. -/
theorem Cfg.bad : (1 : Nat) = 2 := sorry

/-- A clean theorem without a `Source:` line, so `relevant-crate` would mark it irrelevant. -/
theorem Cfg.good : True := trivial
