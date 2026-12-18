/-- A `sorry` theorem that the project's own config lists in `is-hidden` and `is-ignored`. -/
theorem Cfg.bad : (1 : Nat) = 2 := sorry

/-- A clean theorem without a `Source:` line, so `relevant-crate` would mark it irrelevant. -/
theorem Cfg.good : True := trivial
