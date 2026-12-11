/-
  The kernel taint pass: the trusted base T over the project's constants P, and the
  `sorryAx` reachability walk that decides `verification-status`.

  Shared by `extract` (`Atomize.runAnalysisViaLakeEnv`) and `check-axioms`
  (`CheckAxioms.runCheckAxiomsInProject`), so the two report the same set by
  construction. The pure core lives in `AxiomCheck` (the walk) and `Trust` (the
  rules). This module supplies P, computes T, and formats the diagnostics.
-/
import Lean
import ProbeLean.Analysis
import ProbeLean.AxiomCheck
import ProbeLean.Trust
import ProbeLean.TagSet

namespace ProbeLean

open Lean

/-- A name the importer collapsed to one body although several modules declare it
    (`headerMerges`). In one case, two or more project modules declare it with the
    same statement, and the importer accepts the set and keeps one version. In the
    other case, a project module and a module outside the project both declare it. `versions` holds every project
    `(owning module, constant info)`, sorted by module: one for a cross-boundary name,
    two or more for a project/project restatement. The bodies are read from
    `Environment.header.moduleData`, which keeps each module's own constants even when
    the lookup map kept another module's. -/
structure MergedDecl where
  declName : Name
  versions : Array (Name × ConstantInfo)   -- sorted by module name, ≥ 1 entry
  deriving Inhabited

/-- Everything `verification-status` is derived from. -/
structure ProjectTaint where
  /-- T: trusted project constants with their `trusted-reason`. -/
  trust : Std.HashMap Name String
  /-- The walk's result over P. -/
  taint : TaintResult
  /-- P itself: the constants the walk covered. An atom whose name is not here was
      never assessed and must not receive a status (`Transitive.taintVerdict`). -/
  constants : Std.HashSet Name
  /-- Hand-written names declared by more than one imported project module with the
      same statement (`MergedDecl`): the importer kept one proof, the walk followed
      the union of all of them. Sorted by name and reported as a warning. -/
  merged : Array Name := #[]
  /-- Every name the importer collapsed, with each **project** module's version
      (`MergedDecl.versions`). Such a name is declared by more than one project module,
      or by a project module and a module outside the project. Realisations are
      included. `getProjectDeclsFrom` decides emission and dependency arrays from
      these versions, not from the one version the environment kept. So an atom's
      edges are the ones the walk followed. A cross-boundary name the environment attributes to a
      dependency is not among the constants `getProjectDeclsFrom` iterates and stays
      unemitted (`[not emitted]` in `check-axioms`). -/
  mergedVersions : Std.HashMap Name (Array (Name × ConstantInfo)) := {}
  /-- Hand-written names a project module declares that a module outside the project
      declares too: walked from the project's own version(s) like a merged
      declaration. Sorted by name and reported as a note. -/
  crossWalked : Array Name := #[]
  /-- The merged and cross-boundary names that are Lean's on-demand realisations
      (`isRealisedTheoremName`: `eq_N`, `congr_simp`, `hcongr_N`, …), which several
      modules realise independently. Walked like the others, but reported as a note
      and not as a warning, because no human restated anything. Sorted by name. -/
  realised : Array Name := #[]
  /-- The `externally_verified` tag set rule 2 was decided from (`TagSet`). -/
  tagSet : TagSet := {}
  /-- Tag audit (`tagAudit`): source-visible constants whose header shows the tag
      naming them, but which the tag set does not contain. The old source scan trusted
      these. Sorted by name, and each one is reported. -/
  scanOnlyTags : Array Name := #[]
  /-- Tag audit: source-visible constants in the tag set whose scanned header does not
      show the tag, because an `attribute [externally_verified] foo` command or a macro
      attached it. A tagged constant with no declaration range is trusted but never
      scanned, so it is not listed here. Sorted and reported as a note. -/
  tagOnly : Array Name := #[]
  /-- Trusted project axioms (rule 1) that are not source-visible declarations: an
      internal name or no declaration range, so not written by a human and never an
      atom (`generatedTrustedAxioms`). From Lean 4.31 on, `native_decide` adds one per
      proof, `X._native.native_decide.ax_N`, instead of referencing `Lean.ofReduceBool`.
      That axiom carries the theorem's range and is hidden only by its internal name.
      Such a proof rests on compiled code behind a trusted, otherwise invisible
      constant. Sorted and reported as a note. -/
  generatedAxioms : Array Name := #[]
  /-- The root components of the imported modules outside P (`Init`, `Lean`, `Mathlib`,
      a dependency package's root, see `dependencyRoots`): the boundary the walk stops
      at and trusts wholesale. Sorted, deduplicated and reported as a note. -/
  dependencyRoots : Array Name := #[]
  /-- The project modules that rule 3 applies to (`isExternalModule`: `FunsExternal` or
      `TypesExternal`). Sorted and reported as a note (`rule3ModuleLists`). -/
  rule3Modules : Array Name := #[]
  /-- The project modules whose last component ends with `External` but that rule 3
      does not accept (`isNearMissExternalModule`). Sorted and reported as a note. -/
  nearMissExternalModules : Array Name := #[]
  /-- |P|. -/
  pSize : Nat
  /-- Number of project modules imported. -/
  moduleCount : Nat
  /-- The assumption set of every constant of P whose set is not empty
      (`AxiomCheck.assumptionSets`), each sorted by `Name.quickLt`. `none`: the set
      walk did not run. -/
  assumptions : Option (Std.HashMap Name (Array Name)) := none
  /-- The largest DFS depth of the set walk. 0 when it did not run. -/
  assumptionDepth : Nat := 0
  /-- The number of nodes the set walk visited. 0 when it did not run. -/
  assumptionNodes : Nat := 0
  /-- The names with an axiom among the versions that the imported modules declare
    (`axiomVersionNames`, `duplicateVersions`). -/
  axiomVersions : Std.HashSet Name := {}

/-- The out-edges of a merged declaration: the union of `constInfoChildren` over
    every version the imported modules declare. The environment's lookup map holds
    only one version's body. A caller that was built against the other one still
    rests on *that* body's `sorry`, so the walk must follow all of them. -/
def mergedChildren (m : MergedDecl) : Array Name := Id.run do
  let mut out : Array Name := #[]
  for (_, ci) in m.versions do
    for c in constInfoChildren ci do
      if !out.contains c then out := out.push c
  return out

/-- `projectTaint`'s `childrenOverride` for a set of merged declarations. -/
def mergedChildrenMap (merged : Array MergedDecl) : Std.HashMap Name (Array Name) :=
  merged.foldl (init := {}) fun acc m => acc.insert m.declName (mergedChildren m)

/-- One imported module as the environment header holds it: its name, whether it is a
    project module, and its own `constNames`/`constants` arrays. The arrays are paired
    by position: `ModuleData.constants[k]` is the body the module declared for
    `constNames[k]`. -/
abbrev HeaderModule := Name × Bool × Array Name × Array ConstantInfo

/-- Pure core of `headerMerges`. For every name a project module declares, collect the
    project versions (one per declaring project module, sorted by module). A name is
    **cross-boundary** when a non-project module declares it too, or when the
    environment attributes it outside the project. The second case is
    `ownedByProject n = false`, and it includes a name the environment has no module
    index for. Otherwise the name is **merged** when two or more project modules
    declare it. Returns `(merged, cross)`, both sorted by name.

    Only project modules' `constants` are ever read. The non-project modules (the
    bulk of a Mathlib-sized environment) contribute one set lookup per `constNames`
    entry and nothing else. -/
def classifyHeaderVersions (mods : Array HeaderModule) (ownedByProject : Name → Bool)
    : Array MergedDecl × Array MergedDecl := Id.run do
  -- Pass 1 over the project modules' names: which are declared twice, which the
  -- environment attributes outside the project.
  let mut declared : Std.HashSet Name := {}
  let mut candidates : Std.HashSet Name := {}
  let mut outside : Std.HashSet Name := {}
  for (_, isProject, constNames, _) in mods do
    if isProject then
      for n in constNames do
        if declared.contains n then candidates := candidates.insert n
        else declared := declared.insert n
        if !ownedByProject n then
          outside := outside.insert n
          candidates := candidates.insert n
  -- Pass 2 over the non-project modules' names: which project-declared names they list.
  for (_, isProject, constNames, _) in mods do
    if !isProject then
      for n in constNames do
        if declared.contains n then
          outside := outside.insert n
          candidates := candidates.insert n
  -- Pass 3, project modules again: the versions of every candidate, read positionally.
  let mut versions : Std.HashMap Name (Array (Name × ConstantInfo)) := {}
  for (modName, isProject, constNames, constants) in mods do
    if isProject then
      for k in [:constNames.size] do
        let n := constNames[k]!
        if candidates.contains n then
          if let some ci := constants[k]? then
            versions := versions.insert n ((versions.getD n #[]).push (modName, ci))
  let mut merged : Array MergedDecl := #[]
  let mut cross : Array MergedDecl := #[]
  for (n, vs) in versions do
    let m : MergedDecl := { declName := n, versions := vs.qsort fun a b => a.1.toString < b.1.toString }
    if outside.contains n then cross := cross.push m
    else if vs.size ≥ 2 then merged := merged.push m
  return (merged.qsort (fun a b => a.declName.toString < b.declName.toString),
          cross.qsort (fun a b => a.declName.toString < b.declName.toString))

/-- Every imported module as a `HeaderModule`, with `pFilter` deciding which are the
    project's. -/
def headerModules (env : Environment) (pFilter : ProjectFilter) : Array HeaderModule :=
  let names := env.header.moduleNames
  env.header.moduleData.mapIdx fun i d =>
    (names[i]?.getD .anonymous, pFilter.moduleIdxs.contains i, d.constNames, d.constants)

/-- Pure core of the set walk's view of duplicate declarations. For every name that two
    or more imported modules declare, project or not: the edges (`constInfoChildren`) of
    its versions outside P, and whether any version is an axiom. The importer keeps one
    version per name, so without this a dropped version is invisible. Two dependency
    modules that swap an axiom and a theorem (`axiom a`, `theorem b := a` in one,
    `axiom b`, `theorem a := b` in the other) leave two theorems that only call each
    other, and every axiom would vanish. `headerMerges` reads project names only.

    Returns the extra edges (names with a version outside P) and the names with an axiom
    version. One set insert per imported constant finds the duplicates. -/
def duplicateVersions (mods : Array HeaderModule)
    : Std.HashMap Name (Array Name) × Std.HashSet Name := Id.run do
  let mut seen : Std.HashSet Name := {}
  let mut dups : Std.HashSet Name := {}
  for (_, _, constNames, _) in mods do
    for n in constNames do
      let (present, seen') := seen.containsThenInsert n
      seen := seen'
      if present then dups := dups.insert n
  if dups.isEmpty then return ({}, {})
  let mut edges : Std.HashMap Name (Array Name) := {}
  let mut axioms : Std.HashSet Name := {}
  for (_, isProject, constNames, constants) in mods do
    for n in constNames, ci in constants do
      if !dups.contains n then continue
      if ci matches .axiomInfo _ then axioms := axioms.insert n
      if !isProject then
        edges := edges.alter n fun e? => some (e?.getD #[] ++ constInfoChildren ci)
  return (edges, axioms)

/-- The merged and cross-boundary declarations of an imported environment, read from
    `env.header.moduleData`. `finalizeImport` collapses only the constant *lookup map*:
    a later body that subsumes the earlier one replaces it, while `const2ModIdx` keeps
    the first owner's module index. The header keeps every module's own
    `constNames`/`constants`, and with the import at `OLeanLevel.private` that is each
    module's private level, module-system files included. So every version of a
    restated declaration is in the environment already and no second read of the
    oleans is needed. `pFilter` decides which modules are the project's.
    `ProjectFilter.contains` is the ownership test. -/
def headerMerges (env : Environment) (pFilter : ProjectFilter)
    : Array MergedDecl × Array MergedDecl :=
  classifyHeaderVersions (headerModules env pFilter) (pFilter.contains env)

/-- The root components of the imported modules that are not the project's
    (`moduleNames` indexed like `pFilter.moduleIdxs`): Lean's own libraries and every
    dependency package the walk stops at, a second Lake package holding the project's
    own code included. Spec decision 2 trusts every dependency package wholesale.
    Deduplicated and sorted, so the note names each package once. -/
def dependencyRoots (moduleNames : Array Name) (pFilter : ProjectFilter) : Array Name := Id.run do
  let mut seen : Std.HashSet Name := {}
  let mut out : Array Name := #[]
  for i in [:moduleNames.size] do
    if pFilter.moduleIdxs.contains i then continue
    let root := moduleNames[i]!.getRoot
    if !seen.contains root then
      seen := seen.insert root
      out := out.push root
  return out.qsort fun a b => a.toString < b.toString

/-- The project modules (`moduleNames` indexed like `pFilter.moduleIdxs`) that rule 3
    applies to, and the project modules whose name ends with `External` but that rule 3
    does not accept (issue #185). Dependency modules are in neither list. Each list is
    sorted by string. -/
def rule3ModuleLists (moduleNames : Array Name) (pFilter : ProjectFilter)
    : Array Name × Array Name := Id.run do
  let mut covered : Array Name := #[]
  let mut nearMiss : Array Name := #[]
  for i in [:moduleNames.size] do
    if !pFilter.moduleIdxs.contains i then continue
    let m := moduleNames[i]!
    if isExternalModule m then covered := covered.push m
    else if isNearMissExternalModule m then nearMiss := nearMiss.push m
  let lt := fun (a b : Name) => decide (a.toString < b.toString)
  return (covered.qsort lt, nearMiss.qsort lt)

/-- Whether the last component of `n` names one of Lean's on-demand realisations:
    `eq_<N>`, `eq_def`, `eq_unfold` (equation lemmas), `congr_simp`, `congr_<N>`,
    `hcongr_<N>` (congruence theorems), `congr_eq_<N>` (matcher congruence equations,
    under `X.match_N`). Several modules that simplify with or unfold the same
    definition each realise these into their own olean with the same statement. The
    importer merges them like a restated theorem. They are walked like one, but
    reported as a note: nothing was written twice by hand. -/
def isRealisedTheoremName (n : Name) : Bool :=
  match n with
  | .str _ s =>
    let digitsAfter (p : String) : Bool :=
      s.startsWith p && (let r := s.drop p.length; !r.isEmpty && r.all Char.isDigit)
    s == "eq_def" || s == "eq_unfold" || s == "congr_simp" ||
      digitsAfter "eq_" || digitsAfter "congr_" || digitsAfter "hcongr_" || digitsAfter "congr_eq_"
  | _ => false

/-- Trust for a merged declaration: every version must be trusted on its own by
    rules 1 and 3 (kind and owning module). Rule 2 never applies, because an
    `@[externally_verified]` sits in one file and vouches for one body, and the
    environment does not say which body survived. A theorem/axiom pair is therefore
    not trusted: trusting the axiom version excuses the proof that the theorem version carries.
    `isProof` is the name's rule-3 input (`propTypedNames`). Every version has the same
    statement, so the flag is shared. A version is a proof if it is a kernel theorem,
    whatever its `kind`: the kind of a Prop-valued projection is `projection` (#115).
    The importer merges only theorems and axioms (`subsumesInfo`: theorem/theorem,
    theorem/axiom, axiom/axiom). So a version is never a `def`, and the flag cannot
    change the verdict in practice. Returns `none`
    as soon as one version is untrusted, otherwise the first version's reason. The
    reasons are not compared. -/
def mergedTrustedReason (env : Environment) (m : MergedDecl) (isProof : Bool := false)
    : Option String := do
  let reasons ← m.versions.mapM fun (owner, ci) =>
    let kind := getDeclKind env m.declName ci
    trustedReason kind false owner (ci matches .thmInfo _ || isProof)
  reasons[0]?

/-- The `externally_verified` tag set over P: what the environment stores for the
    target's own registration(s) of the attribute (`externallyVerifiedTagSet`), plus
    probe-lean's handle for a target that imports `ProbeLean.Attrs`. -/
def externallyVerifiedNames (env : Environment) (pFilter : ProjectFilter)
    (consts : Array (Name × ConstantInfo)) : TagSet := Id.run do
  let ts := externallyVerifiedTagSet env pFilter
  let mut tagged := ts.tagged
  for (name, _) in consts do
    if externallyVerifiedAttr.hasTag env name then tagged := tagged.insert name
  return { ts with tagged }

/-- Attributes for the constants of P that can carry attributes: every
    source-visible declaration. Constants absent from the map have no attributes.
    With no `--module`/`--library` selection this is exactly the emitted atom set, so
    the scan runs once and `declInfoToAtom` reuses the result. `tagged` is the
    `externally_verified` tag set. Membership puts `externally_verified` in the
    `attributes` array, and so does a header-scan hit. So the entry is the union of
    the two sources, while trust reads the set alone.

    Some constants share a tagged declaration's range: a generated companion
    `X.mvcgen_spec`, a `deriving` instance, or a projection of a one-line structure.
    Such a constant shows the scanned attributes here, as before. The emitted
    `attributes` array is unchanged, and the primary-spec signals (`step`, `progress`,
    `pspec`) keep reading them. That is how the companion of a `@[step]` axiom stays
    that axiom's spec proxy. The constant also shows `externally_verified` when its
    neighbour's header carries it, but the tag does not make it trusted: trust is
    membership in the tag set. `tagAudit` reports the range-sharers whose head line
    names them (the shapes the scan used to trust), except companions and
    projections. -/
def computeAttributes (env : Environment) (projectPath : System.FilePath) (fileCache : FileCache)
    (pathCache : ModulePathCache) (consts : Array (Name × ConstantInfo))
    (tagged : Std.HashSet Name := {}) : IO (Std.HashMap Name DeclAttrs) := do
  let modNames := env.allImportedModuleNames
  let mut attrs : Std.HashMap Name DeclAttrs := {}
  for (name, info) in consts do
    if !isSourceVisible env name info then
      continue
    let moduleName := (moduleNameOf modNames env name).getD .anonymous
    let range := getDeclSourceLoc env name
    let a ← declAttributes env projectPath fileCache pathCache name moduleName range
      (scanSource := true) (isInstance := getDeclKind env name info == .instance)
      (tagged := tagged.contains name)
    attrs := attrs.insert name a
  return attrs

/-- The constants rule 3 has to look at more closely: the constants of the
    `FunsExternal` and `TypesExternal` modules (`isExternalModule`) that are not kernel theorems and not axioms (`propTypedNames`). -/
def externalRule3Candidates (env : Environment) (consts : Array (Name × ConstantInfo))
    : Array (Name × ConstantInfo) :=
  let modNames := env.allImportedModuleNames
  consts.filter fun (name, info) =>
    !(info matches .thmInfo _) && getDeclKind env name info != .axiom &&
      isExternalModule ((moduleNameOf modNames env name).getD .anonymous)

/-- Of `cands`, those whose **type is a proposition** (`Meta.isProp` on the statement,
    run once per candidate). This is rule 3's proof test for `externalRule3Candidates`.
    A `def admitted : False := by sorry` in an External module is a proof in disguise
    and must get its normal status. A `def op : Nat := sorry` is the hand-written
    model the convention trusts. Sometimes a candidate's type cannot be checked: an
    elaboration error, or a heartbeat/recursion limit that `Core.tryCatch` rethrows
    and `tryCatchRuntimeEx` catches. Such a candidate is reported and counted as a
    proof (fail closed). Each candidate gets its own heartbeat budget
    (`withCurrHeartbeats`), so one pathological statement cannot starve the rest.

    Returns the proposition-typed names (failures included) and the failures, so each
    caller prints its own warning (`propTypedNames`, `specProofNames`). -/
def propTypedNamesWithFailures (env : Environment) (cands : Array (Name × ConstantInfo))
    : IO (Std.HashSet Name × Array Name) := do
  if cands.isEmpty then return ({}, #[])
  let act : MetaM (Std.HashSet Name × Array Name) := do
    let mut props : Std.HashSet Name := {}
    let mut failed : Array Name := #[]
    for (name, info) in cands do
      let verdict : Option Bool ← withCurrHeartbeats <|
        tryCatchRuntimeEx (do return some (← Meta.isProp info.type)) (fun _ => return none)
      match verdict with
      | some true => props := props.insert name
      | some false => pure ()
      | none =>
        props := props.insert name
        failed := failed.push name
    return (props, failed)
  let ctx : Core.Context := { fileName := "<probe-lean>", fileMap := default }
  let (r, _) ← (act.run' {} {}).toIO ctx { env }
  return r

/-- Rule 3's proof test (`propTypedNamesWithFailures`), with its warning for each
    candidate whose type could not be checked. -/
def propTypedNames (env : Environment) (cands : Array (Name × ConstantInfo))
    : IO (Std.HashSet Name) := do
  let (props, failed) ← propTypedNamesWithFailures env cands
  for n in failed do
    IO.eprintln s!"Warning: could not decide whether the type of {n} is a proposition; \
      it is not trusted by the External-module rule"
  return props

/-- T over P: `Trust.trustedReason` applied to every project constant. Rules 1 and 3
    need the kind, the module and whether the type is a proposition (`propTyped`).
    Rule 2 is membership in `tagged`, the `externally_verified` tag set
    (`externallyVerifiedNames`). A name in `merged` (a project/project or
    cross-boundary declaration, see `headerMerges`) is decided by `mergedTrustedReason`
    over all of its project versions instead. -/
def computeTrustBase (env : Environment) (consts : Array (Name × ConstantInfo))
    (tagged : Std.HashSet Name)
    (merged : Std.HashMap Name MergedDecl := {}) (propTyped : Std.HashSet Name := {})
    : Std.HashMap Name String := Id.run do
  let modNames := env.allImportedModuleNames
  let mut trust : Std.HashMap Name String := {}
  for (name, info) in consts do
    let reason := match merged[name]? with
      | some m => mergedTrustedReason env m (propTyped.contains name)
      | none =>
        let kind := getDeclKind env name info
        let moduleName := (moduleNameOf modNames env name).getD .anonymous
        trustedReason kind (tagged.contains name) moduleName
          (info matches .thmInfo _ || propTyped.contains name)
    if let some r := reason then
      trust := trust.insert name r
  return trust

/-- The tag audit: where the source scan and the tag set disagree about
    `externally_verified`, over the source-visible constants in `attrs`. Both sides
    report set membership, not a status: rule 1 or 3 can still trust a constant on
    either side.

    `scanOnly`: the header shows the tag and names the constant
    (`DeclAttrs.headerNamesTag`), yet the tag set lacks it. One cause is a shape the
    scan gets wrong: a generated `instX.field` helper, or two commands on one line.
    The other cause is a registration the tag-set reader does not understand. In both cases rule 2 does
    not apply. Projections and `.mvcgen_spec` companions are left out by kind, as the
    scan-based rule left them out: a one-line structure's projection is named by its
    field on the head line, which is known and benign.

    `tagOnly`: the set has the constant, but the header does not show the tag, because
    an `attribute` command or a macro attached it. Both sorted by name. -/
def tagAudit (env : Environment) (attrs : Std.HashMap Name DeclAttrs) (tagged : Std.HashSet Name)
    : Array Name × Array Name := Id.run do
  let mut scanOnly : Array Name := #[]
  let mut tagOnly : Array Name := #[]
  for (name, a) in attrs do
    if a.headerNamesTag && !tagged.contains name && !isCompanionName name &&
        !env.isProjectionFn name then
      scanOnly := scanOnly.push name
    if tagged.contains name && !a.headerShowsTag then tagOnly := tagOnly.push name
  return (scanOnly.qsort (fun a b => a.toString < b.toString),
          tagOnly.qsort (fun a b => a.toString < b.toString))

/-- Of `consts`, the constants `trust` holds as `axiom` that are not source-visible
    declarations (`isSourceVisible`: an internal name such as
    `X._native.native_decide.ax_N`, or no declaration range as with `addDecl` from a
    macro). These are generated axioms. Rule 1 trusts them like a written `axiom`.
    They are listed so that a reviewer of the trust base can see them, because
    `extract` never emits them. Sorted by name. -/
def generatedTrustedAxioms (env : Environment) (consts : Array (Name × ConstantInfo))
    (trust : Std.HashMap Name String) : Array Name :=
  let axs := consts.filterMap fun (n, ci) =>
    if trust[n]? == some "axiom" && !isSourceVisible env n ci then some n else none
  axs.qsort fun a b => a.toString < b.toString

/-- The walk over P. A member of T contributes only its statement. Merged declarations follow every version's
    dependencies (`mergedChildrenMap`). These are project/project pairs and the
    cross-boundary names walked from their project versions. Every cross-boundary name
    (`crossNames`) counts as a project constant whatever module the environment
    attributes it to, so it is expanded rather than blocked. -/
def runProjectTaint (env : Environment) (pFilter : ProjectFilter)
    (consts : Array (Name × ConstantInfo)) (trust : Std.HashMap Name String)
    (merged : Array MergedDecl := #[]) (crossNames : Array Name := #[]) : TaintResult :=
  let crossSet := Std.HashSet.ofArray crossNames
  projectTaint env (fun n => pFilter.contains env n || crossSet.contains n) trust.contains
    (consts.map (·.1)) (childrenOverride := mergedChildrenMap merged)

/-- The proof edges of the merged trusted names (`assumptionNode`'s
    `proofOverride`): the union of `proofInfoChildren` over the project versions. Every
    merged trusted name gets an entry, an empty one if no version has a value. So the
    proof edges never hold the value of a version outside P, such as a dependency
    theorem merged with a project axiom. The set walk follows such a version through
    `duplicateVersions`, without the trust excuse. -/
def mergedProofMap (merged : Array MergedDecl) (trust : Std.HashMap Name String)
    : Std.HashMap Name (Array Name) :=
  merged.foldl (init := {}) fun acc m =>
    if !trust.contains m.declName then acc
    else
      let (edges, _) := m.versions.foldl (init := ((#[] : Array Name), ({} : Std.HashSet Name)))
        fun acc (_, ci) => (proofInfoChildren ci).foldl (init := acc) fun (out, seen) c =>
          let (present, seen) := seen.containsThenInsert c
          (if present then out else out.push c, seen)
      acc.insert m.declName edges

/-- The merged names with an axiom among their project versions. Such a name enters
    its own assumption set even if the environment kept a theorem version. The
    versions outside P come from `duplicateVersions`. -/
def axiomVersionNames (merged : Array MergedDecl) : Std.HashSet Name :=
  merged.foldl (init := {}) fun acc m =>
    if m.versions.any (·.2 matches .axiomInfo _) then acc.insert m.declName else acc

/-- The set walk over P, with the same project test, trust set, roots and edges as
    `runProjectTaint`. -/
def runAssumptionSets (env : Environment) (pFilter : ProjectFilter)
    (consts : Array (Name × ConstantInfo)) (trust : Std.HashMap Name String)
    (merged : Array MergedDecl) (crossNames : Array Name) (taint : TaintResult)
    (axiomVersions : Std.HashSet Name) (extraEdges : Std.HashMap Name (Array Name))
    : SetWalkResult :=
  let crossSet := Std.HashSet.ofArray crossNames
  assumptionSets
    { env, isProject := fun n => pFilter.contains env n || crossSet.contains n,
      trusted := trust.contains, childrenOf := taint.childrenOf,
      proofOverride := mergedProofMap merged trust, axiomVersion := axiomVersions.contains,
      extraEdges }
    (consts.map (·.1))

/-- P, T and the walk in one call. Returns the attribute map too, so the atom builder
    does not scan the sources a second time. The merged and cross-boundary declarations
    come from the environment header (`headerMerges`). A cross-boundary name that the
    environment attributes to a non-project module is added to P, so that it is walked
    and reported. The Lean-realised names among them (`isRealisedTheoremName`) are
    reported separately as `realised`. -/
def computeProjectTaint (env : Environment) (projectPath : System.FilePath)
    (pFilter : ProjectFilter) (fileCache : FileCache) (pathCache : ModulePathCache)
    (consts : Array (Name × ConstantInfo)) (moduleCount : Nat)
    (computeAssumptions : Bool := true)
    : IO (ProjectTaint × Std.HashMap Name DeclAttrs) := do
  let (merged, cross) := headerMerges env pFilter
  let mergedAll := merged ++ cross
  let mergedMap : Std.HashMap Name MergedDecl :=
    mergedAll.foldl (init := {}) fun acc m => acc.insert m.declName m
  let crossNames := cross.map (·.declName)
  let consts := crossNames.foldl (init := consts) fun acc n =>
    if pFilter.contains env n then acc
    else match env.find? n with
      | some ci => acc.push (n, ci)
      | none => acc
  let tagSet := externallyVerifiedNames env pFilter consts
  let attrs ← computeAttributes env projectPath fileCache pathCache consts tagSet.tagged
  let propTyped ← propTypedNames env (externalRule3Candidates env consts)
  let trust := computeTrustBase env consts tagSet.tagged mergedMap propTyped
  let taint := runProjectTaint env pFilter consts trust mergedAll crossNames
  let constants := consts.foldl (init := ({} : Std.HashSet Name)) fun s (n, _) => s.insert n
  let (scanOnlyTags, tagOnly) := tagAudit env attrs tagSet.tagged
  let generatedAxioms := generatedTrustedAxioms env consts trust
  let (mergedHand, mergedRealised) := (merged.map (·.declName)).partition (!isRealisedTheoremName ·)
  let (crossHand, crossRealised) := crossNames.partition (!isRealisedTheoremName ·)
  let realised := (mergedRealised ++ crossRealised).qsort fun a b => a.toString < b.toString
  let roots := dependencyRoots env.header.moduleNames pFilter
  let (rule3Modules, nearMissExternalModules) := rule3ModuleLists env.header.moduleNames pFilter
  let mergedVersions := mergedAll.foldl (init := {}) fun acc m => acc.insert m.declName m.versions
  let (extraEdges, dupAxioms) :=
    if computeAssumptions then duplicateVersions (headerModules env pFilter) else ({}, {})
  let axiomVersions := dupAxioms.insertMany (axiomVersionNames mergedAll)
  let (assumptions, assumptionDepth, assumptionNodes) :=
    if computeAssumptions then
      let w := runAssumptionSets env pFilter consts trust mergedAll crossNames
        taint axiomVersions extraEdges
      (some w.sets, w.maxDepth, w.visited)
    else (none, 0, 0)
  return ({ trust, taint, constants, merged := mergedHand, mergedVersions,
            crossWalked := crossHand, realised,
            tagSet, scanOnlyTags, tagOnly, generatedAxioms, dependencyRoots := roots,
            rule3Modules, nearMissExternalModules,
            pSize := consts.size, moduleCount, assumptions, assumptionDepth, assumptionNodes,
            axiomVersions },
          attrs)

/-- Printed for an atom whose Lean name is not in P: the walk never assessed it, so it
    gets no `verification-status`. Every emitted atom is a project constant by
    construction. So this message signals a bug, and the atom is never silently
    "clean". -/
def formatUnknownAtomWarning (atom : String) : String :=
  s!"Warning: atom {atom} is not a project constant the kernel walk covered; \
    no verification-status assigned"

/-- One-line summary of the pass, printed by `extract` and `check-axioms`. -/
def formatTaintSummary (pt : ProjectTaint) : String :=
  s!"Project constants: {pt.pSize} in {pt.moduleCount} module(s) | trusted: {pt.trust.size} | \
    direct sorry carriers: {pt.taint.direct.size} | tainted: {pt.taint.tainted.size}"

/-- One-line account of where rule 2 got its tag set from. -/
def formatTagSetLine (ts : TagSet) : String :=
  if ts.extensions.isEmpty then
    s!"externally_verified tag set: {ts.tagged.size} name(s); no registration of the attribute \
      found in the project modules' olean entries"
  else
    s!"externally_verified tag set: {ts.tagged.size} name(s) from \
      {", ".intercalate (ts.extensions.map (·.toString)).toList}"

/-- A `check-axioms` report line. `[direct]`: the constant's own type or value names
    `sorryAx`. `[not emitted]`: not an atom. That is a constant `extract` never
    publishes (no declaration range, internal name, constructor, unselected module).
    Older versions trusted exactly this shape without a message. -/
def formatTaintedLine (n : Name) (direct emitted : Bool) : String :=
  s!"  {n}" ++ (if direct then " [direct]" else "") ++ (if emitted then "" else " [not emitted]")

/-- How many names `listNames` prints individually before `… and N more`. The merged
    warning and the realised, cross-boundary and generated-axiom notes share it. -/
def maxListedMerged : Nat := 10

/-- `a, b, c, … and N more`, capped at `maxListedMerged`. -/
private def listNames (names : Array Name) : String :=
  let shown := names.extract 0 maxListedMerged
  let listed := ", ".intercalate (shown.map (·.toString)).toList
  let more := if names.size > shown.size then s!", … and {names.size - shown.size} more" else ""
  listed ++ more

/-- Printed when project modules restate a theorem with the same statement and the
    importer kept one proof (`ProjectTaint.merged`). Empty when there are none. -/
def formatMergedWarning (names : Array Name) : String :=
  if names.isEmpty then "" else
    s!"Warning: {names.size} declaration name(s) are declared by more than one project module \
      with the same statement, and Lean kept one proof: {listNames names}; the walk follows every \
      version's dependencies and no `@[externally_verified]` on them is honoured"

/-- Printed for `ProjectTaint.realised`. Empty when there are none. -/
def formatRealisedMergedNote (names : Array Name) : String :=
  if names.isEmpty then "" else
    s!"Note: {names.size} Lean-realised equational/congruence theorem(s) were realised in more \
      than one module: {listNames names}; the walk follows every version's dependencies"

/-- Printed for `ProjectTaint.crossWalked`. Empty when there are none. -/
def formatCrossWalkedNote (names : Array Name) : String :=
  if names.isEmpty then "" else
    s!"Note: {names.size} declaration name(s) are declared by a project module and by a module \
      outside the project (a dependency), and Lean kept one body: {listNames names}; the walk \
      follows the project's own version(s), the other body is in the trusted base, and no \
      `@[externally_verified]` on them is honoured"

/-- Printed once per run for `ProjectTaint.dependencyRoots`: the packages the walk
    treats as the trusted base. Nothing else in the output says which they were, and the
    T listing shows trusted *project* constants only. Empty when there are none. -/
def formatDependencyRootsNote (roots : Array Name) : String :=
  if roots.isEmpty then "" else
    s!"Note: {roots.size} imported module root(s) outside the project are trusted wholesale \
      (Lean and dependency packages): {", ".intercalate (roots.map (·.toString)).toList}"

/-- Printed once per run for `ProjectTaint.rule3Modules`. The note states which modules
    rule 3 applies to, not a final status: a rule-3 declaration whose statement rests on
    a project `sorry` is still not trusted. Empty when there are none. -/
def formatRule3ModulesNote (mods : Array Name) : String :=
  if mods.isEmpty then "" else
    s!"Note(rule 3): {mods.size} project module(s) named FunsExternal or TypesExternal; \
      rule 3 applies to their non-proof declarations: \
      {", ".intercalate (mods.map (·.toString)).toList}"

/-- Printed once per run for `ProjectTaint.nearMissExternalModules`, so that a project
    that used another `*External` name does not lose its trust silently. Empty when
    there are none. -/
def formatNearMissExternalNote (mods : Array Name) : String :=
  if mods.isEmpty then "" else
    s!"Note(rule 3): {mods.size} project module(s) end with External but are not \
      FunsExternal or TypesExternal; rule 3 does not trust them: \
      {", ".intercalate (mods.map (·.toString)).toList}"

/-- Printed per `ProjectTaint.scanOnlyTags` entry. The line states what the audit knows
    (set membership), not the final status: rule 1 still trusts an `axiom` in this
    position. -/
def formatScanOnlyTagLine (n : Name) : String :=
  s!"Divergence(tag): {n} header shows @[externally_verified] naming it, but the attribute's \
    tag set does not contain it; the source text does not decide trust"

/-- Printed per `ProjectTaint.tagOnly` entry. Likewise membership only: a merged or
    cross-boundary name in the set is still not trusted by rule 2 (`mergedTrustedReason`). -/
def formatTagOnlyLine (n : Name) : String :=
  s!"Note(tag): {n} is tagged externally_verified by an `attribute` command or a macro; its \
    header does not show the tag; the tag set decides trust"

/-- Printed once for `ProjectTaint.generatedAxioms`, capped like the merged warning
    (`listNames`). The `check-axioms` T listing names every one of them individually.
    Visibility only: the axioms are trusted by rule 1 like any other (#109). Empty when
    there are none. -/
def formatGeneratedAxiomNote (names : Array Name) : String :=
  if names.isEmpty then "" else
    s!"Note(axiom): {names.size} generated project axiom(s) trusted by rule 1 (not source-visible \
      declarations, e.g. from native_decide): {listNames names}"

/-- Header of the `check-axioms` listing of T. -/
def formatTrustHeader (n : Nat) : String :=
  s!"{n} trusted constant(s) (T):"

/-- A `check-axioms` T line: the constant, its `trusted-reason`, the module the
    environment attributes it to and, for a rule-3 entry (`external`), its statement.
    The type is what a reviewer of a hand-written model has to judge.
    `statementTainted` appends ` [statement tainted]`: the rules trust the constant,
    but its statement rests on an unexcused project `sorry`, so its atom does not
    read `trusted`. -/
def formatTrustedLine (n : Name) (reason : String) (module : Name) (type : Option String)
    (statementTainted : Bool := false) : String :=
  s!"  {n} [{reason}] {module}" ++ (match type with | some t => s!" : {t}" | none => "") ++
    (if statementTainted then " [statement tainted]" else "")

/-- Whether a type, after its `∀` binders, is `verifyBVExpr … = true` or
    `verifyCert … = true`: the statement of a `bv_decide` axiom. -/
def isBvDecideType : Expr → Bool
  | .forallE _ _ b _ => isBvDecideType b
  | .mdata _ b => isBvDecideType b
  | e =>
    e.isAppOfArity ``Eq 3 && e.appArg!.isConstOf ``Bool.true &&
      (e.appFn!.appArg!.isAppOf ``Std.Tactic.BVDecide.Reflect.verifyBVExpr ||
        e.appFn!.appArg!.isAppOf ``Std.Tactic.BVDecide.Reflect.verifyCert)

/-- Whether a name component is `ax_<n>` with optional `_<n>` parts (`ax_1`, `ax_1_1`). -/
def isNativeAxiomComponent (s : String) : Bool :=
  match s.toList with
  | 'a' :: 'x' :: '_' :: rest =>
    -- digit groups separated by single `_`: no empty group at either end or between
    !rest.isEmpty && rest.all (fun c => c.isDigit || c == '_') &&
      rest.head? != some '_' && rest.getLast? != some '_' &&
      !(rest.zip rest.tail).any fun (a, b) => a == '_' && b == '_'
  | _ => false

/-- Whether a name ends in `_native.<tactic>.ax_<n>`: the axiom that `native_decide`,
    `decide +native` or `bv_decide` adds from Lean 4.31 on. -/
def isNativeAxiomName : Name → Bool
  | .str (.str (.str _ "_native") _) ax => isNativeAxiomComponent ax
  | _ => false

/-- The axioms that compiled code rests on before Lean 4.31. The names are plain literals,
    not checked names, because Lean 4.35 removed the constants. -/
def compilerAxioms : Array Name := #[`Lean.ofReduceBool, `Lean.ofReduceNat, `Lean.trustCompiler]

/-- The category of a name in an assumption set, for `check-axioms`. -/
inductive AssumptionCategory where
  | sorry
  | bvDecide
  | nativeDecide
  | universeTyped
  | projectAxiom
  | dependencyAxiom
  /-- A member of T that is not an axiom, with its `trusted-reason`. -/
  | trusted (reason : String)
  /-- A name that no rule matches. The set walk does not produce one. -/
  | unknown
  deriving BEq, Repr, Inhabited

/-- The name of the category's group in the summary line: `trusted (<reason>)` counts
    under `trusted`. -/
def AssumptionCategory.group : AssumptionCategory → String
  | .sorry => "sorry"
  | .bvDecide => "bv_decide"
  | .nativeDecide => "native_decide"
  | .universeTyped => "universe-typed"
  | .projectAxiom => "project axiom"
  | .dependencyAxiom => "dependency axiom"
  | .trusted _ => "trusted"
  | .unknown => "unknown"

instance : ToString AssumptionCategory where
  toString
    | .trusted r => s!"trusted ({r})"
    | c => c.group

/-- The category of a name in an assumption set. The first match wins: `sorry`,
    `bv_decide` (by the axiom's type), `native_decide` (by the name), `universe-typed`,
    `project axiom` or `dependency axiom` (an axiom, or a merged name with an axiom
    version), `trusted (<reason>)`. -/
def assumptionCategory (env : Environment) (isProject : Name → Bool)
    (trust : Std.HashMap Name String) (axiomVersion : Name → Bool) (n : Name) :
    AssumptionCategory :=
  let byOwner : AssumptionCategory := if isProject n then .projectAxiom else .dependencyAxiom
  if n == sorryAxiomName then .sorry
  else match env.find? n with
    | some (.axiomInfo v) =>
      if isBvDecideType v.type then .bvDecide
      else if isNativeAxiomName n || compilerAxioms.contains n then .nativeDecide
      else if isUniverseTypedType v.type then .universeTyped
      else byOwner
    | _ =>
      if axiomVersion n then byOwner
      else match trust[n]? with
        | some r => .trusted r
        | none => .unknown

/-- The groups of the `check-axioms` summary line, in its order. `unknown` is not one. -/
def assumptionCategoryOrder : Array String :=
  #["sorry", "bv_decide", "native_decide", "universe-typed", "project axiom",
    "dependency axiom", "trusted"]

/-- Header of the `check-axioms` assumption section. -/
def formatAssumptionsHeader (n : Nat) : String :=
  s!"{n} assumption name(s) in the sets of project constants:"

/-- A line of the assumption section: the name, its category and the number of
    constants of P whose set holds it. -/
def formatAssumptionLine (n : Name) (category : AssumptionCategory) (count : Nat) : String :=
  s!"  {n} [{category}] {count}"

/-- The summary line: the number of names per group, every group in
    `assumptionCategoryOrder`, zeros included. -/
def formatAssumptionCategoryCounts (categories : Array AssumptionCategory) : String :=
  let parts := assumptionCategoryOrder.map fun k =>
    s!"{k} {(categories.filter (·.group == k)).size}"
  "Assumptions by category: " ++ " | ".intercalate parts.toList

/-- The `check-axioms` assumption section: the header, one line per name that is in
    the set of some constant of P (emitted or not), sorted by string, and the summary
    line. The count of a name is the number of constants of P whose set holds it. -/
def assumptionReportLines (env : Environment) (pt : ProjectTaint) : Array String := Id.run do
  let mut counts : Std.HashMap Name Nat := {}
  for (_, names) in pt.assumptions.getD {} do
    for n in names do
      counts := counts.insert n (counts.getD n 0 + 1)
  let sorted := counts.toArray.qsort fun a b => a.1.toString < b.1.toString
  let categories := sorted.map fun (n, _) =>
    assumptionCategory env pt.constants.contains pt.trust pt.axiomVersions.contains n
  let mut lines := #[formatAssumptionsHeader sorted.size]
  for (n, count) in sorted, category in categories do
    lines := lines.push (formatAssumptionLine n category count)
  return lines.push (formatAssumptionCategoryCounts categories)

/-- Print the dependency-boundary, rule-3 module, merged-declaration, cross-boundary,
    realised-theorem, tag-audit and generated-axiom diagnostics to stderr. -/
def reportTaintWarnings (pt : ProjectTaint) : IO Unit := do
  if !pt.dependencyRoots.isEmpty then
    IO.eprintln (formatDependencyRootsNote pt.dependencyRoots)
  if !pt.rule3Modules.isEmpty then
    IO.eprintln (formatRule3ModulesNote pt.rule3Modules)
  if !pt.nearMissExternalModules.isEmpty then
    IO.eprintln (formatNearMissExternalNote pt.nearMissExternalModules)
  if !pt.merged.isEmpty then
    IO.eprintln (formatMergedWarning pt.merged)
  if !pt.crossWalked.isEmpty then
    IO.eprintln (formatCrossWalkedNote pt.crossWalked)
  if !pt.realised.isEmpty then
    IO.eprintln (formatRealisedMergedNote pt.realised)
  for n in pt.scanOnlyTags do
    IO.eprintln (formatScanOnlyTagLine n)
  for n in pt.tagOnly do
    IO.eprintln (formatTagOnlyLine n)
  if !pt.generatedAxioms.isEmpty then
    IO.eprintln (formatGeneratedAxiomNote pt.generatedAxioms)

end ProbeLean
