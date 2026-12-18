/-
  Oracle for the shipped auxiliary fold (issue #99).

  Audit.lean–Audit5.lean measured the *problem* by folding every filtered class.
  This script re-derives what the **shipped** predicate should add, per atom and
  per bucket, and prints it as a stable TSV so it can be compared against a real
  `extract` artifact:

      <atom>\t(type|term)\t<target>

  It is deliberately an independent implementation of the same contract:

  - the fold classification is written out here, not imported. The test for
    generated declarations is a copy of `ProbeLean.generatedKind`, so this
    oracle does not check that test: the unit tests and the `aux-fold` fixture do;
  - the traversal has **no cross-root cache** — one fresh visited set per closure
    query, which is precisely the machinery most likely to be wrong in the
    shipped version (`FoldState.cache`, and the cacheability flag that guards
    it). An oracle that shared the caching strategy would share its bugs.

  An oracle built from the same contract still cannot prove the contract right.
  Pair it with the hand-checked expectations in README.md and with the
  invariant gate in `compare-extract.py`.

  Run (from the target project, under the *target's* toolchain):

      cd <target>
      env -u LEAN_PATH bash -lc 'source ~/.elan/env; \
        lake env lean --run <probe-lean>/tools/audit/Audit6.lean <ModulePrefix>...' \
        > /tmp/oracle.tsv
-/
import Lean
open Lean

-- Copy of the generated-declaration test in `ProbeLean/Analysis.lean`
-- (`generatedKind`, issue #170), so this script runs under the target's toolchain
-- without importing probe-lean. Keep it in sync with that file.
/-- How Lean generated a declaration. `generatedKind` reads it from Lean's own
    records. Both kinds are left out of the output, and an edge to either is
    dropped. They differ only in the auxiliary fold (`classifyFoldCandidate`). -/
inductive GeneratedKind where
  /-- A term or proof abstraction that Lean made from a declaration's body: a
      `_proof_N` or other internal name, a matcher `match_N` and what Lean derives
      from it, or a theorem that Lean realizes on demand (`congr_simp`, `induct`).
      The fold traverses it to recover the edges under it. -/
  | auxiliary
  /-- A member of an inductive type or of a definition's equations: a recursor and
      the auxiliary recursors (`casesOn`, `recOn`, `brecOn`, `below`, `ctorElim`),
      `noConfusion`, a structure constructor, the constructor lemmas (`inj`,
      `injEq`, `sizeOf_spec`), the constructor index (`ctorIdx`), and the equation
      lemmas (`eq_N`, `eq_def`). The fold does not traverse it. -/
  | member
  deriving DecidableEq, Repr, Inhabited

/-- Whether `n` is a matcher that Lean registered in its matcher extension. Lean
    names every matcher `<decl>.match_<i>` (`Lean.Meta.Match.mkMatcherAuxDefinition`)
    and tests that prefix before each lookup (`Lean.Meta.Match.Extension.getMatcherInfo?`).
    This test does the same, so only a `match_` name scans the module entries.
    The entries are read from the declaring module, the way `isRegisteredInstance`
    reads instances, because the extension state is empty without `loadExts`. A
    locally elaborated constant has no module index and falls back to the state. -/
def isRegisteredMatcher (env : Environment) (n : Name) : Bool :=
  match n with
  | .str _ s =>
    s.startsWith "match_" &&
    match env.getModuleIdxFor? n with
    | some idx => (Meta.Match.Extension.extension.getModuleEntries env idx).any (·.name == n)
    | none => Meta.isMatcherCore env n
  | _ => false

/-- Whether the type of `n` names `p`. The statement of a generated companion is
    about its parent: `f.eq_1 : f [] = 0`, `T.below : ... → T ... → Prop`. A
    hand-written declaration with such a name can be written before its parent
    exists, and then its type cannot name it. -/
def typeMentions (env : Environment) (n p : Name) : Bool :=
  (env.find? n).any fun ci => ci.type.getUsedConstants.contains p

/-- Whether `n` is a theorem. Every equation lemma that Lean makes is one. A
    metaprogram can add a definition with such a name. -/
def isTheorem (env : Environment) (n : Name) : Bool :=
  env.find? n matches some (.thmInfo _)

/-- The kind of `n` when it is a child of a registered matcher, `none` otherwise.
    An equation lemma `eq_N` of a matcher, such as `foo.match_1.eq_1` or its private
    copy `_private.M.0.foo.match_1.eq_1` that another module realizes
    (`Lean.Meta.Match.MatchEqs`), is a `member`. Any other child, such as
    `foo.match_1.splitter`, is `auxiliary`, like its matcher. An `eq_N` whose type
    does not name the matcher, or that is not a theorem, such as a
    `foo.match_1.eq_9 : True` that a metaprogram adds, is not an equation lemma,
    and this test gives it no kind. Lean makes no `eq_def`
    or `eq_unfold` for a matcher. This test runs before `Lean.Meta.declFromEqLikeName`,
    which skips a matcher when the matcher state is loaded and accepts it when the
    state is empty, as without `loadExts`. So a matcher child gets the same kind in
    both cases. -/
private def matcherChildKind (env : Environment) (n : Name) : Option GeneratedKind :=
  match n with
  | .str p s =>
    let m := if isRegisteredMatcher env p then some p
      else if isRegisteredMatcher env (privateToUserName p) then some (privateToUserName p)
      else none
    m.bind fun m =>
      if !Meta.isEqnReservedNameSuffix s then some .auxiliary
      else if isTheorem env n && typeMentions env n m then some .member
      else none
  | _ => none

/-- The declarations that the `coinductive` command adds under a coinductive predicate
    `P`, next to its flat inductive `P._functor` (`Lean.Elab.Coinductive`): the
    eliminator `P.casesOn` and the unfolding theorem `P.functor_unfold`. Lean keeps no
    other record of them. -/
private def isCoinductiveCompanionName (s : String) : Bool :=
  s == "casesOn" || s == "functor_unfold"

/-- For a private name `p = _private.L.0.x`, the declarations `_private.M.0.x` of the
    other imported modules `M`. A module can realize a declaration under a private
    declaration of another module, and Lean names it with its own main module
    (`mkPrivateName`), so the parent `_private.L.0.x` does not exist. Each call reads
    the module list, so callers use it only for names that no other rule caught. -/
private def otherModulePrivates (env : Environment) (p : Name) : Array Name :=
  match privatePrefix? p with
  | none => #[]
  | some _ =>
    let u := privateToUserName p
    env.header.moduleNames.filterMap fun m =>
      let q := mkPrivateNameCore m u
      if q != p && env.contains q then some q else none

/-- Whether `n = _private.L.0.x.s` is an equation lemma (`eq_N`, `eq_def`,
    `eq_unfold`) that module `L` realized for a private definition or matcher
    `_private.M.0.x` of another module `M`. Lean names the lemma with the main module
    of the module that realizes it (`mkPrivateName`), so neither `_private.L.0.x` nor
    `x` exists. Example: `_private.Init.Data.Array.Lemmas.0.Array.mapM.map.eq_1` for
    `_private.Init.Data.Array.Basic.0.Array.mapM.map`. The search over the imported
    modules runs only for a private name with such a last part. -/
private def isOtherModulePrivateEqn (env : Environment) (n : Name) : Bool :=
  match n with
  | .str p s =>
    (privatePrefix? p).isSome &&
    (Meta.isEqnReservedNameSuffix s || s == "eq_def" || s == "eq_unfold") &&
    (otherModulePrivates env p).any fun q =>
      (isRegisteredMatcher env q || (env.find? q matches some (.defnInfo _))) &&
        isTheorem env n && typeMentions env n q
  | _ => false

/-- For a private name `_private.M.0.x`, `env` with main module `M`; otherwise `env`.
    Lean builds a private name that it reserves, such as the private method-spec
    theorem `_private.M.0.inst.beq_spec` (`Lean.Meta.mkSpecTheoremName`) or the
    equation lemma of a non-exposed definition (`Lean.Meta.declFromEqLikeName`), with
    `mkPrivateName env`, which reads the main module. After an import the main module
    is not `M`, so these tests reject the name unless they see `M` as the main module. -/
private def envOfPrivate (env : Environment) (n : Name) : Environment :=
  match privatePrefix? n with
  | some pp => env.setMainModule (pp.getPrefix.replacePrefix `_private .anonymous)
  | none => env

/-- The constructor lemmas that Lean makes for every constructor `C`
    (`Lean.Meta.mkInjectiveTheorems`, `Lean.Meta.mkSizeOfSpecLemmas`). Lean keeps no
    record of them other than the name under the constructor. -/
private def ctorLemmaNames : List String := ["inj", "injEq", "sizeOf_spec"]

/-- The definitions that Lean makes under an inductive type `T`. Lean tags most
    auxiliary recursors (`auxRecExt`), but not all of them: `noConfusionType`,
    `ctorIdx` (and `toCtorIdx`, a deprecated alias for enumeration types),
    `ctorElimType`, and the `brecOn` and
    `below` of an inductive predicate carry no tag. The list is Lean's own
    (`Lean.isAutoDecl`, Lean 4.31 and later) without `ndrec` and `ndrecOn`, which
    `Eq.ndrec` would match, and without `ofNat` (`enumHelperNames`). It adds `ibelow`
    and `binductionOn` from older Lean versions, and the indexed forms of mutual and
    nested types (`below_1`, `brecOn_2`). -/
private def isInductiveCompanionName (s : String) : Bool :=
  let indexed (pre : String) := (s.dropPrefix? pre).any fun t => t.toString.isNat
  ["casesOn", "recOn", "brecOn", "binductionOn", "below", "ibelow", "noConfusionType",
   "noConfusion", "ctorIdx", "toCtorIdx", "ctorElim", "ctorElimType"].contains s ||
  indexed "below_" || indexed "ibelow_" || indexed "brecOn_"

/-- The helpers that `deriving DecidableEq` adds to an enumeration type `T`
    without a declaration range (`Lean.Elab.Deriving.DecEq.mkEnumOfNat`): `T.ofNat`
    and the theorem `T.ofNat_ctorIdx`. They are `auxiliary`, not members: the derived
    instance reaches the constructors of `T` through `T.ofNat`, and the fold keeps
    those edges. A hand-written `OfNat.ofNat` has a declaration range, so this name
    rule does not reach it. -/
private def enumHelperNames : List String := ["ofNat", "ofNat_ctorIdx"]

/-- Whether `name` is registered as a type class. `Lean.isClass` reads the state of
    `classExtension`, which is empty without `loadExts`, so this reads the entries of
    the declaring module (as `isRegisteredInstance` does). A name of the current file
    (unit tests) is read from the state. -/
def isRegisteredClass (env : Environment) (name : Name) : Bool :=
  match env.getModuleIdxFor? name with
  | some modIdx => (classExtension.getModuleEntries env modIdx).any (·.name == name)
  | none => Lean.isClass env name

/-- The binder names of a `forall` type, outermost first. -/
private def forallBinderNames : Expr → Array Name
  | .forallE n _ b _ => #[n] ++ forallBinderNames b
  | _ => #[]

/-- The binder types of a `forall` type, outermost first. -/
private def forallBinderTypes : Expr → Array Expr
  | .forallE _ t b _ => #[t] ++ forallBinderTypes b
  | _ => #[]

/-- Whether `t` is a predicate type `∀ xs, Sort u` with at least one binder, the
    type of a motive. -/
private def isMotiveType : Expr → Bool
  | .forallE _ _ b _ => match b with
    | .sort _ => true
    | _ => isMotiveType b
  | _ => false

/-- Whether the motive type `t` has the shape that the recursor gives the motive of
    a type `T` of the block: `∀ (as : indices) (x : T ps as), Sort u`, where the
    index arguments of `T` are the bound `as`. A motive such as `T 0 → Prop` fixes
    an index, and Lean never makes one. -/
private def isRecMotiveFor (env : Environment) (numParams : Nat) (T : Name) (t : Expr) :
    Bool :=
  match env.find? T with
  | some (.inductInfo w) =>
    let ts := forallBinderTypes t
    ts.size == w.numIndices + 1 &&
    (ts.back?).any fun x =>
      x.getAppFn.isConstOf T && x.getAppNumArgs == numParams + w.numIndices &&
        (x.getAppArgs.extract numParams x.getAppNumArgs).all (·.isBVar)
  | _ => false

/-- Whether `n` has the signature that `IndPredBelow.mkBelow` gives the `below` or
    `brecOn` of a predicate `v` whose block has `k` motives (its types and nested
    types): the parameters of `v`, the motives (`motive`, or `motive_1` to
    `motive_k`, each a predicate `∀ xs, Sort u` over a type of the block), the indices and the major premise, and for `brecOn` then `F_1` to
    `F_k`. `numIndices` is the index count of the type that `n` recurses on: that of
    `v`, or for `below_N` and `brecOn_N` that of the recursor `rec_N` of the nested
    type, which can differ. Checked on Lean 4.28.0-rc1 and 4.36.0 for plain,
    parametric, mutual and nested predicates. A hand-written lookalike such as `C.brecOn (h : C 0) : C 0`
    does not have it. -/
private def hasIndPredBelowShape (env : Environment) (n : Name) (v : InductiveVal)
    (isBRecOn : Bool) (numIndices : Nat) : Bool :=
  let k := v.all.length + v.numNested
  let pre := v.numParams
  let motive (i : Nat) : Name := if k == 1 then `motive else .mkSimple s!"motive_{i + 1}"
  match env.find? n with
  | some ci =>
    let bs := forallBinderNames ci.type
    let ts := forallBinderTypes ci.type
    let major := pre + k + numIndices
    bs.size == major + 1 + (if isBRecOn then k else 0) &&
    (List.range k).all (fun i => bs[pre + i]? == some (motive i) &&
      (ts[pre + i]?).any fun t => isMotiveType t && t.getUsedConstants.any v.all.contains &&
        -- The motive of a type of the block, not of a nested type.
        (v.all[i]?).all fun T => isRecMotiveFor env pre T t) &&
    (!isBRecOn || (List.range k).all fun i => bs[major + 1 + i]? == some (.mkSimple s!"F_{i + 1}"))
  | none => false

/-- Whether `n` is the `below` inductive or the `brecOn` theorem that Lean makes for
    a recursive inductive predicate (`Lean.Meta.IndPredBelow.mkBelow`): `T.below` of
    kind `inductive` or `T.brecOn` of kind `theorem` under a safe, recursive inductive
    type `T`, or `H.below_N` or `H.brecOn_N` with `1 ≤ N ≤ numNested` under the first
    type `H` of a nested block. Lean tags neither one. For every safe recursive
    inductive type, Lean takes these names (for a type, as tagged definitions that rule
    3 catches), and a later declaration of the same name fails as already declared. So
    the test needs no range: a repository can give `T.below` a range with
    `add_decl_doc T.below`. It also needs no test that `T` is a predicate, which a type
    alias such as `inductive Q : Pred` would hide. A hand-written `T.below` under a
    non-recursive type, or a `T.below_99` or `T.brecOn_01` that Lean did not make,
    stays: the index must be written as Lean writes it (`Nat.repr`). Lean makes
    neither for a `class inductive` (`Lean.Elab.MutualInductive`), where a human can
    write `C.brecOn : True`. So the test also requires the type of `n` to name `T`
    (`typeMentions`), as the type of every generated `below` and `brecOn` does, the
    type of a `brecOn` to name `T.below`, and the signature that Lean gives them
    (`hasIndPredBelowShape`). -/
private def isIndPredBelow (env : Environment) (n : Name) : Bool :=
  match n with
  | .str p s =>
    match env.find? p with
    | some (.inductInfo v) =>
      -- The index `k` of `below_k` or `brecOn_k`, if valid: written as Lean writes it,
      -- `1 ≤ k ≤ numNested`, under the first type of the block.
      let index (pre : String) : Option Nat := (s.dropPrefix? pre).bind fun t =>
        (t.toString.toNat?).filter fun k =>
          v.all.head? == some p && 1 ≤ k && k ≤ v.numNested && toString k == t.toString
      -- The index count of the type that `n` recurses on (`hasIndPredBelowShape`).
      let indices (k : Option Nat) : Option Nat := match k with
        | none => some v.numIndices
        | some k => match env.find? (p.str s!"rec_{k}") with
          | some (.recInfo r) => some r.numIndices
          | _ => none
      let shape (isBRecOn : Bool) (k : Option Nat) :=
        (indices k).any (hasIndPredBelowShape env n v isBRecOn)
      let belowK := if s == "below" then some none else (index "below_").map some
      let brecK := if s == "brecOn" then some none else (index "brecOn_").map some
      v.isRec && !v.isUnsafe && typeMentions env n p &&
      ((belowK.any fun k => env.find? n matches some (.inductInfo _) && shape false k) ||
       (brecK.any fun k => env.find? n matches some (.thmInfo _) &&
         typeMentions env n (p ++ `below) && shape true k))
    | _ => false
  | _ => false

/-- Whether the last part of `n` is an equation suffix: `eq_N`, `eq_def` or
    `eq_unfold`. -/
def isEqnLikeName (n : Name) : Bool :=
  match n with
  | .str _ s => Meta.isEqnReservedNameSuffix s || s == "eq_def" || s == "eq_unfold"
  | _ => false

/-- What Lean records about `n` itself, without looking at its parent.

Records that only Lean writes decide first:
1. An internal name: a part that starts with `_` (`_proof_N`, `_sunfold`,
   `_unsafe_rec`, `_auxLemma`) or macro scopes (`Lean.Name.isInternal`). Lean names
   its auxiliary declarations this way. The frontend accepts such a name in source
   too (`def _x`), and probe-lean treats it as generated, as it always did.
2. A registered matcher (`isRegisteredMatcher`).
3. A tagged auxiliary recursor (`Lean.auxRecExt`: `casesOn`, `recOn`, `brecOn`,
   `binductionOn`, `below`, `ctorElim`, a constructor's `elim`) or a `noConfusion`
   (`Lean.isNoConfusion`). `auxRecExt` is read directly, because
   `Lean.isAuxRecursor` also returns true for the hand-written `Eq.ndrec`.
4. A recursor (`ConstantInfo.recInfo`).
5. The `below` inductive or the `brecOn` theorem of a recursive inductive predicate
   (`isIndPredBelow`).
6. An equation lemma: `eq_N`, `eq_def` or `eq_unfold` of a safe definition `f`
   (`Lean.Meta.declFromEqLikeName`), a `member`. It must be a theorem whose type
   names `f` (`typeMentions`): a metaprogram can add a range-less `f.eq_9 : True` or
   a definition named `f.eq_9`, and neither is one. With a range, an equation of a
   definition must be declared in the module of `f`: with the module system, Lean
   reserves neither `f.eq_9` nor its private form in a module that imports an `f`
   whose body is not exposed. Under a matcher it must also be a numbered `eq_N` in
   the private form that Lean gives matcher equations. Lean rejects a hand-written
   `f.eq_1` ("is a reserved name"), but a `f.eq_99 : True` written before `f` passes,
   and it cannot name `f`. Lean does not reserve `eq_unfold` under a matcher, so a
   human can write `m.match_1.eq_unfold`, and its type can name the matcher.

Rules 1 to 6 hold with a range too. A command such as `add_decl_doc` gives a
generated declaration a range (`add_decl_doc T.below`, `add_decl_doc f.eq_1`), so a
range does not prove that a human wrote it.

The other rules read a name that Lean reserves or gives its companions. A human can
write some of these names where Lean made nothing: `Color.red.inj` for a nullary
constructor, `Token.ctorIdx` for a `Prop`-valued inductive, `foo.match_1.eq_unfold`.
Lean records a declaration range for every declaration written in source, and none
for these generated ones. So the name rules apply only to a declaration without a
range (`declRangeExt`):
7. A child of a matcher (`matcherChildKind`): `eq_N` is a `member`, any other
   child is `auxiliary`. This rule runs before rule 6. Then an equation lemma of a
   private definition or matcher of another module (`isOtherModulePrivateEqn`).
8. Any other reserved name (`Lean.isReservedName`): a name that Lean realizes on
   demand, such as `congr_simp`, `hcongr_N`, `induct` and `fun_cases`.
9. A constructor lemma under a constructor, a companion under an inductive type
   (`ctorLemmaNames`, `isInductiveCompanionName`), or `casesOn` or `functor_unfold`
   under a coinductive predicate `P`, which has a flat inductive `P._functor`
   (`isCoinductiveCompanionName`).

Rules 6 and 8 run on the name as stored, with `M` as the main module for a private
name `_private.M.0.foo` (`envOfPrivate`), and on its user-facing name. A private
declaration keeps its equation lemmas and reserved names in the private form or the
public form, depending on whether `M` is a `module` file. -/
private def ownGeneratedKind (env : Environment) (n : Name)
    (hasRange : Bool := (declRangeExt.find? env n).isSome) : Option GeneratedKind :=
  let u := privateToUserName n
  -- Test the user-facing name too only when it differs. Test the name as stored in
  -- the environment of its declaring module (`envOfPrivate`).
  let both (f : Environment → Name → Bool) := f (envOfPrivate env n) n || (u != n && f env u)
  if u.isInternal || n.hasMacroScopes then some .auxiliary
  else if isRegisteredMatcher env n then some .auxiliary
  else if auxRecExt.isTagged env n || isNoConfusion env n then some .member
  else if env.find? n matches some (.recInfo _) then some .member
  else if isIndPredBelow env n then some .member
  else if !hasRange && (matcherChildKind env n).isSome then matcherChildKind env n
  else if both fun e m => (Meta.declFromEqLikeName e m).any fun (f, sfx) =>
      isTheorem env n && typeMentions env n f && (!hasRange ||
        -- Lean realizes a matcher equation in the module that uses it, as a private
        -- copy, so `add_decl_doc` can give it a range in another module.
        if isRegisteredMatcher env f then
          (privatePrefix? n).isSome && Meta.isEqnReservedNameSuffix sfx
        -- With the module system, Lean does not reserve `f.eq_9` or its private form
        -- in a module that imports an `f` whose body is not exposed (checked on
        -- 4.36.0), so a human can write either one there.
        else env.getModuleIdxFor? n == env.getModuleIdxFor? f) then some .member
  else if hasRange then none
  -- An equation name that rule 6 rejected (its type does not name the definition)
  -- is not a reserved name that Lean made.
  else if both isReservedName && !isEqnLikeName n then some .auxiliary
  else if isOtherModulePrivateEqn env n then some .member
  else
    match n with
    | .str p s =>
      if (ctorLemmaNames.contains s && env.find? p matches some (.ctorInfo _)) ||
         (isInductiveCompanionName s && env.find? p matches some (.inductInfo _))
      then
        some .member
      -- The coinductive companions are `auxiliary`: their values go through the flat
      -- inductive `P._functor`, whose constructor types can name a `sorry` carrier
      -- that a trusted `P` hides from the walk. The fold keeps that path.
      else if (enumHelperNames.contains s && env.find? p matches some (.inductInfo _)) ||
              (isCoinductiveCompanionName s &&
                env.find? (p ++ `_functor) matches some (.inductInfo _)) then
        some .auxiliary
      else none
    | _ => none

/-- How Lean generated `name`, or `none` for a declaration that a human wrote.

A declaration is generated when Lean records it as generated (`ownGeneratedKind`),
when it is the default constructor `S.mk` of a structure `S`, or when it has no
declaration range and its parent name is generated. The parent rule covers what Lean
derives from a generated declaration, such as `Nat.brecOn.go` and the constructors
of a `below` inductive. Such a child is `auxiliary` whatever the kind of its parent,
so the fold looks through it: a range-less `Color.rec.user` that a metaprogram adds
loses its edge but not the dependencies under it. Every declaration written in
source has a range, so a human-written `Color.rec.user` stays. A range does not
prove the converse: some generated declarations carry one, such as the `ext` and
`ext_iff` lemmas of `@[ext]`. They stay atoms, as before this test.

The `structure` command names the constructor `mk` unless the source gives another
name. That constructor is a member of its structure, and the output keeps no edge to
it. Every other constructor stays: a named structure constructor such as `And.intro`
and the constructors of an inductive type such as `Color.red` and `Box.mk`. The test
reads only the name, so `structure S where mk ::` counts as the default, even though
its selection range points to the written `mk`. A structure constructor does not
make its children generated: a human can write `Point.mk.foo`.

For a private name `_private.M.0.a.b.c`, the parents are `a.b` and `a`, each in its
private and its public form. When the private form does not exist, the private form
of another module counts (`otherModulePrivates`).

`hasRange` says whether the declaration has a range. It defaults to the range that
the environment holds for `name`. For a name that several project modules declare,
that is the range in the module the importer kept, which can lack the range that a
selected module wrote in source. `getProjectDeclsFrom` passes the selected one.

Lean's own test for this is `Lean.isAutoDecl` (4.31 and later; renamed
`isAutoDeclOrPrivate_Internal` by 4.35). It
is in `CoreM`, absent from Lean 4.28 to 4.30, and adds tests that do not fit here:
any `proof_` or `match_` prefix and any `ofNat` under an inductive type (which
would catch `OfNat.ofNat`). -/
def generatedKind (env : Environment) (name : Name)
    (hasRange : Bool := (declRangeExt.find? env name).isSome) : Option GeneratedKind := Id.run do
  if let some k := ownGeneratedKind env name hasRange then return some k
  if let some (.ctorInfo c) := env.find? name then
    if name matches .str _ "mk" && isStructure env c.induct then return some .member
  if hasRange then return none
  -- `Name.append` rejects two names with macro scopes; such a name is caught above.
  let priv := privatePrefix? name
  -- Only a declaration can be a generated parent. A namespace such as `Foo` in
  -- `Foo.bar` is not one, and skipping it keeps this loop cheap: it runs for every
  -- dependency name. An internal namespace part is caught above by `isInternal`.
  let mut p := (privateToUserName name).getPrefix
  while !p.isAnonymous do
    if env.contains p && (ownGeneratedKind env p).isSome then return some .auxiliary
    if let some pp := priv then
      let q := pp ++ p
      if env.contains q then
        if (ownGeneratedKind env q).isSome then return some .auxiliary
      -- A parent private to another module, such as the matcher of
      -- `_private.L.0.f.match_1.splitter` that module `M` declares.
      else if (otherModulePrivates env q).any (ownGeneratedKind env · |>.isSome) then
        return some .auxiliary
    p := p.getPrefix
  return none

/-- Whether Lean generated `name` (`generatedKind`). probe-lean emits no atom for a
    generated declaration and drops every dependency edge to it. -/
def isGeneratedDecl (env : Environment) (name : Name) : Bool :=
  (generatedKind env name).isSome

/-- A generated declaration of kind `member`: not folded through. -/
def isStructuralMember (env : Environment) (name : Name) : Bool :=
  generatedKind env name == some .member

def valueOf : ConstantInfo → Option Expr
  | .defnInfo v   => some v.value
  | .thmInfo v    => some v.value
  | .opaqueInfo v => some v.value
  | _             => none

/-- `constChildren`: type constants ++ value constants (++ constructors, for an
inductive. That case is never reached, because inductives are not foldable). -/
def children (env : Environment) (c : Name) : Array Name :=
  match env.find? c with
  | some (.axiomInfo v)  => v.type.getUsedConstants
  | some (.defnInfo v)   => v.type.getUsedConstants ++ v.value.getUsedConstants
  | some (.thmInfo v)    => v.type.getUsedConstants ++ v.value.getUsedConstants
  | some (.opaqueInfo v) => v.type.getUsedConstants ++ v.value.getUsedConstants
  | some (.ctorInfo v)   => v.type.getUsedConstants
  | some (.recInfo v)    => v.type.getUsedConstants
  | some (.inductInfo v) => v.type.getUsedConstants ++ v.ctors.toArray
  | some (.quotInfo _)   => #[]
  | none                 => #[]

inductive Cls where | emitted | foldable | ignored | unresolved
  deriving DecidableEq

structure Ctx where
  env : Environment
  prefixes : Array Name

def Ctx.isProject (c : Ctx) (n : Name) : Bool :=
  match c.env.getModuleIdxFor? n with
  | none => false
  | some idx =>
    match c.env.allImportedModuleNames[idx.toNat]? with
    | none => false
    | some m => c.prefixes.any fun p => m == p || m.toString.startsWith (p.toString ++ ".")

def Ctx.classify (c : Ctx) (n : Name) : Cls :=
  match c.env.find? n with
  | none => .unresolved
  | some info =>
    let isProj := c.isProject n
    let notEmitted := isGeneratedDecl c.env n || (isProj && (declRangeExt.find? c.env n).isNone)
    if notEmitted then
      if isStructuralMember c.env n then .ignored
      else match valueOf info with
        | some _ => .foldable
        | none   => .ignored
    else if isProj then .emitted
    else .ignored

/-- The constants that the statement of a generated equation lemma `f.eq_N`,
`f.eq_def` or `f.eq_unfold` names, as `equationStatementNames` in
`ProbeLean/Analysis.lean`. The fold does not enter the lemma, but it adds an edge to
each emitted constant that its statement names. -/
def eqTargets (env : Environment) (n : Name) : Array Name :=
  match n with
  | .str _ s =>
    if !(Meta.isEqnReservedNameSuffix s || s == "eq_def" || s == "eq_unfold") then #[]
    else if generatedKind env n != some .member then #[]
    else ((env.find? n).map (·.type.getUsedConstants)).getD #[]
  | _ => #[]

/-- The emitted constants that an ignored occurrence `d` adds (`eqTargets`). -/
def Ctx.memberTargets (c : Ctx) (d : Name) : Array Name :=
  (eqTargets c.env d).filter fun f => c.classify f == .emitted

/-- Naive closure: fresh visited set per query, no cross-root memo. -/
partial def closure (c : Ctx) (n : Name) (acc : Std.HashSet Name)
    (seen : Std.HashSet Name) : Std.HashSet Name × Std.HashSet Name :=
  if seen.contains n then (acc, seen) else
  let seen := seen.insert n
  (children c.env n).foldl (init := (acc, seen)) fun (acc, seen) d =>
    match c.classify d with
    | .emitted  => (acc.insert d, seen)
    | .foldable => closure c d acc seen
    | .ignored  => ((c.memberTargets d).foldl (·.insert ·) acc, seen)
    | _         => (acc, seen)

/-- Everything reachable through `raw`'s foldable occurrences. Unfiltered: the
per-bucket subtraction happens at the routing step, as `mergeFolded` does it. -/
def reachFor (c : Ctx) (raw : Array Name) : Std.HashSet Name := Id.run do
  let mut acc : Std.HashSet Name := {}
  for d in raw do
    match c.classify d with
    | .foldable =>
      -- One fresh visited set per occurrence, mirroring `foldedDepsFrom`.
      let (acc', _) := closure c d acc {}
      acc := acc'
    | .ignored => for f in c.memberTargets d do acc := acc.insert f
    | _ => pure ()
  return acc

def sorted (s : Std.HashSet Name) : Array Name :=
  s.toArray.qsort fun a b => a.toString < b.toString

/-- The source body and the functions of the block that Lean stores for the equation
lemmas of a recursive definition, from any of the three stores. `find?` reads the
declaring module's entries, so it works without `loadExts`. -/
def storedBlock (env : Environment) (name : Name) : Option (Expr × Array Name) :=
  (Elab.WF.eqnInfoExt.find? env name |>.map fun i => (i.value, i.declNames)) <|>
  (Elab.Structural.eqnInfoExt.find? env name |>.map fun i => (i.value, i.declNames)) <|>
  (Elab.PartialFixpoint.eqnInfoExt.find? env name |>.map fun i => (i.value, i.declNames))

/-- Render a name the way the artifact does: `probeRef` prints the raw name,
private prefix kept (`_private.M.0.Bar.foo`). -/
def render (n : Name) : String := n.toString

def main (args : List String) : IO Unit := do
  let prefixes := (args.map fun s => s.toName).toArray
  initSearchPath (← findSysroot)
  let env ← importModules (prefixes.map fun p => ({ module := p } : Import)) {}
    (trustLevel := 1024) (level := OLeanLevel.private)
  let c : Ctx := { env, prefixes }
  let mut rows : Array String := #[]
  for (name, ci) in env.constants.map₁.toList do
    unless c.isProject name && !isGeneratedDecl env name do continue
    match ci with
    | .ctorInfo _ | .recInfo _ => continue
    | _ => pure ()
    unless (declRangeExt.find? env name).isSome do continue
    let typeRaw := ci.type.getUsedConstants
    -- An inductive has no value: its constructor signatures are its term
    -- occurrences, as in `ctorTypesOf` and `getDependencies`.
    let valRaw := match ci with
      | .inductInfo v =>
        (v.ctors.toArray.flatMap fun k =>
          (env.find? k).elim #[] (·.type.getUsedConstants)).filter (· != name)
      | .defnInfo v =>
        -- A function of a recursive block adds the other functions of the block that
        -- its stored source body names, as `blockCalleesOf` does (issue #172).
        -- Like `extract`, it adds no generated function and none without a
        -- range, so the fold never follows an added name. `extract` also drops an
        -- edge from a clean function to a tainted one. This script has no taint
        -- verdict, but the added names are atoms the fold does not enter, so the
        -- extra direct names change no row.
        v.value.getUsedConstants ++ (storedBlock env name).elim #[] fun (b, block) =>
          b.getUsedConstants.filter fun d => d != name && block.contains d &&
            !isGeneratedDecl env d && (declRangeExt.find? env d).isSome
      | _ => (valueOf ci).elim #[] Expr.getUsedConstants
    -- Every recovered edge is a term edge: `type-dependencies` is left exactly
    -- as `partitionDeps` produced it, so the fold cannot perturb `specs`.
    let directTerm := valRaw.filter fun d => !isGeneratedDecl env d && c.isProject d
    let reach := (reachFor c typeRaw).insertMany (reachFor c valRaw)
    let mut termAdd : Std.HashSet Name := {}
    for t in reach do
      unless directTerm.contains t || t == name do termAdd := termAdd.insert t
    for t in sorted termAdd do
      rows := rows.push s!"{render name}\tterm\t{render t}"
  -- Deduplicated after rendering: two different raw names can print as one
  -- string (`extract` warns about exactly this), and then they are one row.
  let mut seen : Std.HashSet String := {}
  for r in rows.qsort (· < ·) do
    unless seen.contains r do
      seen := seen.insert r
      IO.println r
