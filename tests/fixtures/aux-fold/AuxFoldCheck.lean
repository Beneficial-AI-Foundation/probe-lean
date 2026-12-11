/-
  End-to-end assertions for the auxiliary-dependency fold (issue #99).

  Run from this directory, *after* `probe-lean extract .`:

      lake env lean --run AuxFoldCheck.lean

  It is not part of the `Demo` library (that globs `Demo.lean` and `Demo/**`),
  so `lake build` never elaborates it.

  Two halves, and the first is the point:

  1. **Precondition.** The test asserts that the auxiliary actually exists and
     that the edge really is hidden behind it. Whether Lean abstracts a proof
     obligation depends on the elaborator: `⟨3, sorried_bound 3⟩` abstracts on
     v4.28.0-rc1 but need not on every release. Without this half the second
     half silently degrades into testing a direct dependency that was never
     lost in the first place.
  2. **Extract output.** The recovered edge appears, the contaminated hosts drop
     from `transitively-verified` to `verified`, the direct-edge control is
     unaffected, and the clean auxiliary does not contaminate its host.

  `verified` is the assertion, not "agrees with `check-axioms`": `verified` is
  the locally-verified-but-contaminated state, which is all the fold buys. It
  does not make `verification-status` sound.
-/
import Lean
import Demo

open Lean

def valueOf : ConstantInfo → Option Expr
  | .defnInfo v   => some v.value
  | .thmInfo v    => some v.value
  | .opaqueInfo v => some v.value
  | _             => none

def usedConsts (ci : ConstantInfo) : Array Name :=
  ci.type.getUsedConstants ++ (valueOf ci).elim #[] Expr.getUsedConstants

/-- Independent of `ProbeLean.isInternalName` on purpose: this script is the
oracle, so it must not share the predicate it is checking. `_proof_N`,
`match_N` and friends all carry a `._` component. -/
def looksAuxiliary (n : Name) : Bool := (n.toString.splitOn "._").length > 1

abbrev Failures := IO.Ref (Array String)

def check (fs : Failures) (name : String) (ok : Bool) : IO Unit := do
  if ok then IO.println s!"  ✓ {name}"
  else
    IO.println s!"  ✗ {name}"
    fs.modify (·.push name)

/-- Whether `n` reaches `sorried_bound` through auxiliary constants only.

Carries a visited set: without one, a cycle among `._`-named constants would
loop forever, and since this runs as a CI step the failure mode would be a hung
job rather than a red build. -/
partial def reachesViaAux (env : Environment) (seen : Std.HashSet Name) (n : Name) : Bool :=
  if seen.contains n then false else
  let seen := seen.insert n
  match env.find? n with
  | none => false
  | some ci => (usedConsts ci).any fun d =>
      d == `sorried_bound || (looksAuxiliary d && reachesViaAux env seen d)

/-- The auxiliaries `host` references directly that reach `sorried_bound`.

Returned as a list rather than collapsed to a `Bool` so the shared-auxiliary
precondition below can compare two hosts' sets. `#[]` for a name the environment
does not have, which the `exists` check reports separately. -/
def hidingAuxes (env : Environment) (host : Name) : Array Name :=
  match env.find? host with
  | none => #[]
  | some ci => (usedConsts ci).filter fun d =>
      looksAuxiliary d && reachesViaAux env {} d

/-- The last name component is `mutual`. -/
def isMutualName (n : Name) : Bool := match n with
  | .str _ "mutual" => true
  | _ => false

/-- Precondition for recursive `mutual` blocks (issue #172, `Demo/Mutual.lean`): the
compiled code does not name the other function of the block. Without this the output
checks below pass without testing anything. -/
def checkMutualPrecondition (fs : Failures) (env : Environment) : IO Unit := do
  IO.println "Precondition: compiled mutual blocks do not name the other function"
  for (host, sibling) in [(`wfEven, `wfOdd), (`wfOdd, `wfEven), (`stEven, `stOdd),
      (`treeSize, `forestSize), (`lrA, `lrB), (`lrB.aux, `lrA), (`fpEv, `fpOd),
      (`ppEven, `ppOdd), (`modEven, `modOdd)] do
    check fs s!"compiled {host} does not name {sibling}"
      (!((env.find? host).elim #[] usedConsts).contains sibling)
  -- Lean 4.28 to 4.36 abstract the termination proof into `wfHalf._proof_1`,
  -- 4.37 keeps it inline. Either way only the compiled code reaches `mutHalf_lt`.
  check fs "the stored body of wfHalf does not name mutHalf_lt"
    ((Elab.WF.eqnInfoExt.find? env `wfHalf).any fun i =>
      !i.value.getUsedConstants.contains `mutHalf_lt)
  -- `@[wf_preprocess] mutIgnore_bad` removes `mutBad` from the compiled code only.
  check fs "the compiled ppEven block does not reach mutBad"
    (!((env.find? `ppEven._mutual).elim #[] usedConsts).contains `mutBad)
  check fs "the stored source body of ppEven names mutBad"
    ((Elab.WF.eqnInfoExt.find? env `ppEven).any (·.value.getUsedConstants.contains `mutBad))

/-- Precondition for the generated `partial_fixpoint` bodies (issue #135,
`Demo/Fixpoint.lean`). If Lean stops creating `.mutual` constants for these shapes,
the output checks below pass without testing anything. -/
def checkFixpointPrecondition (fs : Failures) (env : Environment) : IO Unit := do
  IO.println "Precondition: partial_fixpoint wrappers reference a generated .mutual body"
  for host in [`fpEv, `fpOd] do
    let direct := (env.find? host).elim #[] usedConsts
    check fs s!"{host} references fpEv.mutual" (direct.contains `fpEv.mutual)
    check fs s!"{host} does not reference fpHelper directly" (!direct.contains `fpHelper)
  for body in [`fpEv.mutual, `fpLoop.mutual] do
    check fs s!"{body} exists with no declaration range"
      ((env.find? body).isSome && (declRangeExt.find? env body).isNone)
  let evBody := (env.find? `fpEv.mutual).elim #[] usedConsts
  check fs "fpEv.mutual references fpHelper and fpOther"
    (evBody.contains `fpHelper && evBody.contains `fpOther)
  check fs "fpLoop references fpLoop.mutual"
    ((env.find? `fpLoop).elim #[] usedConsts |>.contains `fpLoop.mutual)
  check fs "the control fpLoop2 has no .mutual body"
    ((env.find? `fpLoop2.mutual).isNone)
  check fs "the hand-written Demo.User.mutual has a declaration range"
    ((declRangeExt.find? env `Demo.User.mutual).isSome)

/-- Precondition for the generated-declaration fixtures (issue #170,
`Demo/Generated.lean`, `Demo/GeneratedUse.lean`): the generated names exist without
a declaration range, the hand-written lookalikes have one, and the hosts reference
them. Without this half the output checks could pass on names Lean never made. -/
def checkGeneratedPrecondition (fs : Failures) (env : Environment) : IO Unit := do
  IO.println "Precondition: generated declarations and hand-written lookalikes"
  let privEq := mkPrivateNameCore `Demo.GeneratedUse `Gen.pick.match_1.eq_1
  for g in [`Gen.five.eq_5, `Gen.Point.mk.congr_simp, `Gen.pick.match_1, privEq] do
    check fs s!"{g} exists with no declaration range"
      ((env.find? g).isSome && (declRangeExt.find? env g).isNone)
  check fs "Gen.pick.match_1 is declared in Demo.Generated, not where its equation is"
    ((env.getModuleIdxFor? `Gen.pick.match_1).bind (env.allImportedModuleNames[·.toNat]?)
      == some `Demo.Generated &&
     (env.getModuleIdxFor? privEq).bind (env.allImportedModuleNames[·.toNat]?)
      == some `Demo.GeneratedUse)
  for h in [`Gen.Holder.mk, `Gen.Holder.elim, `Gen.Holder.bar.inj, `Gen.Point.mk.foo,
      `Gen.Box.rec.user, `Gen.Token.ctorIdx] do
    check fs s!"{h} has a declaration range" (declRangeExt.find? env h).isSome
  let uses (host d : Name) := ((env.find? host).elim #[] usedConsts).contains d
  for d in [`Gen.five.eq_5, `Gen.Point.mk, `Gen.Box.mk, `Gen.Holder.mk, `Gen.Box.rec.user,
      `Gen.Token.ctorIdx, `False.elim] do
    check fs s!"Gen.useAll references {d}" (uses `Gen.useAll d)
  check fs "Gen.pickMatchEq references the private matcher equation"
    (uses `Gen.pickMatchEq privEq)
  check fs "Gen.useCongr references Gen.Point.mk.congr_simp"
    (uses `Gen.useCongr `Gen.Point.mk.congr_simp)
  check fs "Gen.Ev.below and Gen.Flag.below have a declaration range"
    ((declRangeExt.find? env `Gen.Ev.below).isSome && (declRangeExt.find? env `Gen.Flag.below).isSome)
  check fs "Gen.useBelow references Gen.Ev.below and Gen.Flag.below"
    (uses `Gen.useBelow `Gen.Ev.below && uses `Gen.useBelow `Gen.Flag.below)
  check fs "the documented Gen.gsize.eq_1 has a declaration range"
    (declRangeExt.find? env `Gen.gsize.eq_1).isSome
  check fs "Gen.useReserved references gsize.eq_1, CP.brecOn and NP.brecOn_01"
    (uses `Gen.useReserved `Gen.gsize.eq_1 && uses `Gen.useReserved `Gen.CP.brecOn &&
      uses `Gen.useReserved `Gen.NP.brecOn_01)
  check fs "Gen.Box.rec.machine has no declaration range and refers to Gen.machineTarget"
    ((declRangeExt.find? env `Gen.Box.rec.machine).isNone &&
     uses `Gen.Box.rec.machine `Gen.machineTarget && uses `Gen.useMachine `Gen.Box.rec.machine)
  -- The records that make the private copy a `member` after import: its parent is a
  -- registered matcher in the entries of `Demo.Generated`, and its last part is `eq_N`.
  let genIdx := env.allImportedModuleNames.idxOf? `Demo.Generated
  check fs "Gen.pick.match_1 is in the matcher entries of Demo.Generated"
    (genIdx.any fun i => (Meta.Match.Extension.extension.getModuleEntries env i).any
      (·.name == `Gen.pick.match_1))
  check fs "the private matcher equation ends in eq_N"
    (match privEq with | .str _ s => Meta.isEqnReservedNameSuffix s | _ => false)

def checkPrecondition (fs : Failures) : IO Unit := do
  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Demo }] {} (level := OLeanLevel.private)
  IO.println "Precondition: the edge is hidden behind an auxiliary"
  for host in [`tacticUse, `atomicUse] do
    match env.find? host with
    | none => check fs s!"{host} exists" false
    | some ci =>
      let direct := usedConsts ci
      check fs s!"{host} has no direct edge to sorried_bound"
        (!direct.contains `sorried_bound)
      check fs s!"{host} references an auxiliary that reaches sorried_bound"
        (!(hidingAuxes env host).isEmpty)
  -- The shared-auxiliary case, which `Demo/Basic.lean` documents as the reason
  -- `atomicUse` exists: both hosts must hide the edge behind the *same*
  -- auxiliary, so the fold has to attribute one auxiliary to two hosts by who
  -- references it rather than by its name prefix. Asserting only that each host
  -- has *some* hiding auxiliary passes just as happily when Lean emits two
  -- separate ones — and then the fixture silently stops covering sharing, the
  -- same way it would silently stop covering abstraction without the checks
  -- above. Whether the proof terms stay identical enough to share is an
  -- elaborator decision, so it needs asserting, not assuming.
  let tacticAuxes := hidingAuxes env `tacticUse
  let atomicAuxes := hidingAuxes env `atomicUse
  IO.println s!"  (hiding auxiliaries: tacticUse {tacticAuxes}, atomicUse {atomicAuxes})"
  check fs "tacticUse and atomicUse hide the edge behind the same auxiliary"
    (tacticAuxes.any atomicAuxes.contains)
  match env.find? `theoremUse with
  | none => check fs "theoremUse exists" false
  | some ci =>
    check fs "theoremUse keeps its direct edge to sorried_bound"
      ((usedConsts ci).contains `sorried_bound)
  match env.find? `cleanUse with
  | none => check fs "cleanUse exists" false
  | some ci =>
    let direct := usedConsts ci
    check fs "cleanUse references an auxiliary"
      (direct.any looksAuxiliary)
    check fs "cleanUse's auxiliary does not reach sorried_bound"
      (!direct.any fun d => looksAuxiliary d && reachesViaAux env {} d)
  checkFixpointPrecondition fs env
  checkMutualPrecondition fs env
  checkGeneratedPrecondition fs env

/-- The extract artifact under `.verilib/probes/`, and only if there is exactly
one. The filename embeds the git commit (`lean_demo_<sha>.json`), so a leftover
artifact from an earlier run would otherwise be picked silently and the check
would assert on the wrong output.

Matched on the `lean_` prefix, not just the `.json` extension: `.verilib/probes/`
is also where a project's own `config.json` lives (`ProbeLean/Atomize.lean`), so
giving this fixture a config — the way a test for the `is-hidden` / `is-ignored`
filtering would — must not make the directory look like it holds two artifacts. -/
def findArtifact (fs : Failures) : IO (Option System.FilePath) := do
  let dir : System.FilePath := ".verilib/probes"
  if !(← dir.pathExists) then
    check fs s!"{dir} exists (run `probe-lean extract .` first)" false
    return none
  let entries ← dir.readDir
  let jsons := (entries.filter fun e =>
    e.fileName.startsWith "lean_" && e.fileName.endsWith ".json").map (·.path)
  if jsons.size == 1 then return jsons[0]?
  check fs s!"exactly one lean_*.json artifact under {dir} (found {jsons.size}: \
    {jsons.map (·.fileName)}) — remove stale ones" false
  return none

def atomField (data : Json) (atom field : String) : Option Json :=
  (data.getObjVal? atom >>= (·.getObjVal? field)).toOption

def statusOf (data : Json) (atom : String) : Option String :=
  atomField data atom "verification-status" >>= (·.getStr?.toOption)

def kindOf (data : Json) (atom : String) : Option String :=
  atomField data atom "kind" >>= (·.getStr?.toOption)

def depsOf (data : Json) (atom field : String) : Array String :=
  match atomField data atom field with
  | some j => match j.getArr? with
    | .ok arr => arr.filterMap (·.getStr?.toOption)
    | .error _ => #[]
  | none => #[]

/-- Output checks for the generated `partial_fixpoint` bodies (issue #135). -/
def checkFixpointOutput (fs : Failures) (data : Json) : IO Unit := do
  IO.println ""
  IO.println "Extract output: generated .mutual bodies are folded, not listed"
  for host in ["probe:fpEv", "probe:fpOd", "probe:fpLoop"] do
    let term := depsOf data host "term-dependencies"
    check fs s!"{host} lists fpHelper and fpOther in term-dependencies"
      (term.contains "probe:fpHelper" && term.contains "probe:fpOther")
  check fs "the control fpLoop2 lists fpHelper"
    ((depsOf data "probe:fpLoop2" "term-dependencies").contains "probe:fpHelper")
  let generated := ["probe:fpEv.mutual", "probe:fpLoop.mutual"]
  let arrays := ["dependencies", "type-dependencies", "term-dependencies",
    "type-dependencies-external", "term-dependencies-external"]
  let .ok obj := data.getObj? | check fs "data is an object" false
  for g in generated do
    check fs s!"{g} is not an atom" (data.getObjVal? g).toOption.isNone
  let mut listing : Array String := #[]
  let mut unionOk := true
  for ⟨atom, _⟩ in obj.toArray do
    if arrays.any fun f => (depsOf data atom f).any generated.contains then
      listing := listing.push atom
    let union := depsOf data atom "type-dependencies" ++ depsOf data atom "term-dependencies"
    let deps := depsOf data atom "dependencies"
    if !(deps.all union.contains && union.all deps.contains) then unionOk := false
  check fs s!"no atom lists a generated .mutual body (found in {listing})" listing.isEmpty
  check fs "every atom's dependencies is the union of its type and term arrays" unionOk
  check fs "fpEv_mutual_type has no .mutual name in type-dependencies"
    (!(depsOf data "probe:fpEv_mutual_type" "type-dependencies").any (·.endsWith ".mutual"))
  check fs "fpEv_mutual_type lists fpHelper in term-dependencies"
    ((depsOf data "probe:fpEv_mutual_type" "term-dependencies").contains "probe:fpHelper")
  check fs "the hand-written Demo.User.mutual is an atom"
    (data.getObjVal? "probe:Demo.User.mutual").toBool
  check fs "user_mutual_some lists Demo.User.mutual"
    ((depsOf data "probe:user_mutual_some" "dependencies").contains "probe:Demo.User.mutual")

/-- Output checks for recursive `mutual` blocks (issue #172): each function lists the
functions of the block that it calls, from the stored source body. Nothing is lost. -/
def checkMutualOutput (fs : Failures) (data : Json) : IO Unit := do
  IO.println ""
  IO.println "Extract output: functions of a recursive block list the ones they call"
  for (host, callee) in [("wfEven", "wfOdd"), ("wfOdd", "wfEven"), ("stEven", "stOdd"),
      ("stOdd", "stEven"), ("treeSize", "forestSize"), ("forestSize", "treeSize"),
      ("lrA", "lrB"), ("lrB", "lrB.aux"), ("lrB.aux", "lrA"), ("fpEv", "fpOd"),
      ("fpOd", "fpEv"), ("ppEven", "ppOdd"), ("modEven", "modOdd"), ("modOdd", "modEven")] do
    let term := depsOf data s!"probe:{host}" "term-dependencies"
    check fs s!"{host} lists {callee} in term-dependencies" (term.contains s!"probe:{callee}")
    check fs s!"{host} lists {callee} in dependencies"
      ((depsOf data s!"probe:{host}" "dependencies").contains s!"probe:{callee}")
    check fs s!"{host} has no {callee} in type-dependencies"
      (!(depsOf data s!"probe:{host}" "type-dependencies").contains s!"probe:{callee}")
  -- The block-wide edges from the fold stay: nothing is removed.
  check fs "wfEven keeps mutLeafB, which only wfOdd calls"
    ((depsOf data "probe:wfEven" "term-dependencies").contains "probe:mutLeafB")
  check fs "wfHalf keeps mutHalf_lt, which only its termination proof uses"
    ((depsOf data "probe:wfHalf" "term-dependencies").contains "probe:mutHalf_lt")
  for host in ["wfHalf", "forestSize", "whereOuter.go"] do
    check fs s!"{host} does not list itself"
      (!(depsOf data s!"probe:{host}" "dependencies").contains s!"probe:{host}")
  check fs "the non-recursive whereOuter lists whereOuter.go"
    ((depsOf data "probe:whereOuter" "term-dependencies").contains "probe:whereOuter.go")
  -- Only the names of the block come from the stored body: no edge to what the
  -- compiled code does not reach.
  for dep in ["mutBad", "mutIgnore"] do
    check fs s!"ppEven does not list {dep}"
      (!(depsOf data "probe:ppEven" "dependencies").contains s!"probe:{dep}")
  check fs "mutBad is unverified" (statusOf data "probe:mutBad" == some "unverified")
  -- A block whose functions differ in taint: an edge to a tainted function is kept
  -- only from a tainted one.
  check fs "sigF is transitively-verified and sigG is tainted"
    (statusOf data "probe:sigF" == some "transitively-verified" &&
      statusOf data "probe:sigG" == some "verified")
  check fs "the clean sigF does not list the tainted sigG"
    (!(depsOf data "probe:sigF" "dependencies").contains "probe:sigG")
  check fs "the tainted sigG lists sigF"
    ((depsOf data "probe:sigG" "term-dependencies").contains "probe:sigF")
  for host in ["wfEven", "stEven", "treeSize", "lrA", "wfHalf", "ppEven", "modEven"] do
    check fs s!"{host} is transitively-verified"
      (statusOf data s!"probe:{host}" == some "transitively-verified")
/-- Output checks for generated declarations (issue #170). `extract` reads Lean's
records from the module entries here, as on a real project. -/
def checkGeneratedOutput (fs : Failures) (data : Json) : IO Unit := do
  IO.println ""
  IO.println "Extract output: generated declarations are dropped, lookalikes kept"
  for (atom, kind) in [("probe:Gen.Holder.mk", "def"), ("probe:Gen.Holder.elim", "def"),
      ("probe:Gen.Holder.bar.inj", "theorem"), ("probe:Gen.Point.mk.foo", "def"),
      ("probe:Gen.Box.rec.user", "theorem"), ("probe:Gen.Token.ctorIdx", "theorem")] do
    check fs s!"{atom} is an atom of kind {kind}" (kindOf data atom == some kind)
  let .ok obj := data.getObj? | check fs "data is an object" false
  let generated (s : String) :=
    s.endsWith "match_1" || s.endsWith ".eq_5" || s.endsWith "congr_simp" ||
    s.endsWith "match_1.eq_1" || s == "probe:Gen.Point.mk"
  let arrays := ["dependencies", "type-dependencies", "term-dependencies",
    "type-dependencies-external", "term-dependencies-external"]
  let atoms := obj.toArray.map (·.1)
  check fs "no generated Gen declaration is an atom"
    (!atoms.any fun a => a.startsWith "probe:Gen." && generated a)
  check fs "no atom lists a generated Gen declaration"
    (!atoms.any fun a => arrays.any fun f =>
      (depsOf data a f).any fun d => d.startsWith "probe:Gen." && generated d)
  check fs "Gen.useAll lists exactly the hand-written project names and Box.mk"
    (depsOf data "probe:Gen.useAll" "dependencies" ==
      #["probe:Gen.Box", "probe:Gen.Box.mk", "probe:Gen.Box.rec.user",
        "probe:Gen.Holder.bar.inj", "probe:Gen.Holder.elim", "probe:Gen.Holder.mk",
        "probe:Gen.Point.x", "probe:Gen.Token.ctorIdx", "probe:Gen.five"])
  check fs "Gen.useAll keeps the external edges to False.elim and And.intro"
    (let ext := depsOf data "probe:Gen.useAll" "term-dependencies-external"
     ext.contains "probe:False.elim" && ext.contains "probe:And.intro")
  check fs "Gen.pickMatchEq is an atom of kind theorem"
    (kindOf data "probe:Gen.pickMatchEq" == some "theorem")
  check fs "Gen.pickMatchEq has no project dependency"
    (depsOf data "probe:Gen.pickMatchEq" "dependencies").isEmpty
  let privEq := "probe:_private.Demo.GeneratedUse.0.Gen.pick.match_1.eq_1"
  check fs "no array of Gen.pickMatchEq lists the private matcher equation"
    (!arrays.any fun f => (depsOf data "probe:Gen.pickMatchEq" f).contains privEq)
  check fs "the private matcher equation is not an atom" (data.getObjVal? privEq).toOption.isNone
  check fs "Gen.useMachine reaches Gen.machineTarget through the range-less Box.rec.machine"
    (depsOf data "probe:Gen.useMachine" "dependencies" == #["probe:Gen.machineTarget"])
  check fs "the documented Gen.Ev.below is not an atom"
    (data.getObjVal? "probe:Gen.Ev.below").toOption.isNone
  check fs "the hand-written Gen.Flag.below is an atom of kind inductive"
    (kindOf data "probe:Gen.Flag.below" == some "inductive")
  check fs "Gen.useBelow lists Gen.Flag.below and not Gen.Ev.below"
    (let deps := depsOf data "probe:Gen.useBelow" "dependencies"
     deps.contains "probe:Gen.Flag.below" && !deps.contains "probe:Gen.Ev.below")
  check fs "the hand-written Gen.CP.below is an atom of kind inductive"
    (kindOf data "probe:Gen.CP.below" == some "inductive")
  check fs "the documented private matcher equation of Gen.pickH is not an atom"
    (data.getObjVal? "probe:_private.Demo.Generated.0.Gen.pickH.match_1.eq_1").toOption.isNone
  check fs "the documented Gen.gsize.eq_1 is not an atom"
    (data.getObjVal? "probe:Gen.gsize.eq_1").toOption.isNone
  for atom in ["probe:Gen.CP.brecOn", "probe:Gen.NP.brecOn_01", "probe:Gen.early.eq_9",
      "probe:Gen.pickH.match_1.eq_unfold"] do
    check fs s!"the hand-written {atom} is an atom of kind theorem"
      (kindOf data atom == some "theorem")
  check fs "Gen.useReserved lists the hand-written lookalikes and not gsize.eq_1"
    (let deps := depsOf data "probe:Gen.useReserved" "dependencies"
     deps.contains "probe:Gen.CP.brecOn" && deps.contains "probe:Gen.NP.brecOn_01" &&
       deps.contains "probe:Gen.early.eq_9" &&
       deps.contains "probe:Gen.pickH.match_1.eq_unfold" &&
       !deps.contains "probe:Gen.gsize.eq_1")
  check fs "Gen.five.eq_9 from another module with a range is an atom of kind theorem"
    (kindOf data "probe:Gen.five.eq_9" == some "theorem")
  check fs "the documented matcher equation of Gen.pickD realized in Demo.GeneratedUse is not an atom"
    (data.getObjVal? "probe:_private.Demo.GeneratedUse.0.Gen.pickD.match_1.eq_1").toOption.isNone
  check fs "the private Gen.five.eq_7 from another module with a range is an atom"
    (kindOf data "probe:_private.Demo.GeneratedUse.0.Gen.five.eq_7" == some "theorem")
  check fs "the hand-written Gen.CQ.below is an atom of kind inductive"
    (kindOf data "probe:Gen.CQ.below" == some "inductive")
  check fs "Gen.useSig lists SigP, sigF and sigG from the statement of sigF.eq_1"
    (let deps := depsOf data "probe:Gen.useSig" "dependencies"
     deps.contains "probe:Gen.SigP" && deps.contains "probe:Gen.sigF" &&
       deps.contains "probe:Gen.sigG" && !deps.contains "probe:Gen.sigF.eq_1")
  check fs "Gen.Box.rec.machine is not an atom"
    (data.getObjVal? "probe:Gen.Box.rec.machine").toOption.isNone
  check fs "Gen.useCongr reaches Gen.Point through the folded congr_simp"
    (depsOf data "probe:Gen.useCongr" "dependencies" == #["probe:Gen.Point"])

def checkExtractOutput (fs : Failures) : IO Unit := do
  IO.println ""
  IO.println "Extract output: the recovered edge and its status consequence"
  let some path ← findArtifact fs | return ()
  IO.println s!"  (artifact: {path})"
  let contents ← IO.FS.readFile path
  let .ok json := Json.parse contents
    | check fs "artifact parses as JSON" false
  let .ok data := json.getObjVal? "data"
    | check fs "artifact has a data object" false
  -- The fold case: the hidden edge is recovered, in the term bucket (the
  -- auxiliary occurred in the value), and the host loses transitive verification.
  for host in ["probe:tacticUse", "probe:atomicUse"] do
    check fs s!"{host} term-dependencies gained sorried_bound"
      ((depsOf data host "term-dependencies").contains "probe:sorried_bound")
    check fs s!"{host} dependencies union contains sorried_bound"
      ((depsOf data host "dependencies").contains "probe:sorried_bound")
    check fs s!"{host} type-dependencies unchanged (empty)"
      ((depsOf data host "type-dependencies").isEmpty)
    check fs s!"{host} is verified, not transitively-verified"
      (statusOf data host == some "verified")
  -- Control: a direct edge is neither lost nor duplicated by the fold.
  check fs "theoremUse keeps exactly its direct edge"
    (depsOf data "probe:theoremUse" "term-dependencies" == #["probe:sorried_bound"])
  check fs "theoremUse is verified"
    (statusOf data "probe:theoremUse" == some "verified")
  -- Negative control: a clean auxiliary contaminates nothing.
  check fs "cleanUse gained no project dependency"
    ((depsOf data "probe:cleanUse" "dependencies").isEmpty)
  check fs "cleanUse stays transitively-verified"
    (statusOf data "probe:cleanUse" == some "transitively-verified")
  check fs "sorried_bound is unverified"
    (statusOf data "probe:sorried_bound" == some "unverified")
  checkFixpointOutput fs data
  checkMutualOutput fs data
  checkGeneratedOutput fs data
  -- `kind` from imported extension entries (issue #111, `Demo/Kinds.lean`), and
  -- Prop-valued projections, which Lean compiles as theorems (issue #115).
  for (atom, kind) in [("probe:Foo", "class"), ("probe:fooNat", "instance"),
      ("probe:instFooBool", "instance"), ("probe:instLike", "def"),
      ("probe:fooUnit", "instance"), ("probe:Bundle.val", "projection"),
      ("probe:Bundle.pos", "projection"), ("probe:PosNat.toIsPos", "projection"),
      ("probe:IsPos.out", "projection"), ("probe:Twice.eq", "projection")] do
    check fs s!"{atom} has kind {kind}" (kindOf data atom == some kind)
  for atom in ["probe:Bundle.pos", "probe:PosNat.toIsPos", "probe:IsPos.out",
      "probe:Twice.eq"] do
    check fs s!"{atom} is hidden and lean-generated"
      (atomField data atom "is-hidden" == some (.bool true) &&
        atomField data atom "is-lean-generated" == some (.bool true))
  -- A Prop projection is not a spec source of the data def that its statement names.
  -- `twice_zero` is the positive control: it shows that `twice` is a spec target.
  check fs "Twice.eq names twice in its statement"
    ((depsOf data "probe:Twice.eq" "type-dependencies").contains "probe:twice")
  check fs "twice has specs [twice_zero], not Twice.eq"
    (depsOf data "probe:twice" "specs" == #["probe:twice_zero"])
  -- Spec targets (issue #130, `Demo/Kinds.lean`): each atom below is named in a
  -- theorem's statement, but only the data def `needsPos` is a target.
  for atom in ["probe:Bundle", "probe:PosNat", "probe:Bundle.val", "probe:Bundle.pos",
      "probe:PosNat.toIsPos", "probe:provedDef", "probe:IsSmall", "probe:isPosFive",
      "probe:Score", "probe:Grid"] do
    check fs s!"{atom} exists" (data.getObjVal? atom).toBool
    check fs s!"{atom} has no specs and no primary-spec"
      ((atomField data atom "specs").isNone && (atomField data atom "primary-spec").isNone)
  check fs "needsPos has specs [needsPos_eq]"
    (depsOf data "probe:needsPos" "specs" == #["probe:needsPos_eq"])
  -- The theorems do name the type formers, so the absent specs come from the rule.
  check fs "score_zero names Score in its statement"
    ((depsOf data "probe:score_zero" "type-dependencies").contains "probe:Score")
  check fs "grid_zero_eq names Grid in its statement"
    ((depsOf data "probe:grid_zero_eq" "type-dependencies").contains "probe:Grid")
  -- Known limitation (docs/spec-relationships.md): a predicate that returns an alias
  -- of `Prop` is not recognized, so it keeps its spec.
  check fs "HiddenPredicate has specs [HiddenPredicate_spec] (known limitation)"
    (depsOf data "probe:HiddenPredicate" "specs" == #["probe:HiddenPredicate_spec"])
  -- NOTE: the *type*-position fold (an auxiliary named in a statement, whose
  -- reach must be routed to `term-dependencies` rather than
  -- `type-dependencies`) is deliberately not asserted here. It needs a project
  -- constant with no declaration range in a statement — what Aeneas produces by
  -- `addDecl`ing instances — and every declaration written in a source file has
  -- a range, so that shape cannot be built in this fixture.
  --
  -- The routing is covered instead by the environment-backed block in
  -- `Tests/Main.lean`, which synthesizes the range-less declaration and calls
  -- the real `foldAtomDeps` on a host whose *type* names it (see
  -- `auxFoldEnvChecks`). What is missing here, and nowhere else, is an
  -- *elaborated* host with that shape — so the type path has unit coverage of
  -- the production function but no end-to-end coverage.

def main : IO UInt32 := do
  let fs : Failures ← IO.mkRef #[]
  checkPrecondition fs
  checkExtractOutput fs
  let failures ← fs.get
  IO.println ""
  if failures.isEmpty then
    IO.println "aux-fold end-to-end check: all assertions passed"
    return 0
  -- `IO.println` is buffered and `IO.eprintln` is not, so without this flush the
  -- summary lands *above* the check log it summarizes in a merged CI log.
  (← IO.getStdout).flush
  IO.eprintln s!"aux-fold end-to-end check: {failures.size} assertion(s) failed:"
  for f in failures do IO.eprintln s!"  {f}"
  return 1
