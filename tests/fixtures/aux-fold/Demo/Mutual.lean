/-!
Recursive `mutual` blocks (issue #172). Lean compiles a recursive block into one hidden
function and makes each function a wrapper around it, so a call from one function to
another in the block names no sibling in the compiled code. `extract` adds the
constants of the source body that Lean stores for the equation lemmas.
-/

def mutLeafA (n : Nat) : Nat := n + 1
def mutLeafB (n : Nat) : Nat := n + 2
def mutLeafC (n : Nat) : Nat := n + 3

-- Well-founded recursion: Lean packs the block into `wfEven._mutual`.
mutual
def wfEven : Nat → Bool
  | 0 => mutLeafA 0 == 1
  | n + 1 => wfOdd n
termination_by n => n
def wfOdd : Nat → Bool
  | 0 => mutLeafB 0 == 2
  | n + 1 => wfEven n
termination_by n => n
end

-- Structural recursion: Lean compiles the block through `Nat.brecOn`.
mutual
def stEven : Nat → Nat
  | 0 => mutLeafA 0
  | n + 1 => stOdd n
termination_by structural n => n
def stOdd : Nat → Nat
  | 0 => mutLeafB 0
  | n + 1 => stEven n + mutLeafC n
termination_by structural n => n
end

/-- A lemma that only the termination proof of `wfHalf` uses. -/
theorem mutHalf_lt (n : Nat) (h : ¬n = 0) : n / 2 < n := by omega

/-- Well-founded recursion with a `decreasing_by` proof that uses a lemma. The compiled
code reaches `mutHalf_lt`. The stored source body does not name it, and `extract` keeps
the edge. -/
def wfHalf (n : Nat) : Nat :=
  if n = 0 then mutLeafA 0 else wfHalf (n / 2) + 1
termination_by n
decreasing_by exact mutHalf_lt n (by assumption)

/-- A `where` helper that is recursive and calls back into its parent's leaf. -/
def whereOuter (n : Nat) : Nat := go n
where
  go : Nat → Nat
    | 0 => mutLeafC 0
    | k + 1 => go k

/-- A nested inductive, for structural recursion over `List MTree`. -/
inductive MTree where
  | node : List MTree → MTree

-- Structural recursion over a nested inductive: one block for the tree and the list.
mutual
def treeSize : MTree → Nat
  | .node ts => mutLeafA (forestSize ts)
def forestSize : List MTree → Nat
  | [] => 0
  | t :: ts => treeSize t + forestSize ts
end

-- A `where` helper inside a block: `lrB.aux` calls back into `lrA`.
mutual
def lrA : Nat → Nat
  | 0 => 0
  | n + 1 => lrB n
def lrB (n : Nat) : Nat := aux n
where
  aux : Nat → Nat
    | 0 => mutLeafB 0
    | k + 1 => lrA k
end

/-- A definition with `sorry`. Only the source body of `ppEven` names it. -/
def mutBad : Nat := sorry

/-- Ignores its first argument. -/
def mutIgnore (_ : Nat) (x : Nat) : Nat := x

/-- A preprocessing lemma for well-founded recursion. It removes `mutBad` from the
compiled code of `ppEven`, but the stored source body still names it. -/
@[wf_preprocess] theorem mutIgnore_bad (x : Nat) : mutIgnore mutBad x = x := rfl

-- The compiled code of this block does not reach `mutBad`, so the kernel walk finds
-- both functions clean. `extract` takes only the names of the block from the stored
-- body, so the graph has no edge to `mutBad` either.
mutual
def ppEven : Nat → Nat
  | 0 => 0
  | n + 1 => mutIgnore mutBad (ppOdd n)
termination_by n => n
def ppOdd : Nat → Nat
  | 0 => 1
  | n + 1 => ppEven n
termination_by n => n
end

/-- A definition with `sorry`. Only the signature of `sigG` uses it. -/
def sigBad : Nat := sorry

/-- `Nat`, written through `sigBad`. -/
def BadNat : Type := (fun _ : Nat => Nat) sigBad

-- A block whose functions differ in taint: the kernel walk finds the `sorry` through
-- the signature of `sigG` only, so `sigF` is clean. `extract` keeps the edge from the
-- tainted `sigG` to `sigF` and drops the edge from the clean `sigF` to `sigG`, so the
-- graph agrees with the walk.
mutual
def sigF (x : Nat) : Nat → Nat
  | 0 => x
  | n + 1 => sigG x n
termination_by structural n => n
def sigG (x : BadNat) : Nat → Nat
  | 0 => x
  | n + 1 => sigF x n
termination_by structural n => n
end
