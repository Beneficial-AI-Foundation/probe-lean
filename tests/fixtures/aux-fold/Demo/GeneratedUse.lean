import Demo.Generated
/-!
Uses the matcher of `Gen.pick` from another module (issue #170). Lean realizes the
matcher's equation lemma here as a private copy,
`_private.Demo.GeneratedUse.0.Gen.pick.match_1.eq_1`. Its parent `Gen.pick.match_1`
is registered in `Demo.Generated`, so the check must read that module's entries.
-/
namespace Gen

/-- Refers to the matcher's equation lemma, which Lean realizes here as a private
    copy. The edge to it is dropped. -/
theorem pickMatchEq : True := by
  have := @Gen.pick.match_1.eq_1.{1}
  trivial

end Gen
