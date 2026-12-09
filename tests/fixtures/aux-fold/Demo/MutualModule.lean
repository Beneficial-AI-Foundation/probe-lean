module

/-!
A recursive `mutual` block in a `module` file (issue #172). The bodies are not
exposed, so the exported olean level has no stored body. probe-lean imports at the
private level, which has it.
-/

mutual
public def modEven : Nat → Bool
  | 0 => true
  | n + 1 => modOdd n
termination_by n => n
public def modOdd : Nat → Bool
  | 0 => false
  | n + 1 => modEven n
termination_by n => n
end
