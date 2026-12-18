/-
  Declaration analysis for extracting atoms from a Lean environment.
-/
import Lean
import ProbeLean.Types
import ProbeLean.Attrs
import ProbeLean.Environment
import ProbeLean.AxiomCheck
import ProbeLean.Trust
import ProbeLean.SpecFramework

namespace ProbeLean

open Lean

/-- Get the display name (last component) of a declaration name -/
def getDisplayName (name : Name) : String :=
  match name with
  | .str _ s => s
  | .num _ n => toString n
  | .anonymous => ""

/-- Check if a string contains a substring -/
def containsSubstring (s : String) (sub : String) : Bool :=
  (s.splitOn sub).length > 1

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

/-- The module name of a constant, against a module-name array fetched once.
    `Environment.allImportedModuleNames` *builds* its array on every call
    (`header.modules.map (·.module)`, ~3000 entries on a Mathlib-backed project). So a
    per-constant loop fetches it once and passes it here. -/
def moduleNameOf (modNames : Array Name) (env : Environment) (name : Name) : Option Name :=
  env.getModuleIdxFor? name >>= fun idx => modNames[idx.toNat]?

/-- Whether a declaration belongs to the project, as a set of module *indices*.

The obvious formulation resolves the constant's module name, then prefix-matches it
against every project module. It builds a string per comparison. That is fine once,
but in bulk it is the main cost of extraction. `declInfoToAtom` tests every
dependency occurrence of every emitted declaration. On a 190-module project with
proof-term dependencies included, that is tens of thousands of tests. Deciding
membership per *module* up front turns each test into a hash lookup, and made
`extract` on SPQR 8× faster. Building a filter is one pass over the environment's
module names with a hash lookup each, which takes milliseconds. -/
structure ProjectFilter where
  moduleIdxs : Std.HashSet Nat
  /-- Constants that count as selected whatever module the environment attributes
      them to: a merged declaration emitted from a selected declaring module while
      the importer attributed the name to an unselected one (`mergedDeclInfo`). Its
      callers' edges to it must then be project edges, not `*-external` ones, so the
      emitted graph connects to the atom (`ProjectFilter.withNames`). -/
  names : Std.HashSet Name := {}

/-- Precompute the module indices of exactly `projectModules`. Membership is by module
    identity, not by name prefix. The callers pass P, the project modules of the
    import closure (`Closure.computeClosure`), or the emitted set. So every project
    module is named and nothing else is one. -/
def mkProjectFilter (env : Environment) (projectModules : Array Name) : ProjectFilter :=
  Id.run do
    let project := Std.HashSet.ofArray projectModules
    let names := env.allImportedModuleNames
    let mut idxs : Std.HashSet Nat := {}
    for i in [:names.size] do
      if h : i < names.size then
        if project.contains names[i] then
          idxs := idxs.insert i
    return { moduleIdxs := idxs }

/-- Whether `name` is declared in one of the project's modules, or is one of
    `pf.names`. -/
def ProjectFilter.contains (pf : ProjectFilter) (env : Environment) (name : Name) : Bool :=
  (match env.getModuleIdxFor? name with
    | some idx => pf.moduleIdxs.contains idx.toNat
    | none => false) ||
  pf.names.contains name

/-- `pf` with `extra` counted as selected (`ProjectFilter.names`). -/
def ProjectFilter.withNames (pf : ProjectFilter) (extra : Array Name) : ProjectFilter :=
  { pf with names := extra.foldl (init := pf.names) fun s n => s.insert n }

/-- Whether `name` is registered in Lean's instance table: the `instance` keyword,
    `scoped instance`, or an `attribute [instance] name` command, however the
    constant is named. Read from the declaring module's extension **entries**, the
    way `getStructureInfo?` reads structures. probe-lean imports with
    `loadExts := false`, and then every extension's *state* is its initial value.
    So `Meta.isInstanceCore` (which reads the state) is `false` for every imported
    constant. A locally elaborated constant has no module index and falls
    back to the live state. An `attribute [instance]` issued from a *different*
    module than the declaration is not seen (issue #111). -/
def isRegisteredInstance (env : Environment) (name : Name) : Bool :=
  match env.getModuleIdxFor? name with
  | some modIdx =>
    (Meta.instanceExtension.ext.getModuleEntries env modIdx).any fun
      | .global e => e.globalName? == some name
      | .scoped _ e => e.globalName? == some name
  | none => Meta.isInstanceCore env name

/-- Determine the kind of a declaration -/
def getDeclKind (env : Environment) (name : Name) (info : ConstantInfo) : DeclKind :=
  match info with
  | .defnInfo defInfo =>
    if isRegisteredInstance env name then
      .instance
    else if env.isProjectionFn name then
      .projection
    else if defInfo.hints.isAbbrev then
      .abbrev
    else
      .def
  -- Lean compiles the projection of a Prop-valued field or class parent as a
  -- theorem (issue #115).
  | .thmInfo _ => if env.isProjectionFn name then .projection else .theorem
  | .inductInfo _ =>
    -- Check if it's a class, structure, or plain inductive
    if isRegisteredClass env name then
      .class
    else if Lean.isStructure env name then
      .structure
    else
      .inductive
  | .axiomInfo _ => .axiom
  | .opaqueInfo _ => .opaque
  | .quotInfo _ => .quot
  | .ctorInfo _ => .def  -- Constructors are treated as defs
  | .recInfo _ => .def   -- Recursors are treated as defs

/-- Separated type-level and term-level dependencies of a constant -/
structure DependencyInfo where
  typeDeps : Array Name
  termDeps : Array Name
  all : Array Name

/-- The defining value of a constant: a definition's body, a theorem's proof term,
or an `opaque`'s body.

Reads the field directly instead of calling `ConstantInfo.value?`. That function
gates theorems and `opaque`s behind an `allowOpaque` flag, and its treatment of
theorems changed in Lean 4.30 (`some value` → `if allowOpaque then … else none`).
Because the flag has a default, the change was source-compatible. probe-lean kept
compiling and silently emitted empty `term-dependencies` for **every** theorem on
releases built against Lean ≥ 4.30. This erased all proof edges from the
dependency graph and let `sorry`-tainted theorems be upgraded to
`transitively-verified`. Matching on `ConstantInfo` cannot regress that way.
`AxiomCheck.constChildren` reads the same fields for the same reason. -/
def valueOf : ConstantInfo → Option Expr
  | .defnInfo v   => some v.value
  | .thmInfo v    => some v.value
  | .opaqueInfo v => some v.value
  -- Deliberately exhaustive, no wildcard: a future value-bearing
  -- `ConstantInfo` constructor must fail compilation here rather than be
  -- silently dropped the way `value?` silently dropped theorem proofs.
  | .axiomInfo _  => none
  | .quotInfo _   => none
  | .inductInfo _ => none
  | .ctorInfo _   => none
  | .recInfo _    => none

/-- The types of an inductive's constructors (empty for any other constant). An inductive
has no value: its constructor signatures are its definition. -/
def ctorTypesOf (env : Environment) : ConstantInfo → Array Expr
  | .inductInfo v => v.ctors.toArray.filterMap fun c => (env.find? c).map (·.type)
  | _ => #[]

/-- The source body and the block that Lean stores for the equation lemmas of a
recursive definition: `EqnInfo.value` and `EqnInfo.declNames` of the well-founded,
structural or `partial_fixpoint` store. `declNames` are the functions of the
recursive block (the SCC of a `mutual` block that Lean compiles together, `where` and
`let rec` helpers included), the definition itself among them.

`MapDeclarationExtension.find?` reads the entries of the declaring module by binary
search. probe-lean imports with `loadExts := false`, so the state of an imported
extension is empty and the entries are the only source (see `isRegisteredInstance`).
probe-lean imports at `OLeanLevel.private`, where the entries also hold the
definitions that a `module` file does not expose. A constant elaborated in the
current file (unit tests) is read from the state.

Lean registers an entry for each function of a block that it compiles by
structural, well-founded or `partial_fixpoint` recursion (`inductive_fixpoint` and
`coinductive_fixpoint` included), also for a block of one function, but none for a theorem or a definition of a `Prop` (`registerEqnsInfo`).
A recursive `partial def` or `unsafe def` has no entry. -/
def storedEqnInfoOf (env : Environment) (name : Name) : Option (Expr × Array Name) :=
  (Elab.WF.eqnInfoExt.find? env name |>.map fun i => (i.value, i.declNames)) <|>
  (Elab.Structural.eqnInfoExt.find? env name |>.map fun i => (i.value, i.declNames)) <|>
  (Elab.PartialFixpoint.eqnInfoExt.find? env name |>.map fun i => (i.value, i.declNames))

/-- The functions of the recursive block of definition `info` that its stored source
body names, other than `info` itself (`storedEqnInfoOf`). With them, `getDependencies`
gives the rule of docs/schema.md, section "Recursive definitions": the term
dependencies of a definition are the constants of its compiled value plus these
names, never fewer. Empty for any other constant (a recursive `opaque` included) and
for a definition without an entry.

Lean compiles a block of several functions so that the compiled value of a function
names none of the functions of the block that it calls: a hidden function
`f._mutual` or `f.mutual` that each function wraps, or a `brecOn` term that reaches
the bodies of the whole block. The stored body names them, except a call inside a
proof that Lean abstracts into `f._proof_N`.

Only names of the block are taken from the stored body. The rest of the body is
not used, because the compiled value can lack a constant that the source body names:
a `@[wf_preprocess]` lemma can rewrite it away. If such a constant is tainted, an
edge to it makes the graph disagree with the kernel walk.

`tainted` is the kernel walk's verdict (`TaintResult.tainted`). An edge to a
tainted function of the block is kept only if `info` is tainted too. The functions of
a block share one compiled body, but each one also has its own signature, and the
walk can find a `sorry` through the signature of one function only. An edge from a
clean function to it would make the graph disagree with the walk (`check-graph.py`:
"graph says tainted, oracle says clean"). The default taints nothing, so the taint
filter keeps every edge.

A function of the block that Lean generated (`isGeneratedDecl`) or that has no
declaration range is not added. It is never an atom, so the fold can follow it,
and the fold reads values that the walk does not (the body of a trusted constant,
for example). Such a function keeps the edges it has from the compiled value. -/
def blockCalleesOf (env : Environment) (info : ConstantInfo)
    (tainted : Name → Bool := fun _ => false) : Array Name :=
  match info with
  | .defnInfo _ => match storedEqnInfoOf env info.name with
    | some (body, block) =>
      if block.size ≤ 1 then #[]
      else
        let hostTainted := tainted info.name
        body.getUsedConstants.filter fun c =>
          c != info.name && block.contains c && (hostTainted || !tainted c) &&
            !isGeneratedDecl env c && (declRangeExt.find? env c).isSome
    | none => #[]
  | _ => #[]

/-- Get the dependencies of a constant, separated into type and term.

`ctorTypes` (from `ctorTypesOf`) are an inductive's constructor signatures. The
constants they use, other than the inductive itself, are term dependencies, like a
definition's body: `inductive Matches (p : Prop) | keep : Kept p → Matches p` depends on `Kept`.
Without them a consumer that copies an inductive by its dependencies misses the
types its constructors mention. They stay out of `typeDeps`. `computeSpecs` reads
the dependencies of theorems only, so these edges do not change `specs`.

`blockCallees` (from `blockCalleesOf`) are the functions of a recursive block that
the stored source body of a definition names, which its compiled value does not name
(issue #172). The rule (docs/schema.md, section "Recursive definitions"): the term
dependencies are the constants of the compiled value plus `blockCallees`, never fewer.
The stored body does not replace the compiled value: it lacks the termination proof,
whose lemmas the kernel checks, and the kernel walk that decides
`verification-status` reads the compiled value. -/
def getDependencies (info : ConstantInfo) (ctorTypes : Array Expr := #[])
    (blockCallees : Array Name := #[]) : DependencyInfo :=
  let type := info.type
  let value := valueOf info
  let typeConsts := type.getUsedConstants
  let ctorConsts := (ctorTypes.flatMap (·.getUsedConstants)).filter (· != info.name)
  let extraConsts := ctorConsts ++ blockCallees
  let valueConsts := match value with
    | some v => v.getUsedConstants
    | none => #[]
  -- `getUsedConstants` returns each name once. Only the added constants can repeat
  -- a name, so only they need the quadratic `eraseDups`.
  let valueConsts := if extraConsts.isEmpty then valueConsts
    else (valueConsts ++ extraConsts).toList.eraseDups.toArray
  let all := (typeConsts ++ valueConsts).toList.eraseDups.toArray
  let sortByName (arr : Array Name) := arr.qsort fun a b => a.toString < b.toString
  { typeDeps := sortByName typeConsts, termDeps := sortByName valueConsts, all := sortByName all }

/-- Deduplicate and sort names by their string form, the project's determinism
convention (P14). -/
def sortDedupNames (arr : Array Name) : Array Name :=
  let s : Std.HashSet Name := arr.foldl (init := {}) fun s n => s.insert n
  s.toArray.qsort fun a b => a.toString < b.toString

/-- Get source file path for a module (relative to project root).
    Converts component-wise via `moduleNameToRelPath`. `Name.toString` wraps
    non-identifier components in guillemets (`Misc/«Real-EReal-ENNReal».lean`), a
    path that never exists on disk. With it, such modules lose their source location
    (and with it code text and source attributes). -/
def getModuleSourcePath (_env : Environment) (projectPath : System.FilePath) (modName : Name) : IO (Option String) := do
  let some rel := moduleNameToRelPath modName | return none
  let relPath := rel ++ ".lean"
  let fullPath := projectPath / relPath
  if ← fullPath.pathExists then
    return some relPath
  return none

/-- Get declaration source location -/
def getDeclSourceLoc (env : Environment) (name : Name) : Option CodeTextInfo :=
  match declRangeExt.find? env name with
  | some ranges =>
    some {
      linesStart := ranges.range.pos.line
      linesEnd := ranges.range.endPos.line
    }
  | none => none

/-- `name`'s declaration range as module `modName` registered it. `getDeclSourceLoc`
    reads the module the environment attributes `name` to, which for a name several
    modules declare is only one of them. -/
def declSourceLocIn (env : Environment) (modName name : Name) : Option CodeTextInfo := do
  let idx ← env.getModuleIdx? modName
  let (_, ranges) ← (declRangeExt.getModuleEntries env idx).binSearch (name, default)
    fun a b => Name.quickLt a.1 b.1
  return { linesStart := ranges.range.pos.line, linesEnd := ranges.range.endPos.line }

/-- Extract the source file path from Aeneas docstring `Source: 'path'` pattern -/
def extractSourceFromDocstring (doc : String) : Option String :=
  let pattern := "Source: '"
  let parts := doc.splitOn pattern
  if h : parts.length >= 2 then
    let afterPattern := parts[1]
    let quoteParts := afterPattern.splitOn "'"
    if h2 : quoteParts.length >= 1 then
      some quoteParts[0]
    else none
  else none

/-- Get docstring for a constant from the environment -/
def getDeclDocstring (env : Environment) (name : Name) : IO (Option String) :=
  Lean.findDocString? env name

/-- The word that marks a declaration as a primary spec when its docstring contains
    it. See `docMarksPrimarySpec`. -/
def primarySpecMarker : String := "primary-spec"

/-- Whether a docstring contains `primarySpecMarker` as a whole word. The match is
    case-sensitive. The characters on both sides of the word are the start or end
    of the text, ASCII whitespace (space, tab, line feed, vertical tab, form feed,
    carriage return), or ASCII punctuation other than `-` and `_`. Any other
    character next to the word prevents a match, for example a control character
    or any non-ASCII character. Lean has no Unicode letter test (`Char.isAlphanum`
    knows only ASCII), so this is the safe side: a missed marker is visible, and a
    wrong one changes `primary-spec`. So `` `primary-spec` `` and `primary-spec.`
    match, and `primary-specs`, `non-primary-spec`, `primary-spec_foo` and
    `éprimary-spec` do not. The scan works on a `Char` array, because the
    `String.Pos` API differs across the supported Lean versions. -/
def docMarksPrimarySpec (doc : String) : Bool := Id.run do
  let cs := doc.toList.toArray
  let pat := primarySpecMarker.toList.toArray
  -- A boundary is ASCII whitespace, or ASCII punctuation (33 to 126, not a letter
  -- or a digit) other than `-` and `_`.
  let isBoundary (c : Char) : Bool :=
    c == ' ' || (c.toNat ≥ 9 && c.toNat ≤ 13) ||
      (c.toNat ≥ 33 && c.toNat ≤ 126 && !c.isAlphanum && c != '-' && c != '_')
  if cs.size < pat.size then return false
  for i in [0:cs.size - pat.size + 1] do
    let mut eq := true
    for j in [0:pat.size] do
      if cs[i + j]! != pat[j]! then
        eq := false
        break
    if !eq then continue
    let beforeOk := i == 0 || isBoundary cs[i - 1]!
    let afterOk := i + pat.size == cs.size || isBoundary cs[i + pat.size]!
    if beforeOk && afterOk then return true
  return false

/-- Whether the docstring of `name` marks it as a primary spec
    (`docMarksPrimarySpec`). `findDocString?` also returns a docstring inherited
    with `@[inherit_doc]`, so such a declaration is marked when its source is. -/
def hasPrimarySpecMarker (env : Environment) (name : Name) : IO Bool := do
  match ← getDeclDocstring env name with
  | some doc => return docMarksPrimarySpec doc
  | none => return false

/-- Get the Rust source path from the docstring of a declaration.
    If no source is found and the name does not end with _body, try the _body variant. -/
def getDeclRustSource (env : Environment) (name : Name) : IO (Option String) := do
  -- First try the declaration itself
  match ← getDeclDocstring env name with
  | some doc =>
    match extractSourceFromDocstring doc with
    | some source => return some source
    | none =>
      -- No source in docstring, try _body variant if applicable
      if !name.toString.endsWith "_body" then
        let bodyName := name.appendAfter "_body"
        if env.find? bodyName |>.isSome then
          match ← getDeclDocstring env bodyName with
          | some bodyDoc => return extractSourceFromDocstring bodyDoc
          | none => return none
        else return none
      else return none
  | none =>
    -- No docstring, try _body variant if applicable
    if !name.toString.endsWith "_body" then
      let bodyName := name.appendAfter "_body"
      if env.find? bodyName |>.isSome then
        match ← getDeclDocstring env bodyName with
        | some bodyDoc => return extractSourceFromDocstring bodyDoc
        | none => return none
      else return none
    else return none

/-- Check if a source path indicates a relevant (crate-internal) function -/
def isRelevantSource (source : Option String) (crate : String) : Bool :=
  match source with
  | none => false  -- No source info -> not relevant
  | some s =>
    -- Must contain crate name and not be from external sources
    containsSubstring s crate &&
    !s.startsWith "/" &&  -- External paths start with /rustc/ or /cargo/
    !containsSubstring s "/cargo/registry/"

-- ============================================================
-- Neutral codomain facts (pure, .olean-derived)
-- Computed here, once, during the environment walk, so an external classifier
-- can reconstruct a declaration's codomain shape from these primitives plus its
-- own catalogue without re-walking the environment.
-- ============================================================

/-- Strip leading `∀`/`→` binders, returning the result type. The body can
contain loose bvars, but head/last-arg inspection does not look inside them. -/
partial def stripForalls : Expr → Expr
  | .forallE _ _ body _ => stripForalls body
  | e => e

/-- The head constant of a declaration's result type, if any. Approximate: it
does not unfold reducible aliases (see the validation gate). -/
def codomainHeadOf (type : Expr) : Option Name :=
  match (stripForalls type).getAppFn with
  | .const n _ => some n
  | _ => none

/-- True when the final application argument of `e` is the constant `Bool`. -/
def lastArgIsBool (e : Expr) : Bool :=
  match e.getAppArgs.back? with
  | some (.const n _) => n == `Bool
  | _ => false

/-- True when the result type (after stripping `∀`/`→` binders) is `Sort 0`, that
is, a `Prop`. Neutral primitive emitted per atom (independent of any domain
catalogue) so a downstream tool can reconstruct the codomain shape. -/
def codomainIsPropOf (type : Expr) : Bool :=
  match stripForalls type with
  | .sort .zero => true
  | _ => false

/-- True when the result type (after stripping `∀`/`→` binders) is `Sort u` with `u`
not syntactically zero: a type former such as `abbrev T : Type := Nat`. A polymorphic
`Sort u` counts. Like `codomainIsPropOf`, it does not unfold aliases. -/
def codomainIsTypeOf (type : Expr) : Bool :=
  match stripForalls type with
  | .sort .zero => false
  | .sort _ => true
  | _ => false

/-- Information about a declaration for analysis -/
structure DeclInfo where
  name : Name
  displayName : String
  moduleName : Name
  kind : DeclKind
  dependencies : Array Name
  typeDependencies : Array Name
  termDependencies : Array Name
  sourceInfo : Option CodeTextInfo
  /-- Result-type head constant (approximate, see `codomainHeadOf`). -/
  codomainHead : Option Name := none
  /-- Result type is `Sort 0` (a `Prop`). Neutral primitive (see
      `codomainIsPropOf`). -/
  codomainIsProp : Bool := false
  /-- Result type is a `Sort` other than `Prop` (see `codomainIsTypeOf`). -/
  codomainIsType : Bool := false
  /-- Final application arg of the result type is `Bool`. Neutral primitive (see
      `lastArgIsBool`). -/
  codomainLastArgIsBool : Bool := false
  /-- Step program head of a theorem (see `stepProgramHeadOf`), else of the axiom
      parent of a companion (`companionParentHead`). Raw `Name`, private prefix kept.
      `none` for every other kind. -/
  stepProgramHead : Option Name := none

/-- Analyze a single declaration. `modNames` is `env.allImportedModuleNames`, fetched
    once by the caller (see `moduleNameOf`). `tainted` is the kernel walk's verdict,
    for `blockCalleesOf`. -/
def analyzeDecl (env : Environment) (modNames : Array Name) (name : Name) (info : ConstantInfo)
    (tainted : Name → Bool := fun _ => false) : DeclInfo :=
  let displayName := getDisplayName name
  let moduleName := moduleNameOf modNames env name |>.getD .anonymous
  let kind := getDeclKind env name info
  let deps := getDependencies info (ctorTypesOf env info) (blockCalleesOf env info tainted)
  let sourceInfo := getDeclSourceLoc env name
  { name, displayName, moduleName, kind,
    dependencies := deps.all,
    typeDependencies := deps.typeDeps,
    termDependencies := deps.termDeps,
    sourceInfo,
    codomainHead := codomainHeadOf info.type,
    codomainIsProp := codomainIsPropOf info.type,
    codomainIsType := codomainIsTypeOf info.type,
    codomainLastArgIsBool := lastArgIsBool (stripForalls info.type),
    stepProgramHead := match info with
      | .thmInfo t => (stepProgramHeadOf t.type).orElse fun _ => companionParentHead env name
      | _ => none }

/-- `outer` covers `inner`'s line range, sharing boundaries allowed but not the
identical range. Ranges are line-only (no columns), so a member reported on the
type's last line counts as covered. That is the intended result for a `deriving`
clause that Lean collapses onto the type's final line. -/
def coversRange (outer inner : CodeTextInfo) : Bool :=
  decide (outer.linesStart ≤ inner.linesStart) &&
  decide (inner.linesEnd ≤ outer.linesEnd) &&
  !(inner.linesStart == outer.linesStart && inner.linesEnd == outer.linesEnd)

/-- Names of `deriving`-generated instance clusters (`instDecidableEq…`,
`instRepr…`, plus their backing `.decEq`/`.repr`/… members).

A member qualifies when two things hold. It is an auto-named `instance` (or a
member whose name-prefix is such an instance). Its source range sits inside an
`inductive`/`structure`/`class` in the same module. That range is the type's
`deriving` clause. Hand-written top-level instances, structure projections, and
proof-fields are excluded.

These names are marked `isLeanGenerated` (see `runAnalysisViaLakeEnv`), **not
dropped**. The atoms stay in the dependency graph, so transitive-verification
contamination still flows through them, while `viewify` filters them from the
web UI. Dropping them is unsound. A surviving theorem that depends on such an
instance loses the contamination path through it, and can be falsely upgraded
to `transitively-verified`. -/
def derivedInstanceClusterNames (decls : Array DeclInfo) : Std.HashSet Name := Id.run do
  -- Pre-index type-definition source ranges by module so each `insideTypeDef`
  -- check only scans ranges from the same module, not every type in the project.
  let mut typeRangesByModule : Std.HashMap Name (Array CodeTextInfo) := {}
  for d in decls do
    if d.kind == .inductive || d.kind == .structure || d.kind == .class then
      if let some r := d.sourceInfo then
        typeRangesByModule := typeRangesByModule.insert d.moduleName
          ((typeRangesByModule.getD d.moduleName #[]).push r)
  let insideTypeDef : DeclInfo → Bool := fun d =>
    match d.sourceInfo with
    | none => false
    | some r => (typeRangesByModule.getD d.moduleName #[]).any fun tr => coversRange tr r
  -- Auto-named instances synthesized inside a type definition = deriving output.
  let mut derived : Std.HashSet Name := {}
  for d in decls do
    if d.kind == .instance && insideTypeDef d then
      derived := derived.insert d.name
  -- Backing members of a derived instance (e.g. `instReprPoint.repr`).
  let mut result := derived
  for d in decls do
    if insideTypeDef d && derived.contains d.name.getPrefix then
      result := result.insert d.name
  return result

/-- Names of attribute-macro-generated companion theorems.

Some verification-framework attributes elaborate a tagged theorem into an
extra machine-generated theorem alongside it. The known case is Aeneas's
`@[step]`. For `theorem X`, it adds an mvcgen-shaped wrapper `X.mvcgen_spec`.
Its declaration range is registered from the *tagging syntax*: the inline
`@[step]` line, or the `attribute [step] …` command. That command can lie
outside `X`'s own range or even tag an external theorem. Via the source-scan
attribute fallback, the companion also shows the parent's attributes. Left
untreated, it lands in every dependency's `specs` list next to the real spec.
It then defeats primary-spec detection (two tagged candidates where the signals
require exactly one).

A theorem named `<parent>.mvcgen_spec` qualifies unless `parent` is known to
be something other than a theorem. The parent's kind is resolved from the
emitted declarations first, then from `externalParentKind` (backed by the
full environment at the call site). So module filtering or an external
parent cannot misclassify. In particular:
- `parent` is a theorem (project or external) → companion. A theorem parent
  is the real spec, and project theorems are collected into `specs` themselves.
- `parent` is unresolvable → companion, because the name shape is Aeneas
  generator convention.
- `parent` is an **axiom** (project or external) → NOT a companion here.
  Axioms are never collected into `specs` lists, so the wrapper is the
  specified def's only spec-shaped edge (the axiom's proxy). Excluding it
  orphans every axiom-specified def.

The name shape is the whole signal. Two corroborations were considered and
rejected:
(a) Source ranges. The `attribute [step]` command form places the companion's
range outside the parent's, so containment checks reject exactly the
declarations this detection targets.
(b) A dependency edge to the parent. The wrapper references its parent only in
the *proof term*. That edge is observable here (a `DeclInfo`'s
`termDependencies` holds raw, unfiltered names). But requiring it couples this
detection to the generator's proof shape. The wrapper happens to apply its
parent today, and nothing pins that across Aeneas versions. So the name shape
stays the sole signal.
A hand-written theorem that happens to use the name shape is therefore flagged.
This false positive is accepted: the suffix is Aeneas generator convention,
hiding is mild, and an explicit `@[primary_spec]` tag restores it as primary
spec.

Companions are marked `isAeneasGenerated` + hidden. They exist only because of
Aeneas's attribute machinery, unlike `deriving` clusters and projections, which
are core-Lean output and carry `isLeanGenerated`. Either way they are **not
dropped**. They stay in the dependency graph, so transitive-verification
contamination still flows through them. `computeSpecs` excludes generated
theorems (both flags) from spec bookkeeping unless explicitly tagged
`@[primary_spec]`. -/
def generatedCompanionTheoremNames (decls : Array DeclInfo)
    (externalParentKind : Name → Option DeclKind := fun _ => none) :
    Std.HashSet Name := Id.run do
  let mut kindByName : Std.HashMap Name DeclKind := {}
  for d in decls do
    kindByName := kindByName.insert d.name d.kind
  let mut result : Std.HashSet Name := {}
  for d in decls do
    -- The name shape is `Trust.isCompanionName`, shared with the trust rules so
    -- the two cannot disagree about what a companion is.
    if d.kind == .theorem && isCompanionName d.name then
      let parent := d.name.getPrefix
      match kindByName.get? parent <|> externalParentKind parent with
      | some .theorem | none => result := result.insert d.name
      | some _ => pure ()
  return result

/-- Every constant of the project's modules, **P** in the spec's terms: no name,
    kind or declaration-range filtering. This is the root set of the kernel taint
    walk. `getProjectDeclsFrom` carves the emitted declarations out of it. Sorted by
    structural `Name.lt` for determinism. `getProjectDeclsFrom` applies the P14
    string order downstream. -/
def projectConstants (env : Environment) (pf : ProjectFilter) : Array (Name × ConstantInfo) := Id.run do
  -- Enumerate the project modules' own `constNames` instead of scanning the whole
  -- imported constant map (`env.constants.map₁`, Mathlib included: ~0.5–1.2 s per
  -- run for 11–15k project constants; this takes ~15 ms). Membership is still
  -- decided by the environment's attribution (`pf.contains`), and the body is the
  -- one the environment kept (`env.find?`), never a module's own copy, so merged
  -- names and `computeProjectTaint`'s cross-merge augmentation are unchanged.
  let mods := env.header.moduleData
  let mut seen : Std.HashSet Name := {}
  let mut consts : Array (Name × ConstantInfo) := #[]
  for i in [:mods.size] do
    if pf.moduleIdxs.contains i then
      for n in mods[i]!.constNames do
        if seen.contains n then continue
        seen := seen.insert n
        if pf.contains env n then
          if let some ci := env.find? n then consts := consts.push (n, ci)
  -- Structural `Name.lt`, not `toString`: sorting 11k names by their printed form
  -- costs about two seconds on dalek, and nothing downstream needs string order
  -- (`getProjectDeclsFrom` re-sorts the emitted subset the P14 way).
  return consts.qsort fun a b => Name.lt a.1 b.1

/-- `isSourceVisible` minus the range test: not a generated declaration
    (`isGeneratedDecl`), not a constructor or recursor. For a name that several
    modules declare, the range is per declaring module (`mergedDeclInfo` looks it up
    where the atom is located). So this is the part that the one constant the
    environment kept can decide. -/
def isEmittableShape (env : Environment) (name : Name) (info : ConstantInfo)
    (hasRange : Bool := (declRangeExt.find? env name).isSome) : Bool :=
  (generatedKind env name hasRange).isNone &&
  (match info with | .ctorInfo _ => false | .recInfo _ => false | _ => true)

/-- Whether a project constant is a *source-visible declaration*: it has a
    declaration range of its own and is neither a generated declaration
    (`X._proof_N`, `match_N`, `eq_1`, …) nor a constructor/recursor. These are exactly the
    constants `extract` emits as atoms (when selected). Minus generated companions
    (see `Trust.isCompanionName`), they are the only ones a human can put an
    `@[…]` attribute on. -/
def isSourceVisible (env : Environment) (name : Name) (info : ConstantInfo) : Bool :=
  isEmittableShape env name info && (declRangeExt.find? env name).isSome

/-- The `DeclInfo` of a name several project modules declare, from every module's own
    version (`versions`: `(module, constant info)`, sorted by module). The environment
    keeps one body and attributes the name to one module, both chosen by the importer.
    So neither one decides the output. The dependency arrays are the union over all
    versions, the edges the taint walk follows (`Taint.mergedChildren`). The atom is
    located in the attributed module when that module is selected and registers a
    range for the name. Otherwise it is located in the first selected declaring module
    that does. `none` when no selected declaring module has a range: not emitted, like
    any range-less constant. The attributed module's range alone decides nothing (a
    range-less `addDecl` version can own the name while a written restatement is the
    one selected). `rangeIn m` is the range module `m` registered for the name
    (`declSourceLocIn`). It is a parameter so tests can fabricate the per-module
    table. -/
def mergedDeclInfo (env : Environment) (modNames : Array Name) (selFilter : ProjectFilter)
    (name : Name) (info : ConstantInfo) (versions : Array (Name × ConstantInfo))
    (rangeIn : Name → Option CodeTextInfo := fun m => declSourceLocIn env m name)
    (tainted : Name → Bool := fun _ => false)
    : Option DeclInfo := do
  let isSelected (m : Name) := match env.getModuleIdx? m with
    | some idx => selFilter.moduleIdxs.contains idx.toNat
    | none => false
  let base := analyzeDecl env modNames name info tainted
  let (moduleName, sourceInfo) ←
    if selFilter.contains env name && (rangeIn base.moduleName).isSome then
      some (base.moduleName, rangeIn base.moduleName)
    else versions.findSome? fun (m, _) =>
      if isSelected m then (rangeIn m).map fun r => (m, some r) else none
  -- `blockCalleesOf` adds nothing to a version that is not a definition. The
  -- co-import check rejects two definitions of one name, so in practice no
  -- version adds anything here.
  let deps := versions.map fun (_, ci) =>
    getDependencies ci (ctorTypesOf env ci) (blockCalleesOf env ci tainted)
  let typeDependencies := sortDedupNames (deps.flatMap (·.typeDeps))
  let termDependencies := sortDedupNames (deps.flatMap (·.termDeps))
  return { base with moduleName, sourceInfo, typeDependencies, termDependencies,
                     dependencies := sortDedupNames (typeDependencies ++ termDependencies) }

/-- The emitted declarations among `consts` (a slice of P): source-visible
    constants whose module is selected by `selFilter`. `merged` holds the names that
    several project modules declare, with each module's version. Such a name is
    emitted when a selected declaring module registers a range for it (see
    `mergedDeclInfo`). `tainted` is the kernel walk's verdict, for `blockCalleesOf`.
    Sorted by name (P14). -/
def getProjectDeclsFrom (env : Environment) (consts : Array (Name × ConstantInfo))
    (selFilter : ProjectFilter)
    (merged : Std.HashMap Name (Array (Name × ConstantInfo)) := {})
    (tainted : Name → Bool := fun _ => false) : Array DeclInfo := Id.run do
  let modNames := env.allImportedModuleNames
  let mut decls : Array DeclInfo := #[]
  for (name, info) in consts do
    match merged[name]? with
    | some versions =>
      -- `mergedDeclInfo` emits the name only from a selected module with a range, so
      -- the generated test may assume one (`generatedKind`, `hasRange`).
      if !isEmittableShape env name info (hasRange := true) then continue
      if let some d := mergedDeclInfo env modNames selFilter name info versions (tainted := tainted) then
        decls := decls.push d
    | none =>
      if selFilter.contains env name && isSourceVisible env name info then
        decls := decls.push (analyzeDecl env modNames name info tainted)
  decls.qsort fun a b => a.name.toString < b.name.toString

/-- The lexical state `stripLine` carries from one source line to the next. The
    states are:
    - outside any literal
    - inside a block comment nested `depth` deep (docstrings included)
    - inside a string literal
    - inside a raw string literal `r#"…"#` opened with that many hashes
    - inside an interpolated string (`s!"…"`, `m!"…"`, `f!"…"`): its text
      (`interpString`), the code of a `{…}` interpolation `depth` braces deep
      (`interpCode`), or a plain string literal inside that code
      (`interpInnerString`), which returns to the interpolation when it closes.
    Block comments and every string form span lines in Lean. A scan that starts
    mid-file in `.code` misreads whatever is open there. That is why `stripLines`
    always starts at line 0 and the result is cached per file (`SourceFile`). -/
inductive LexState where
  | code
  | comment (depth : Nat)
  | string
  | rawString (hashes : Nat)
  | interpString
  | interpCode (depth : Nat)
  | interpInnerString (depth : Nat)
  deriving BEq, Repr, Inhabited

/-- Whether `cs[i]` starts a token: it is the first character, or the previous one
    cannot continue an identifier. For example, `x'` is one identifier and `'x'` is a
    char literal. `bar"` is not a raw string opener, but `r"…"` is. -/
private def atTokenStart (cs : Array Char) (i : Nat) : Bool :=
  i == 0 || !(Lean.isIdRest cs[i - 1]!)

/-- Number of consecutive `#` from `cs[i]`. -/
private def countHashes (cs : Array Char) (i : Nat) : Nat := Id.run do
  let mut n := 0
  while cs[i + n]? == some '#' do n := n + 1
  return n

/-- The index just past a char literal starting at `cs[i] = '\''` (`'"'`, `'\n'`,
    `'\''`, `'\u{2200}'`), or `none` when what follows the quote is not one. -/
private def charLiteralEnd? (cs : Array Char) (i : Nat) : Option Nat := Id.run do
  if cs[i + 1]? == some '\\' then
    let mut j := i + 3
    while j < cs.size && cs[j]! != '\'' do j := j + 1
    return some (j + 1)
  else if cs[i + 2]? == some '\'' then
    return some (i + 3)
  else return none

/-- Whether the `"` at `cs[i]` opens an interpolated string: it is preceded by `!` and
    an identifier character (`s!"`, `m!"`, `f!"`, `throwError m!"`). -/
private def opensInterpolation (cs : Array Char) (i : Nat) : Bool :=
  i ≥ 2 && cs[i - 1]! == '!' && Lean.isIdRest cs[i - 2]!

/-- The code text of one source line: line comments, nested block comments, docstrings
    included, string literals, raw string literals, interpolated strings with their
    `{…}` code, char literals and `«…»` identifiers removed. `st` is the state at the
    start of the line. The function returns the state at its end. Inside an
    interpolation, braces are counted and a nested plain string literal is skipped. So
    `s!"{(f "x")} {"@[…]"}"` is one literal, not a string that closes at the inner `"`
    and leaks the inner literal's content as code. A nested *interpolated* string inside
    an interpolation is lexed as a plain one, because recognizing it lets an inner `"`
    mis-pair. That only affects the informative `attributes` array. Trust reads the tag
    set (`TagSet`). A guillemet identifier's *content* is dropped because it can spell
    `@[…]`. -/
def stripLine (line : String) (st : LexState) : String × LexState := Id.run do
  let cs := line.toList.toArray
  let mut out : String := ""
  let mut st := st
  let mut i := 0
  while i < cs.size do
    let c := cs[i]!
    let next := cs[i + 1]?
    match st with
    | .comment depth =>
      if c == '/' && next == some '-' then
        st := .comment (depth + 1)
        i := i + 2
      else if c == '-' && next == some '/' then
        st := if depth ≤ 1 then .code else .comment (depth - 1)
        i := i + 2
      else
        i := i + 1
    | .string =>
      if c == '\\' then
        i := i + 2
      else
        if c == '"' then st := .code
        i := i + 1
    | .rawString hashes =>
      if c == '"' && countHashes cs (i + 1) ≥ hashes then
        st := .code
        i := i + 1 + hashes
      else
        i := i + 1
    | .interpString =>
      if c == '\\' then
        i := i + 2
      else
        if c == '"' then st := .code
        else if c == '{' then st := .interpCode 1
        i := i + 1
    | .interpCode depth =>
      if c == '{' then
        st := .interpCode (depth + 1)
        i := i + 1
      else if c == '}' then
        st := if depth ≤ 1 then .interpString else .interpCode (depth - 1)
        i := i + 1
      else if c == '"' then
        st := .interpInnerString depth
        i := i + 1
      else if c == '\'' && atTokenStart cs i then
        i := (charLiteralEnd? cs i).getD (i + 1)
      else
        i := i + 1
    | .interpInnerString depth =>
      if c == '\\' then
        i := i + 2
      else
        if c == '"' then st := .interpCode depth
        i := i + 1
    | .code =>
      if c == '-' && next == some '-' then
        break
      else if c == '/' && next == some '-' then
        st := .comment 1
        i := i + 2
      else if c == '"' then
        st := if opensInterpolation cs i then .interpString else .string
        i := i + 1
      else if c == 'r' && atTokenStart cs i && cs[i + 1 + countHashes cs (i + 1)]? == some '"' then
        let hashes := countHashes cs (i + 1)
        st := .rawString hashes
        i := i + 2 + hashes
      else if c == '\'' && atTokenStart cs i then
        -- A char literal. Anything else spelled with a leading quote is left as code.
        match charLiteralEnd? cs i with
        | some j => i := j
        | none =>
          out := out.push c
          i := i + 1
      else if c == '«' then
        let mut j := i + 1
        while j < cs.size && cs[j]! != '»' do j := j + 1
        i := j + 1
      else
        out := out.push c
        i := i + 1
  return (out, st)

/-- The code text of every line of a file, lexed once from the top so the comment and
    string state is right at every line. -/
def stripLines (lines : Array String) : Array String := Id.run do
  let mut out : Array String := Array.mkEmpty lines.size
  let mut st : LexState := .code
  for l in lines do
    let (code, st') := stripLine l st
    out := out.push code
    st := st'
  return out

/-- A cached source file: its lines, and their code text (`stripLines`). -/
structure SourceFile where
  lines : Array String
  code : Array String

def SourceFile.ofLines (lines : Array String) : SourceFile :=
  { lines, code := stripLines lines }

/-- File content cache to avoid re-reading (and re-lexing) the same file for every
    declaration. -/
abbrev FileCache := IO.Ref (Std.HashMap String SourceFile)

/-- Read a source file, using the cache. -/
def readSourceFile (cache : FileCache) (path : String) : IO SourceFile := do
  let map ← cache.get
  if let some f := map[path]? then
    return f
  let content ← IO.FS.readFile ⟨path⟩
  let f := SourceFile.ofLines (content.splitOn "\n" |>.toArray)
  cache.modify fun m => m.insert path f
  return f

/-- Parse attribute names out of a single `@[...]` block's inner content.
    For example, `"progress, externally_verified"` → `#["progress", "externally_verified"]`.
    A leading attribute kind `local` or `scoped` is skipped:
    `"local simp, scoped grind ="` → `#["simp", "grind"]`. -/
private def parseAttrBlock (inside : String) : Array String := Id.run do
  let mut result : Array String := #[]
  for part in inside.splitOn "," do
    let tokens := ((part.replace "\t" " ").splitOn " ").map (·.trimAscii.toString)
      |>.filter (!·.isEmpty)
    let tokens := match tokens with
      | kind :: rest => if kind == "local" || kind == "scoped" then rest else tokens
      | [] => []
    if let some attrName := tokens.head? then
      result := result.push attrName
  return result

/-- Extract all `@[...]` blocks from a single line and return attribute names. -/
private def extractAttrsFromLine (line : String) : Array String := Id.run do
  let mut result : Array String := #[]
  -- Split on "@[" to find each block
  let parts := line.splitOn "@["
  -- First element is text before any @[, skip it
  for i in [1:parts.length] do
    let segment := parts[i]!
    -- Find the closing "]"
    let bracketParts := segment.splitOn "]"
    if bracketParts.length >= 1 then
      let inside := bracketParts[0]!
      for attr in parseAttrBlock inside do
        if !result.contains attr then
          result := result.push attr
  return result

/-- `code` with every `@[…]` block removed (an unclosed block runs to the end). -/
def removeAttrBlocks (code : String) : String := Id.run do
  let parts := code.splitOn "@["
  let mut out := parts.headD ""
  for p in parts.tail do
    match p.splitOn "]" with
    | _ :: rest => out := out ++ "]".intercalate rest
    | [] => pure ()
  return out

/-- Tokens that mark the head line of a declaration once comments, strings and
    `@[…]` blocks are gone. `:` covers `theorem x : …`, `instance : …` and `:=`.
    `|` covers an inductive's first constructor. The keywords catch heads with
    neither. -/
private def declHeadKeywords : Array String :=
  #["theorem", "lemma", "def", "abbrev", "instance", "axiom", "opaque", "structure",
    "inductive", "class", "example", "where"]

/-- Whether a line of code text (see `stripLine`) is a declaration head: outside its
    `@[…]` blocks it contains `:`, `|` or a declaration keyword. -/
def isDeclHeadLine (code : String) : Bool :=
  let rest := removeAttrBlocks code
  rest.any (fun c => c == ':' || c == '|') ||
    (rest.split Char.isWhitespace).any fun tok => declHeadKeywords.contains tok.toString

/-- What the header scan reads for one declaration: the attribute names, and the code
    text of the head lines (from the range's start through the head line
    `isDeclHeadLine`, with `@[…]` blocks removed). `headerNamesDecl` tests the head
    text. It feeds only the tag audit (`Taint.tagAudit`), never trust. -/
structure HeaderScan where
  attributes : Array String := #[]
  headCode : String := ""
  deriving Repr, BEq, Inhabited

/-- The header of a declaration whose source range covers lines `[startLine, endLine]`
    (0-based) of a file's **code text**. `lineAt` is the whole file lexed from the top,
    so a block comment, docstring or string literal that opened above the range is
    already gone. Only the declaration **header** is read: the scan stops after the
    head line, so an annotation in the body is never attributed to the declaration.
    Nothing before the range is read either. A declaration's range starts at its first
    modifier, docstring or `@[…]`. A look-back can read a pure attribute line out of
    the previous declaration's body. The reason is that a syntax quotation ending in
    `)` is neither a head line nor a pure attribute line.

    The scan is by **line**, deliberately. Some constants share a declaration's range:
    a `.mvcgen_spec` companion whose range starts at the `step` token of `@[step]`, an
    `@[ext]`-generated lemma, a `deriving` instance. They are meant to show the
    declaration's attributes, and a column-based start takes that away. The
    companion of a `@[step]` axiom is that axiom's spec proxy for `primary-spec`. The
    price is that a second command on the same line as a tagged one shows the first's
    tag. That is cosmetic, because trust reads the tag set, and the tag audit
    (`Taint.tagAudit`) reports it. -/
def scanHeader (lineAt : Nat → Option String) (startLine endLine : Nat) : HeaderScan := Id.run do
  let mut attrs : Array String := #[]
  let mut head : String := ""
  for i in [startLine:endLine + 1] do
    let some line := lineAt i | break
    for attr in extractAttrsFromLine line do
      if !attrs.contains attr then attrs := attrs.push attr
    head := head ++ removeAttrBlocks line ++ " "
    if isDeclHeadLine line then break
  return { attributes := attrs, headCode := head }

/-- `scanHeader` over an array of code lines (tests). -/
def scanHeaderLines (code : Array String) (startLine endLine : Nat) : HeaderScan :=
  scanHeader (code[·]?) startLine endLine

/-- `scanHeader` over raw source lines: lexes the whole file first. -/
def attributesFromLines (lines : Array String) (startLine endLine : Nat) : Array String :=
  (scanHeaderLines (stripLines lines) startLine endLine).attributes

/-- Whether the head text of a declaration's header names the declaration: some
    identifier token equals the declaration's user-facing name or a dotted suffix of
    it. For example, `theorem foo.bar` inside `namespace N` declares `N.foo.bar`. A
    `_root_.` prefix on the token is dropped first. An anonymous `instance : …` is
    named by the keyword instead, because its `inst…` name never appears in the
    source. The source scan used this test to decide rule-2 trust. It is kept for the
    tag audit only, because the suffix rule is wrong for generated helpers. Lean's
    `instInhabitedBox.default` shares the range of a one-line
    `@[externally_verified] structure Box where default : … deriving Inhabited`. It
    ends in the field's name, and is neither a projection nor internal. -/
def headerNamesDecl (headCode : String) (name : Name) (isInstance : Bool) : Bool :=
  let user := (privateToUserName name).toString
  let tokens := headCode.split fun c => !(Lean.isIdRest c || c == '.')
  tokens.any fun tok =>
    let t := tok.toString
    let t := if t.startsWith "_root_." then (t.drop "_root_.".length).toString else t
    !t.isEmpty && (t == user || user.endsWith ("." ++ t) || (isInstance && t == "instance"))

/-- Scan the header of a declaration from its source file. See `scanHeader` for what
    is and is not read. `startLine`/`endLine` are the declaration range's **1-based**
    lines (`Lean.Position.line`, as in `CodeTextInfo`). This function converts them
    to 0-based indices. -/
def scanDeclHeader (cache : FileCache) (projectPath : System.FilePath)
    (codePath : String) (startLine endLine : Nat) : IO HeaderScan := do
  if codePath.isEmpty then return {}
  let file ← readSourceFile cache (projectPath / codePath).toString
  return scanHeader (file.code[·]?) (startLine - 1) (endLine - 1)

/-- `scanDeclHeader`'s attribute names alone. -/
def extractAttributesFromSource (cache : FileCache) (projectPath : System.FilePath)
    (codePath : String) (startLine endLine : Nat) : IO (Array String) :=
  (·.attributes) <$> scanDeclHeader cache projectPath codePath startLine endLine

/-- Strip leading "./" from a path string -/
def stripLeadingDotSlash (path : String) : String :=
  -- Replace multiple ./ patterns at the start
  let path := path.replace "././././" ""
  let path := path.replace "././" ""
  if path.startsWith "./" then (path.drop 2).toString else path

-- ============================================================
-- Auxiliary-dependency folding (issue #99)
--
-- Lean abstracts non-atomic embedded proofs and match arms into auxiliary
-- constants (`X._proof_N`, `X.match_N`, tactic-generated helpers). probe-lean
-- filters those out of its output (`isGeneratedDecl`), which used to lose every
-- edge underneath them: `host → aux → lemma` left no trace of `lemma`.
--
-- The fold is a strictly **additive** second pass. Governing invariant, whose
-- authoritative statement is `docs/schema.md` ("Auxiliary-dependency folding"),
-- quoted here:
--
--   It only ever *adds* names to `term-dependencies`. It never adds to
--   `type-dependencies`, never removes an entry from any of the four dependency
--   arrays, never adds to the `*-external` arrays, and never changes the atom
--   set.
--
-- The fold runs after `partitionDeps` and appends. Consequently edges to emitted
-- project axioms/inductives/structures and direct external anchors cannot be
-- lost — their routing is never consulted. `partitionDeps` drops one extra kind
-- of edge before the fold: the direct edge to a generated `partial_fixpoint`
-- body (`isGeneratedFixpointBody`), which is never an atom and whose callees
-- the fold adds.
-- ============================================================

/-- How the auxiliary-fold pass treats one dependency occurrence. -/
inductive DepClass where
  /-- A fold *target*: a project constant that survives the name filter and has
      a declaration range. Collected, never traversed through, so the fold does
      not flatten a host's graph past its real dependencies.

      That is every atom **plus named inductive constructors**. `isSourceVisible`
      also skips `.ctorInfo`/`.recInfo`, and this classifier does not mirror that.
      So a project `Color.red` is a target but is never emitted as an atom of its
      own. This is benign, and identical to how a *direct* edge to such a
      constructor already behaves: the graph check (`tools/audit/check-graph.py`)
      counts a missing constructor whose parent type is extracted as benign. But "targets are exactly the
      atoms" is false, and `docs/schema.md` ("Auxiliary-dependency folding") says so too. -/
  | emitted
  /-- Not emitted as an atom, value-bearing, not a structural member: traversed
      through, contributing whatever it reaches. -/
  | foldable
  /-- Neither a target nor traversable: constants outside the project filter
      *that survive the name filter*, structural members (`.mk`, `.injEq`,
      `.casesOn`, …), and non-value-bearing constants with no declaration range
      (axioms, inductives, constructors, recursors, `Quot`).

      Two boundaries need stating, because neither is what the short form
      suggests. A *project* axiom or inductive with a range is `.emitted`, not
      `.ignored`. And "outside the project filter" is not sufficient on its own.
      An external constant the name filter drops (a Mathlib or core `_proof_N` /
      `match_N`) is value-bearing and `.foldable`, so it is traversed. Only the
      *targets* collected are project-internal. That is deliberate. Under a
      module-prefix filter, a non-project module can sit between two filtered
      modules, and an edge through its auxiliary is then genuinely recoverable.

      "Not foldable" is different from "not an edge". But it is not "edge
      preserved" either, and the name filter decides which applies, not anything
      here. A direct reference that `isGeneratedDecl` keeps stays in its project
      or `*-external` bucket as always, except the generated body of a
      `partial_fixpoint` block (`isGeneratedFixpointBody`). `partitionDeps` drops
      a reference that the name filter catches from all four arrays, also as
      always. The name filter
      catches every generated declaration of kind `member`, every recursor
      included (`Foo.rec_1` of a nested inductive too). Constructors split on that
      same rule, not as a class: `Color.red` is kept, the `mk` of a structure is
      not. -/
  | ignored
  /-- `env.find?` failed. Not silently dropped: reported once per extraction. -/
  | unresolved
  deriving DecidableEq, Repr, Inhabited

/-- Whether `name` is a structural member of a type rather than a term/proof
abstraction: a generated declaration of kind `GeneratedKind.member`.

Structural members are deliberately *not* folded through. Mapping them to their
parent atom is a separate concern (they are members of an emitted type, not
hidden proof terms). -/
def isStructuralMember (env : Environment) (name : Name) : Bool :=
  generatedKind env name == some .member

/-- Classify one dependency occurrence for the fold.

`env.find?` is consulted **first**, before any other test, so a missing name is
reported as unresolved rather than silently dropped.

`isProjectMember` is passed as a predicate rather than a `ProjectFilter`. Tests can
then run the classifier against a real `Environment` (locally elaborated constants
have no module index). It also makes "restricted-library extraction" (a narrower
project set) expressible. In production it is `projFilter.contains env`. -/
def classifyFoldCandidate (env : Environment) (isProjectMember : Name → Bool)
    (n : Name) (isEmitted : Name → Bool := fun _ => false) : DepClass :=
  match env.find? n with
  | none => .unresolved
  | some info =>
    -- An emitted atom is a target, also a merged name whose kept version has no
    -- range (`getProjectDeclsFrom`).
    if isEmitted n then .emitted else
    let isProj := isProjectMember n
    -- Not emitted as an atom: generated (`generatedKind`), or a project member the
    -- environment walk skips for having no declaration range.
    let gen := generatedKind env n
    let notEmitted := gen.isSome || (isProj && (declRangeExt.find? env n).isNone)
    if notEmitted then
      if gen == some .member then .ignored
      else
        -- Exhaustive over `ConstantInfo` via `valueOf` (no wildcard), so a
        -- future value-bearing constructor fails compilation rather than being
        -- silently skipped.
        match valueOf info with
        | some _ => .foldable
        | none   => .ignored
    else if isProj then .emitted
    else .ignored

/-- A project constant that Lean generated as the body of a `partial_fixpoint`
block (issue #135). Such a constant is never an atom, and `classifyFoldCandidate`
makes it `.foldable`, so the fold adds its callees. `partitionDeps` drops the
direct edge to it, which would otherwise dangle.

The test asks Lean for provenance: Lean names the body `f.mutual` after the first
function `f` of the block, and records it as `declNameNonRec` in the
`partial_fixpoint` equation info of `f`. A range-less `X.mutual` that
metaprogramming added has no such entry and stays an edge, and so does a
hand-written one. If the entry is missing, the edge stays. Lean records no entry
for a block whose functions are theorems or have a proposition as type, so the
direct edge to such a body stays and dangles.

The emitted test covers a name that several project modules declare:
`mergedDeclInfo` can emit the atom from a module other than the owner.

The suffix test matches the last name component, which a private prefix does not
change, so it runs first and costs one comparison for most names. -/
def isGeneratedFixpointBody (env : Environment) (isProjectMember : Name → Bool)
    (isEmitted : Name → Bool) (n : Name) : Bool :=
  match n with
  | .str f "mutual" =>
    isProjectMember n && !isEmitted n &&
      (Elab.PartialFixpoint.eqnInfoExt.find? env f).any (·.declNameNonRec == n)
  | _ => false

/-- Cross-root state for the auxiliary-fold traversal.

`cache` holds only **complete** closures (rule 4 in `foldedDeps`), keyed to one
immutable `Environment` and one classification policy. Extraction is sequential
and builds one state per run. That is the cache's stated invariant, not a
silent assumption. Cached closures are project-filtered but **not**
host-filtered: self-edge suppression happens at the host merge, so a closure
shared by two hosts stays correct for both.

-/
structure FoldState where
  /-- Complete, project-filtered, deduplicated closures, by node. -/
  cache : Std.HashMap Name (Array Name) := {}
  /-- Per-root visited set. Reset by `foldedDepsFrom` for each closure query. -/
  visited : Std.HashSet Name := {}
  /-- Names `env.find?` did not resolve, deduplicated for one report. -/
  unresolved : Std.HashSet Name := {}
  /-- Node expansions (performance gate). -/
  expansions : Nat := 0
  /-- Edges scanned (performance gate). -/
  edgesScanned : Nat := 0
  /-- Revisits suppressed because the node was already visited in this root
      query and had no cached complete closure, that is, how often rule 2 fired.
      Not a count of incomplete expansions: one expansion can suppress several
      revisits, and an expansion that is incomplete only because a descendant
      was does not appear here. Nor is every suppression an active back-edge. The
      skipped node can be one that already completed without becoming cacheable.
      Reported, because a run where this stays 0 did not exercise the cycle
      rules at all. -/
  nonCacheable : Nat := 0
  /-- Dependency entries the fold added (the recovered edges). -/
  addedEdges : Nat := 0

/-- The constants that the statement of a generated equation lemma names, such as
`f` and the functions that the right-hand side calls, for `f.eq_N`, `f.eq_def` or
`f.eq_unfold` (a `member`). Empty for any other constant.

The output keeps no edge to the lemma, and the fold does not look through it. But
the kernel walk reaches what the lemma names, so a theorem that names only `f.eq_5`
rests on every `sorry` under `f`. The fold adds the targets among these constants
instead (`FoldWalk.memberTargets`). Reading the statement, not a parent name, also
gives the right `f` when two modules have a private `f`, and it covers a callee
that the unfolding equation of `f` names but `f` itself does not list (a tainted
function of a recursive block, see `blockCalleesOf`). -/
def equationStatementNames (env : Environment) (n : Name)
    (isMember : Bool := generatedKind env n == some .member) : Array Name :=
  if !isEqnLikeName n || !isMember then #[]
  else ((env.find? n).map (·.type.getUsedConstants)).getD #[]

/-- A traversal policy: the out-edges to follow and how to classify what they
reach. Bundling the two means a caller cannot supply a `children` from one policy
and a `classify` from another.

It does **not** tie the policy to a `FoldState`. A cached closure is only valid
for the walk that built it. But the caller upholds that invariant, and the types
do not enforce it: `foldedDepsFrom` takes the walk and the state independently.
The single production caller establishes it by building one state per extraction
run alongside one walk (`ProbeLean/Atomize.lean`). -/
structure FoldWalk where
  children : Name → Array Name
  classify : Name → DepClass
  /-- The constants that the statement of a `.ignored` equation lemma names
      (`equationStatementNames`). The fold adds the targets among them. -/
  memberTargets : Name → Array Name := fun _ => #[]

/-- The production traversal policy: full reachability under the project filter.
The edges are `constChildrenEmitted`: a node's type *and* value constants, as
`getUsedConstants` collects them. This is the emitted graph's edge set, not the
taint walk's. -/
def FoldWalk.ofEnv (env : Environment) (isProjectMember : Name → Bool)
    (isEmitted : Name → Bool := fun _ => false) : FoldWalk :=
  { children := constChildrenEmitted env
    classify := fun n => classifyFoldCandidate env isProjectMember n isEmitted
    -- The fold calls `memberTargets` only for a constant that `classify` made
    -- `.ignored`. That includes a hand-written declaration outside the project
    -- filter, for example in a module that `--module` did not select, so
    -- `generatedKind` must run again. It runs only for a name shaped like an
    -- equation, because it can scan the module list for a private name.
    memberTargets := fun n =>
      if isEqnLikeName n && generatedKind env n == some .member then
        equationStatementNames env n (isMember := true)
      else #[] }

/-- Project-emitted constants reachable from `n` through foldable nodes only.

Returns `(targets, cacheable)`. `cacheable := false` when the result was
computed across a skipped back-edge and can therefore be incomplete. A *root*
result is always complete. DFS collects every discovered node's emitted children
and propagates them up the discovery tree. Only intermediate frames can be
partial, which is exactly what the flag records.

Four rules:

1. **Per-root visited set** bounds one traversal to a bounded number of node
   expansions. Without it, a cyclic region where every branch hits a back-edge
   and nothing is cacheable can enumerate exponentially many paths through a
   linear-size graph. Visitation resets for each independent closure query
   (`foldedDepsFrom`). Sharing it across queries lets one query's suppressions
   silently truncate the next.
2. **Every visited-set suppression returns non-cacheable**. This applies after
   the lookup for a complete cached result, and whether the skipped node is still
   active or already completed without being cacheable. Otherwise a later sibling
   can re-read a node that completed incompletely as an authoritative empty
   result.
3. **Cacheability propagates transitively**: an ancestor that consumed an
   incomplete result is itself incomplete and must stay out of the cache.
   Suppressing caching only in the detecting frame is not enough.
4. **The cache stores only `cacheable` results**, project-filtered and
   deduplicated during construction.

Generic over `children`/`classify` so the traversal is unit-testable without an
`Environment`.

On reachability: a cycle in `constChildren`'s raw graph is not enough to exercise
any of this, because every node on it must also classify `.foldable`. `Foo →
Foo.mk → Foo`, the obvious candidate, cannot be entered at all: the `mk` of a
structure is a generated `member`, so `classifyFoldCandidate` sends it to
`.ignored`. A self-recursive internal-named definition does reach it, for example

    unsafe def _foldCycle (arg : Nat) : Nat := _foldCycle arg

which is `.foldable` and appears among its own children. No *naturally occurring*
instance is known yet: `FoldState.nonCacheable` was 0 across
curve25519-dalek-lean-verify, which is why `extract` reports that counter. So the
rules above are a termination guarantee for a shape the traversal admits, not a
response to a measured one. -/
private partial def foldedDepsCore (w : FoldWalk) (n : Name) :
    StateM FoldState (Array Name × Bool) := do
  if let some hit := (← get).cache[n]? then
    return (hit, true)
  if (← get).visited.contains n then
    modify fun s => { s with nonCacheable := s.nonCacheable + 1 }
    return (#[], false)
  let kids := w.children n
  modify fun s => { s with
    visited := s.visited.insert n
    expansions := s.expansions + 1
    edgesScanned := s.edgesScanned + kids.size }
  let mut acc : Array Name := #[]
  let mut cacheable := true
  for ch in kids do
    match w.classify ch with
    | .emitted => acc := acc.push ch
    | .foldable =>
      let (sub, subCacheable) ← foldedDepsCore w ch
      acc := acc ++ sub
      unless subCacheable do cacheable := false
    | .unresolved => modify fun s => { s with unresolved := s.unresolved.insert ch }
    | .ignored =>
      for f in w.memberTargets ch do
        if w.classify f == .emitted then acc := acc.push f
  let targets := sortDedupNames acc
  if cacheable then
    modify fun s => { s with cache := s.cache.insert n targets }
  return (targets, cacheable)

/-- One independent closure query: `foldedDepsCore` with a fresh per-root visited
set (rule 1). This is the **only** entry point. The recursive worker is private,
because calling it on an already-used state silently truncates any
visited-but-uncached node, and that is exactly the cyclic case.

A root's result is always complete, so the cacheability flag (internal
bookkeeping) is not returned. -/
def foldedDepsFrom (w : FoldWalk) (n : Name) : StateM FoldState (Array Name) := do
  modify fun s => { s with visited := {} }
  let (targets, _) ← foldedDepsCore w n
  return targets

/-- Union of the closures of every foldable occurrence in `raw`. Unresolved
occurrences are recorded rather than dropped. -/
def foldOccurrences (w : FoldWalk) (raw : Array Name) : StateM FoldState (Array Name) := do
  let mut acc : Array Name := #[]
  for d in raw do
    match w.classify d with
    | .foldable => acc := acc ++ (← foldedDepsFrom w d)
    | .unresolved => modify fun s => { s with unresolved := s.unresolved.insert d }
    | .ignored =>
      for f in w.memberTargets d do
        if w.classify f == .emitted then acc := acc.push f
    | .emitted => pure ()
  return acc

/-- Additive fold of one dependency list.

`raw` is the declaration's unfiltered dependency occurrences. `proj` is what
`partitionDeps` already produced for that list. The fold traverses every foldable
occurrence and **appends** the targets to `proj`. The foldable occurrences are the
internal names `partitionDeps` dropped, plus the project members it kept that are
not emitted as atoms. Nothing is removed or rerouted. So a dangling direct edge to
a non-emitted project name is kept *as well as* folded, and the
missing-dependency warning still fires. The one exception is a generated
`partial_fixpoint` body (`isGeneratedFixpointBody`): `partitionDeps` already
dropped the direct edge to it, so only its folded callees appear.

`host` is dropped from the folded targets (`H → aux → H` is not a self-loop the
graph needs). Suppression is per-host and never enters the cache. -/
def mergeFolded (host : Name) (proj extra : Array Name) :
    StateM FoldState (Array Name) := do
  if extra.isEmpty then return proj
  let merged := sortDedupNames (proj ++ extra.filter (· != host))
  modify fun s => { s with addedEdges := s.addedEdges + (merged.size - proj.size) }
  return merged

/-- `foldOccurrences` followed by `mergeFolded`: the whole additive fold of one
dependency list under a single scope. -/
def foldDepList (w : FoldWalk) (host : Name) (raw : Array Name) (proj : Array Name) :
    StateM FoldState (Array Name) := do
  mergeFolded host proj (← foldOccurrences w raw)

/-- The fold state, shared across one extraction run. -/
abbrev AuxDepCache := IO.Ref FoldState

/-- Fold one declaration's type and term dependency lists, and recompute the
`dependencies` union from the folded results.

`dependencies` is documented as the deduplicated union of `type-dependencies`
and `term-dependencies`, and is now derived here from the folded arrays. It used
to be computed independently, by filtering `info.dependencies` with its own copy
of the project-membership test. That produced the same set only because the copy
and `partitionDeps` classified identically. Deriving the union from its two
arrays removes that coupling. `tools/audit/compare-extract.py` asserts the
identity on real output, so a future divergence fails loudly instead of dropping
entries. -/
def foldAtomDeps (env : Environment) (isProjectMember : Name → Bool)
    (auxCache : AuxDepCache) (info : DeclInfo)
    (projTypeDeps projTermDeps : Array Name) (isEmitted : Name → Bool := fun _ => false) :
    IO (Array Name × Array Name × Array Name) := do
  let walk := FoldWalk.ofEnv env isProjectMember isEmitted
  let act : StateM FoldState (Array Name × Array Name × Array Name) := do
    -- Recovered edges all land in `term-dependencies`, including those found
    -- under an auxiliary the *type* named. `type-dependencies` therefore stays
    -- exactly what `partitionDeps` produced — syntactically what the signature
    -- mentions — so the fold leaves *type-driven* spec selection untouched:
    -- `computeSpecs` walks that array to decide what a theorem specifies.
    --
    -- It is not a blanket "`specs` cannot change" guarantee. `specTargets`
    -- (`ProbeLean/Atomize.lean`) has one fallback that reads the union
    -- `dependencies`: a `@[primary_spec]`-tagged theorem whose statement names
    -- no spec target. A folded *term* edge can add a second candidate
    -- there and detach the tag with `type-dependencies` byte-identical — see
    -- `testPrimarySpecFoldFallback` in `Tests/Main.lean`.
    --
    -- The alternative (route a type-position auxiliary's *type* reach into the
    -- type bucket, its *value* reach into the term bucket) was implemented and
    -- measured: it needs a third traversal per declaration under a second cache
    -- partition, and cost +54% extract wall-clock on a 2354-atom project against
    -- a +2 s budget, to move 4 edges. A folded edge is indirect by construction,
    -- so the bucket whose consumers tolerate indirection is the right home for
    -- all of them; `dependencies` (the union) carries them either way, which is
    -- what verification-status propagation reads.
    let fromType ← foldOccurrences walk info.typeDependencies
    let fromTerm ← foldOccurrences walk info.termDependencies
    let foldedTerm ← mergeFolded info.name projTermDeps (fromType ++ fromTerm)
    return (sortDedupNames (projTypeDeps ++ foldedTerm), projTypeDeps, foldedTerm)
  let st ← auxCache.get
  let (result, st) := act.run st
  auxCache.set st
  return result

/-- Per-module cache of `getModuleSourcePath` results (project-relative, `./`
    stripped, `""` when the source file is not found). One `pathExists` per module
    instead of one per declaration. -/
abbrev ModulePathCache := IO.Ref (Std.HashMap Name String)

/-- A `ModulePathCache` seeded with the source paths that Lake reports for the
    project's modules (`PreparedProject.sourcePaths`), so a module of a library with a
    `srcDir` gets the file Lake compiles, not `<project>/<Mod>.lean` (issue #176). A
    seeded path that is `""` or whose file is missing is cached as `""`, never
    replaced by a file at the project root. Modules not in `sources` still go through
    `getModuleSourcePath`. -/
def seedModulePathCache (projectPath : System.FilePath)
    (sources : Array (Name × String)) : IO ModulePathCache := do
  let mut m : Std.HashMap Name String := {}
  for (mod, rel) in sources do
    let rel := stripLeadingDotSlash rel
    m := m.insert mod (if !rel.isEmpty && (← (projectPath / rel).pathExists) then rel else "")
  IO.mkRef m

/-- `getModuleSourcePath` through the cache. -/
def moduleSourcePathCached (cache : ModulePathCache) (env : Environment)
    (projectPath : System.FilePath) (modName : Name) : IO String := do
  if let some p := (← cache.get)[modName]? then
    return p
  let p := match ← getModuleSourcePath env projectPath modName with
    | some p => stripLeadingDotSlash p
    | none => ""
  cache.modify (·.insert modName p)
  return p

/-- A declaration's attributes, as `declAttributes` computes them. -/
structure DeclAttrs where
  /-- The emitted `attributes` array: the tag-set and handle tags plus every scanned
      `@[…]` name. -/
  attributes : Array String := #[]
  /-- The scanned header carries `externally_verified` (whether or not it names the
      declaration): a range-sharer *shows* its neighbour's tag this way. -/
  headerShowsTag : Bool := false
  /-- The scanned header carries `externally_verified` **and** its head line names the
      declaration (`headerNamesDecl`): what the source scan used to trust. Audit input
      only (`Taint.tagAudit`). The tag set (`TagSet`) decides trust. -/
  headerNamesTag : Bool := false
  deriving Repr, BEq, Inhabited

/-- The attributes of a declaration. They are:
    - `externally_verified` when `tagged` (the caller read the tag set from the
      environment, `TagSet.externallyVerifiedTagSet`, and probe-lean's own handle)
    - `primary_spec` from probe-lean's handle
    - when `scanSource`, every `@[…]` name scanned from the header of `range`.
    The scan is informative. It is the only source for attributes probe-lean does
    not register (`step`, `progress`, `simp`, …), and its two `header*` findings feed
    the tag audit.
    The **one** place attributes are computed: the atom's `attributes` array and the
    audit both read this. -/
def declAttributes (env : Environment) (projectPath : System.FilePath) (fileCache : FileCache)
    (pathCache : ModulePathCache) (name moduleName : Name) (range : Option CodeTextInfo)
    (scanSource : Bool) (isInstance : Bool := false) (tagged : Bool := false) : IO DeclAttrs := do
  let mut attrs : Array String := #[]
  let mut shows := false
  let mut names := false
  if primarySpecAttr.hasTag env name then
    attrs := attrs.push "primary_spec"
  if tagged then
    attrs := attrs.push "externally_verified"
  if scanSource then
    if let some r := range then
      let sourcePathStr ← moduleSourcePathCached pathCache env projectPath moduleName
      let header ← scanDeclHeader fileCache projectPath sourcePathStr r.linesStart r.linesEnd
      for sa in header.attributes do
        if !attrs.contains sa then
          attrs := attrs.push sa
      if header.attributes.contains "externally_verified" then
        shows := true
        names := headerNamesDecl header.headCode name isInstance
  return { attributes := attrs.qsort (· < ·), headerShowsTag := shows, headerNamesTag := names }

/-- The generated names (`isGeneratedDecl`) among the dependencies of `decls`,
    except the names of `decls` themselves: an emitted atom keeps its edges, also a
    merged name that the importer kept from a module without a range.
    Each distinct name is tested once. A name occurs in the dependency lists of many
    declarations, and `declInfoToAtom` looks every occurrence up in this set. -/
def generatedDepNames (env : Environment) (decls : Array DeclInfo) : Std.HashSet Name :=
  Id.run do
    let mut seen : Std.HashSet Name := decls.foldl (init := {}) fun s d => s.insert d.name
    let mut gen : Std.HashSet Name := {}
    for d in decls do
      for deps in [d.typeDependencies, d.termDependencies] do
        for n in deps do
          if !seen.contains n then
            seen := seen.insert n
            if isGeneratedDecl env n then gen := gen.insert n
    return gen

/-- Convert a DeclInfo to an Atom. `attrs` is the declaration's attribute list from
    `declAttributes`, computed once by the caller (`Taint.computeAttributes`) for every
    source-visible constant of P: the tag audit needs them for non-emitted constants
    too. `emitted` is the name set of the declarations that this run emits as atoms
    (`isGeneratedFixpointBody`). -/
def declInfoToAtom (env : Environment) (projectPath : System.FilePath) (projFilter : ProjectFilter)
    (crate : String) (pathCache : ModulePathCache) (auxCache : AuxDepCache)
    (emitted : NameSet) (generated : Std.HashSet Name) (attrs : Array String)
    (info : DeclInfo) : IO Atom := do
  let sourcePathStr ← match info.sourceInfo with
    | some _ => moduleSourcePathCached pathCache env projectPath info.moduleName
    | none => pure ""

  -- External deps: names outside `projFilter` (the extraction's module filter)
  -- that are not generated (`generated`, from `generatedDepNames`): Mathlib, core, other packages, and
  -- under `--module`/`--library` the project's own unselected modules. Emitted
  -- alongside the filtered deps so a downstream classifier gets the direct edges
  -- to external anchors that `projTypeDeps`/`projTermDeps` drop (direct only: the
  -- fold never adds here, see `docs/schema.md`, "Auxiliary-dependency folding").
  --
  -- Partitioned in one pass per list rather than filtered once per output array:
  -- the generated-name test hashes the name and so does the module lookup, and with
  -- proof terms included these lists run to tens of thousands of entries per
  -- project. Input order is preserved, so both outputs stay name-sorted (P14).
  -- The direct edge to a generated `partial_fixpoint` body is dropped too: it is
  -- never an atom, and the fold below adds its callees (issue #135).
  let partitionDeps (deps : Array Name) : Array Name × Array Name :=
    deps.foldl (init := (#[], #[])) fun (proj, ext) dep =>
      if generated.contains dep ||
         isGeneratedFixpointBody env (projFilter.contains env) emitted.contains dep then
        (proj, ext)
      else if projFilter.contains env dep then (proj.push dep, ext)
      else (proj, ext.push dep)

  let (directProjTypeDeps, extTypeDeps) := partitionDeps info.typeDependencies
  let (directProjTermDeps, extTermDeps) := partitionDeps info.termDependencies

  -- Additive auxiliary fold (issue #99): recover the project edges hidden under
  -- non-emitted auxiliaries. `ext*` above are already final — the fold never
  -- touches them (see the `DepClass` invariant note).
  let (projDeps, projTypeDeps, projTermDeps) ←
    foldAtomDeps env (projFilter.contains env) auxCache info
      directProjTypeDeps directProjTermDeps emitted.contains

  let rustSource ← getDeclRustSource env info.name
  let isRelevant := if crate.isEmpty then true else isRelevantSource rustSource crate
  -- Tagged `@[primary_spec]`, or marked by the word `primary-spec` in its docstring.
  -- Rule 1, the `dependencies` fallback, the generated-theorem exception and the
  -- collision warning read this one flag, so the two forms behave the same.
  let isPrimarySpec :=
    primarySpecAttr.hasTag env info.name || (← hasPrimarySpecMarker env info.name)

  return {
    name := probeRef info.name
    leanName := info.name
    displayName := info.displayName
    dependencies := projDeps.map probeRef
    typeDependencies := projTypeDeps.map probeRef
    termDependencies := projTermDeps.map probeRef
    typeDependenciesExternal := extTypeDeps.map probeRef
    termDependenciesExternal := extTermDeps.map probeRef
    codeModule := info.moduleName.toString
    codePath := sourcePathStr
    codeText := if sourcePathStr.isEmpty then none else info.sourceInfo
    kind := info.kind
    isRelevant := isRelevant
    isInPackage := true
    isProtected := Lean.isProtected env info.name
    rustSource := rustSource
    attributes := attrs
    isPrimarySpec := isPrimarySpec
    codomainHead := info.codomainHead.map (·.toString)
    codomainIsProp := info.codomainIsProp
    codomainIsType := info.codomainIsType
    codomainLastArgIsBool := info.codomainLastArgIsBool
    stepProgramHead := info.stepProgramHead
  }

end ProbeLean
