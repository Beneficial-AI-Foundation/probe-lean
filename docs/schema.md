# Schema 3.0: Lean Instantiation

Version: 3.0
Parent document: [probes/docs/envelope-rationale.md](https://github.com/Beneficial-AI-Foundation/probe/blob/main/docs/envelope-rationale.md)

This document defines the Lean-specific details for Schema 3.0 as produced by `probe-lean`: the
envelope, the code-name format, the declaration kinds, every atom field, and the contracts behind
`verification-status` and the dependency arrays. [verification-status.md](verification-status.md)
explains how the kernel walk decides each status. CLI flags and stderr output are in
[usage.md](usage.md).

## Envelope

The envelope fields (`schema`, `schema-version`, `tool`, `source`, `timestamp`, `data`) are
defined by the parent document. probe-lean registers two `schema` values:

| schema | Command | `data` holds |
|--------|---------|--------------|
| `probe-lean/extract` | `extract` | Unified atoms keyed by code-name |
| `probe-lean/viewify` | `viewify` | Molecules for the web UI keyed by `<code-path>/<name_last>` |

`source.repo` and `source.commit` are required strings. If a value is unavailable, the string is
empty.

The example below shows `extract` output with three atoms. `hashRound` is a trusted model in a
`*External` module. `check` reads `"verified"` with `"status-origin": "kernel-taint"` because its
`sorry` sits in an auxiliary constant that is not an atom. `prove` is clean. The example omits the
other atoms that the arrays name. Keys appear in descending order at every level, because
`Json.mkObj` sorts them and the printer emits them reversed (see `AtomsOutput` in
`ProbeLean/Types.lean`).

```json
{
  "tool": { "version": "0.16.0", "name": "probe-lean", "command": "extract" },
  "timestamp": "2026-03-05T14:30:00Z",
  "source": {
    "repo": "https://github.com/Verified-zkEVM/ArkLib",
    "package-version": "f6e5d4c",
    "package": "Arklib",
    "language": "lean",
    "commit": "f6e5d4c"
  },
  "schema-version": "3.0",
  "schema": "probe-lean/extract",
  "data": {
    "probe:ArkLib.SumCheck.hashRound": {
      "verification-status": "trusted",
      "type-dependencies": [],
      "trusted-reason": "external",
      "term-dependencies": [],
      "rust-source": null,
      "language": "lean",
      "kind": "def",
      "is-relevant": true,
      "is-protected": false,
      "is-primary-spec": false,
      "is-lean-generated": false,
      "is-in-package": true,
      "is-ignored": false,
      "is-hidden": false,
      "is-aeneas-generated": false,
      "display-name": "hashRound",
      "dependencies": [],
      "codomain-last-arg-is-bool": false,
      "codomain-is-prop": false,
      "codomain-head": "Nat",
      "code-text": { "lines-start": 10, "lines-end": 12 },
      "code-path": "ArkLib/SumCheck/HashExternal.lean",
      "code-module": "ArkLib.SumCheck.HashExternal",
      "assumptions": []
    },
    "probe:ArkLib.SumCheck.Protocol.Verifier.check": {
      "verification-status": "verified",
      "type-dependencies": [],
      "term-dependencies": [],
      "status-origin": "kernel-taint",
      "rust-source": null,
      "language": "lean",
      "kind": "def",
      "is-relevant": true,
      "is-protected": false,
      "is-primary-spec": false,
      "is-lean-generated": false,
      "is-in-package": true,
      "is-ignored": false,
      "is-hidden": false,
      "is-aeneas-generated": false,
      "display-name": "check",
      "dependencies": [],
      "codomain-last-arg-is-bool": false,
      "codomain-is-prop": false,
      "codomain-head": "Fin",
      "code-text": { "lines-start": 70, "lines-end": 72 },
      "code-path": "ArkLib/SumCheck/Protocol.lean",
      "code-module": "ArkLib.SumCheck.Protocol",
      "assumptions": ["sorryAx"]
    },
    "probe:ArkLib.SumCheck.Protocol.Prover.prove": {
      "verification-status": "transitively-verified",
      "type-dependencies": ["probe:ArkLib.SumCheck.Protocol.Prover.State"],
      "term-dependencies-external": ["probe:List.foldl"],
      "term-dependencies": [
        "probe:ArkLib.SumCheck.Protocol.Prover.computeRoundPoly",
        "probe:ArkLib.SumCheck.hashRound"
      ],
      "specs": ["probe:ArkLib.SumCheck.Protocol.Prover.prove_spec"],
      "rust-source": null,
      "primary-spec": "probe:ArkLib.SumCheck.Protocol.Prover.prove_spec",
      "language": "lean",
      "kind": "def",
      "is-relevant": true,
      "is-protected": false,
      "is-primary-spec": false,
      "is-lean-generated": false,
      "is-in-package": true,
      "is-ignored": false,
      "is-hidden": false,
      "is-aeneas-generated": false,
      "display-name": "prove",
      "dependencies": [
        "probe:ArkLib.SumCheck.Protocol.Prover.State",
        "probe:ArkLib.SumCheck.Protocol.Prover.computeRoundPoly",
        "probe:ArkLib.SumCheck.hashRound"
      ],
      "codomain-last-arg-is-bool": false,
      "codomain-is-prop": false,
      "codomain-head": "ArkLib.SumCheck.Protocol.Prover.State",
      "code-text": { "lines-start": 42, "lines-end": 67 },
      "code-path": "ArkLib/SumCheck/Protocol.lean",
      "code-module": "ArkLib.SumCheck.Protocol",
      "assumptions": []
    }
  }
}
```

A theorem atom has the same fields with `"kind": "theorem"`. When it carries `@[primary_spec]`, it
also has `"attributes": ["primary_spec"]` and `"is-primary-spec": true`. When its docstring has the
word `primary-spec`, it has `"is-primary-spec": true` and no new attribute.

## Package version

`source.package-version` is always non-empty. It is an opaque identifier, not necessarily semver:

1. the `version` field of `lakefile.toml` if present (`"0.1.0"`). A `lakefile.lean` is not parsed.
2. otherwise the short git commit hash (`"a1b2c3d"`).
3. otherwise `"0.0.0"`.

The output filename has the form `lean_<package>_<version>.json`, for example
`lean_ExampleProject_0.1.0.json` or `lean_Arklib_a1b2c3d.json`.

## Code-name format

A Lean atom's code-name is `probe:` followed by `Name.toString` of the raw Lean name. Every
reference to a declaration in `dependencies`, the categorized dependency arrays, `specs` and
`primary-spec` uses the same string.

- `probe:ArkLib.SumCheck.Protocol.Prover.prove`
- `probe:Mathlib.Data.Nat.Basic.succ_pos`

Lean stores a private declaration `Bar.foo` of module `M` under the raw name
`_private.M.0.Bar.foo`, and the code-name keeps this prefix: `probe:_private.M.0.Bar.foo`. So
two private declarations with the same name in different modules get different code-names.
`display-name` is still `foo`.

A code-name starts with `probe:_private.` exactly when the declaration is private. This is how
a consumer finds private atoms. No public code-name starts with `probe:_private.`, because
probe-lean does not emit a public name whose first component starts with `_`.

The code-name embeds no package or version. `source.package` tells projects apart. Two
different raw names can print as the same string, for example `«#foo.bar»` (one component) and
`«#foo».bar` (two components). Then `extract` prints a duplicate-name warning and the output
keeps one of the two atoms.

## Declaration kinds (`kind`)

`kind` corresponds to the generic spec's `mode` field, in Lean-native terms.

| Value | Lean construct | Notes |
|-------|---------------|-------|
| `def` | `def` | Computable definition |
| `theorem` | `theorem` | Proven proposition (erased at runtime) |
| `abbrev` | `abbrev` | Reducible definition |
| `projection` | (auto) | Structure field or class method projection (`env.isProjectionFn`). This includes the projection of a Prop-valued field or class parent, which Lean compiles as a theorem. |
| `class` | `class` | Type class |
| `structure` | `structure` | Record type |
| `inductive` | `inductive` | Inductive type |
| `instance` | `instance` | Registered in Lean's instance table: the keyword, `scoped instance`, or `attribute [instance]` in the declaring module |
| `axiom` | `axiom` | Assumed without proof. Always `"trusted"`. |
| `opaque` | `opaque` | Opaque definition (no unfolding) |
| `quot` | `Quot` | Quotient type (built-in) |

### Relationship to probe-verus

probe-verus uses the same field name with Verus's own values. Each tool keeps its language's
native declaration taxonomy:

| Concept | Verus `kind` | Lean `kind` |
|---------|-------------|-------------|
| Executable code | `exec` | `def`, `abbrev`, `projection`, `instance`, `opaque` |
| Specification | `spec` | `theorem`, `axiom` |
| Proof | `proof` | No separate kind. The proof is the body of a `theorem`. |
| Type definition | none | `class`, `structure`, `inductive`, `quot` |

`kind` is the form of the declaration, not a code or proof classification. A
Prop-valued projection (`Bundle.pos`) and a `def` whose type is a proposition are proofs.

This table maps kinds only. The atoms that can receive `specs` are a smaller set, see
[spec-relationships.md](spec-relationships.md). For example, a `projection` is never a spec
target.

## Atom fields (`probe-lean/extract`)

Every atom carries every field below unless the type says "or absent". The Source column says
where the value comes from: auto (computed from the environment), config
(`.verilib/probes/config.json`), attribute (a Lean attribute on the declaration), or docstring
(the docstring of the declaration).

| Field | Type | Source | Description |
|-------|------|--------|-------------|
| `display-name` | string | auto | Last component of the name. |
| `kind` | string | auto | Declaration kind, see above. |
| `language` | string | auto | Always `"lean"`. |
| `dependencies` | array | auto | The union of `type-dependencies` and `term-dependencies`. See [Dependency arrays](#dependency-arrays). |
| `type-dependencies` | array | auto | `probe:` names inside the module filter that the type signature mentions. Folding never adds here. |
| `term-dependencies` | array | auto | `probe:` names inside the module filter that the body or proof mentions, plus names the fold recovers. For an inductive type, also the names that its constructor signatures mention, except the inductive itself. For a function of a recursive block, also the functions of the block that its stored source body names, after three filters, see [Recursive definitions](#recursive-definitions). See [Auxiliary-dependency folding](#auxiliary-dependency-folding). |
| `type-dependencies-external` | array or absent | auto | `probe:` names outside the module filter that the type mentions directly. Absent when empty. |
| `term-dependencies-external` | array or absent | auto | Same for the body or proof, and for the constructor signatures of an inductive type. |
| `code-module` | string | auto | Module containing the declaration. For a merged declaration, see [Dependency arrays](#dependency-arrays). |
| `code-path` | string | auto | Source path relative to the project root: the file Lake compiles for `code-module`, under the `srcDir` of its library. Empty when Lake gives no file inside the project, or when two owners of the module name different files. |
| `code-text` | object or null | auto | `{ "lines-start": N, "lines-end": N }`. |
| `is-in-package` | bool | auto | Always `true`: probe-lean extracts only the project's own modules. Kept as a generic signal. |
| `is-relevant` | bool | auto / config | See [Relevance](#relevance). |
| `is-hidden` | bool | auto / config | See [Generated-code hiding](#generated-code-hiding). |
| `is-lean-generated` | bool | auto | Core-Lean output: `deriving`-generated instance clusters and structure or class projections. |
| `is-aeneas-generated` | bool | config + auto | Exists only because of Aeneas, see [Generated-code hiding](#generated-code-hiding). |
| `is-ignored` | bool | config | From the config's `is-ignored` list. Always an editorial decision. |
| `is-protected` | bool | auto | The declaration is `protected` (`Lean.isProtected`). A `private protected` declaration reads `true`. Output from before 0.24.0 has no field, and readers take `false`. |
| `is-primary-spec` | bool | attribute + docstring | The declaration carries `@[primary_spec]`, or its docstring has the word `primary-spec`. This means tagged or marked, not chosen, see [spec-relationships.md](spec-relationships.md). |
| `attributes` | array or absent | attribute | Lean attributes on the declaration. Absent when empty. Not evidence of trust, see [Attributes](#attributes). |
| `rust-source` | string or null | auto | Path from an Aeneas docstring's `Source: 'path'` line. probe-lean reads the declaration's own docstring first, then the docstring of its sibling `<name>_body`. |
| `specs` | array or absent | auto | Theorem atoms whose statement mentions this atom. Only spec targets have `specs`, see [spec-relationships.md](spec-relationships.md). Absent when empty. An atom is "specified" when `specs` is non-empty. |
| `primary-spec` | string or absent | auto | The primary specification theorem, see [spec-relationships.md](spec-relationships.md). |
| `verification-status` | string or absent | auto | One of the five values in [Verification status](#verification-status-and-the-trusted-base). |
| `trusted-reason` | string or absent | auto | Only when `verification-status` is `"trusted"`: `"axiom"`, `"externally_verified"` or `"external"`. A member of T whose statement rests on a project `sorry` has none. |
| `status-origin` | string or absent | auto | `"kernel-taint"` on an atom that reads `"verified"` because the walk found a reachable project `sorry`, a member of T with a tainted statement included. See [Re-deriving statuses](#re-deriving-statuses). |
| `assumptions` | array or absent | auto | The axioms and trusted constants that the atom rests on, other than `propext`, `Classical.choice` and `Quot.sound`. Present on every atom with a status, absent under `--skip-verify`. See [Assumptions](#assumptions). |
| `codomain-head` | string or absent | auto | Head constant of the result type after stripping `∀`/`→` binders, if it is a constant. |
| `codomain-is-prop` | bool | auto | The result type is `Sort 0`. |
| `codomain-last-arg-is-bool` | bool | auto | The final application argument of the result type is `Bool`. |

### Dependency arrays

The module filter is the emitted set: every project module of the import closure (P), the modules
of P that the `--library` libraries own, or the `--module` selection.
`dependencies` is exactly the union of `type-dependencies` and `term-dependencies`. Deduplication
uses declaration identity (the raw Lean name). Two different raw names that print as the same
string (see [Code-name format](#code-name-format)) can therefore both appear. This is permitted
and silent, and `tools/audit/compare-extract.py` reports it as a diagnostic.

An inductive type has no body. Its constructor signatures are its definition, so the names that
they mention are term edges. They add nothing to `type-dependencies`. A name that the inductive's
own type also mentions, such as an index type, is both a type and a term edge: in
`type-dependencies` and `term-dependencies`, or in both `*-external` arrays for an external name. `specs` and `primary-spec` come from the
dependencies of theorems only, so these edges of an inductive type do not change either field.

A function of a recursive `mutual` block of structural, well-founded or `partial_fixpoint`
recursion can also have a term edge to the functions of the block that it calls, see
[Recursive definitions](#recursive-definitions) for the rule and its filters.

`type-dependencies` is exactly the signature, so `specs` and `primary-spec` derive from it. The
`*-external` arrays list Mathlib, core, other packages, and, under `--module`/`--library`, the
project's own unselected modules. They hold direct references only. An external constant reached
only through an auxiliary is not listed, and neither is a generated declaration (`Nat.rec`, the
`mk` of a structure). See [Generated declarations](#generated-declarations).

Several project modules can declare the same name (a merged declaration). Then all four split
arrays hold the edges of every version, see
[merged declarations](verification-status.md#merged-declarations). `code-module` is the module
that Lean's importer attributes the name to. If that module is outside the `--module`/`--library`
selection, or registers no declaration range, `code-module` is the first selected declaring module
that registers one. `code-path` and `code-text` follow `code-module`.

#### Recursive definitions

The rule for a definition (`def`, `abbrev`, `instance`) that Lean compiles by structural,
well-founded or `partial_fixpoint` recursion, `inductive_fixpoint` and `coinductive_fixpoint`
included (issue #172): its `term-dependencies` are the edges of its compiled value, plus each
other function of its recursive block that its stored source body names, after the three filters
below. The list is never
shorter than the list from the compiled value alone. No other name of the stored body is added.

Lean compiles a recursive `mutual` block so that the compiled value of a function does not name
the other functions of the block:

- Well-founded recursion packs the block into a hidden function `f._mutual`. Each function is a
  wrapper that calls it with a `PSum` value that selects the function to run.
- Structural recursion compiles each function to a `brecOn` term that reaches the bodies of the
  whole block, on some Lean versions through range-less helpers `f._f`.
- `partial_fixpoint` (and `inductive_fixpoint`, `coinductive_fixpoint`) packs the block into
  `f.mutual`.

The fold through these terms gives each function the callees of the whole block, but not the
functions of the block. Lean also stores the source body of each function for its equation
lemmas. In that body the calls of the other functions of the block keep their names, except a call
inside a proof that Lean abstracts into an auxiliary `f._proof_N`. `extract` adds no edge for
such a call. `extract`
reads `EqnInfo.value` (the stored body) and `EqnInfo.declNames` (the functions of the block, the
function itself among them) from the extensions `Lean.Elab.WF.eqnInfoExt`,
`Lean.Elab.Structural.eqnInfoExt` and `Lean.Elab.PartialFixpoint.eqnInfoExt`, with
`MapDeclarationExtension.find?`. This reads the entries of the declaring module and works
without `loadExts`. The extensions, both fields and `find?` have the same meaning on Lean
4.28.0-rc1, 4.31.0, 4.35.0, 4.36.0 and 4.37.0-rc1 (checked in the toolchain sources and with the
tests). probe-lean imports at `OLeanLevel.private`, where a `module` file also stores the body
of a definition that it does not expose. A `where` or `let rec` helper that is part of the
recursion is a function of the block.

Example, from `tests/fixtures/aux-fold/Demo/Mutual.lean`:

```lean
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
```

| Atom | `term-dependencies` in 0.25.0 | `term-dependencies` now |
|---|---|---|
| `wfEven` | `mutLeafA`, `mutLeafB` | `mutLeafA`, `mutLeafB`, `wfOdd` |
| `wfOdd` | `mutLeafA`, `mutLeafB` | `mutLeafA`, `mutLeafB`, `wfEven` |

Both functions keep `mutLeafA` and `mutLeafB`: this is the over-approximation. Each function of a
block lists the callees of the bodies of all functions of the block that the fold reaches, because
the fold follows the compiled code, which holds all of them. The stored body is added and does not replace the
compiled code:

- The stored body lacks the termination proof. The lemmas that `decreasing_by` uses are
  dependencies that the kernel checks, and they come only from the compiled code.
- `verification-status` comes from the kernel walk over the compiled code (see
  [verification-status.md](verification-status.md#recursive-blocks)). With fewer edges than the
  compiled code, a tainted function could have no graph path to its `sorry`.

Three filters keep the added edges in line with the kernel walk:

- Only functions of the block are added. A `@[wf_preprocess]` lemma can remove a constant from
  the compiled code only. If that constant is tainted, an edge to it makes the graph reach a
  `sorry` that the walk does not reach.
- An edge to a function that the walk taints is added only if the calling function is tainted
  too. The walk can find a `sorry` through the signature of one function of the block only.
- A function of the block that Lean generated (`isGeneratedDecl`, section "Generated
  declarations") or that has no declaration range is not added. It is never an atom, so the fold can follow the edge into values that
  the walk does not read, for example the body of a trusted constant.

Not covered:

- A recursive `partial def`. Lean stores no body for it. It is an `opaque` constant whose value is
  a default value of its type, not the implementation (`f._unsafe_rec`), so its edges are only
  those of that value.
- A recursive `unsafe def`. Lean stores no body, and its compiled value names the functions it
  calls.
- A theorem and a definition whose type is a proposition. Lean stores no body for them.
- A recursive `opaque` constant. Lean can store a body for it, but `extract` reads stored
  bodies of definitions only.
- A recursive block without a declaration range. The fold does not read stored bodies.

### Relevance

When the config has no `relevant-crate`, `is-relevant` is `true` for every atom. When it has one,
an atom without a `rust-source` reads `false`. Any other atom reads `true`
only under three conditions: its source contains the crate name, does not start with `/`, and
does not contain `/cargo/registry/`.

### Generated-code hiding

probe-lean sets `is-hidden` from the config's `is-hidden` list, and also on auto-detected
generated atoms: `deriving` clusters, projections, and `@[step]` companions. Atoms that match a
config suffix are flagged generated but not hidden.

An entry of the `is-hidden`, `is-ignored` and suffix lists matches the name without the private
prefix, and also the code-name without `probe:`. For example, the entry `aux` matches every
private `aux`, and the entry `_private.M.0.aux` matches only the `aux` of module `M`.

Two kinds of atom are `is-aeneas-generated`. The first has a name that ends with a suffix in the
config's `extraction-artifact-suffixes`. The second is the companion theorem `X.mvcgen_spec` that
Aeneas's `@[step]` adds next to a tagged `theorem X`.

After transitive enrichment, `extract` clears `is-hidden` on contaminated generated atoms. A
contaminated generated atom reads `"verified"`, `"unverified"` or `"failed"`. This lets consumers
of `extract` output trace a taint through these atoms. Clean and trusted generated
atoms stay hidden. `--skip-enrich` skips this step. `viewify` drops all generated atoms
regardless.

The editorial flags (`is-hidden`, `is-lean-generated`, `is-aeneas-generated`, `is-ignored`) are a
backward-compatible convenience. In the recommended pipeline for Aeneas projects, probe-aeneas
computes them from the generic facts that probe-lean provides (`attributes`, name patterns,
`rust-source`).

### Attributes

probe-lean's own handle supplies `primary_spec`. A lexer-aware scan supplies every other name
(`step`, `progress`, `simp`). The scan reads only the `@[…]` blocks in the declaration's header. A tag
quoted in a docstring, comment, string or neighbouring declaration is not attributed. The scan
skips the attribute kinds `local` and `scoped`: `@[local step]` lists `step`. It reads blocks on
one line.
If the header scan finds `externally_verified`, or the declaration is in the attribute's tag set
read from the environment, the array lists it. A tag attached by an `attribute` command therefore
shows here too.

A constant that shares a tagged declaration's range shows the parent's scanned tags,
`externally_verified` included. Examples are a generated companion, a `deriving` instance, and a
projection of a one-line `structure`. So this array is not evidence of trust. Read
`trusted-reason`.

### Codomain facts

The `codomain-*` fields are neutral primitives. probe-lean does not classify declarations. A
downstream tool reconstructs the codomain shape from them plus its own catalogue. The envelope
carries no `classification` object and no `source.class` field.

### Specs and primary-spec

Only a spec target has `specs` and `primary-spec`. A spec target is a data `def`, `abbrev`,
`instance`, `opaque` or `axiom`: a constant that is not a proof, a predicate or a type former
(a type alias such as `abbrev Score : Type := Nat`). `specs` lists
the theorems whose statement (`type-dependencies`) names the target. Generated theorems are
excluded unless they carry `@[primary_spec]` or the docstring marker `primary-spec`.
`primary-spec` picks one of them: a `@[primary_spec]` tag or a docstring marker, then a known framework attribute, then the `<def>_spec` or `<def>.spec`
name, then a `<last>.spec` or `<last>_spec` name in any namespace, then the only spec. The rules
read the step program head of each theorem, which is not in the output. [spec-relationships.md](spec-relationships.md) states the rules, the edge cases and the
reasons for each decision.

## Verification status and the trusted base

A kernel walk decides `verification-status`. The build log and the emitted graph do not.
`sorry` elaborates to the `sorryAx` axiom. The walk follows the constant graph of every constant of
every project module of the import closure (the set P, see
[Notation](verification-status.md#notation)), atoms or not. It stops at two boundaries:

- the project boundary. Lean and every dependency package in `lake-manifest.json` are trusted
  wholesale.
- the proof of each member of the trusted base T inside the project, defined by the three rules
  below. The walk still follows the statement of a member of T.

| Status | Meaning |
|--------|---------|
| `"trusted"` | In T, and its statement does not rest on a project `sorry`. `trusted-reason` says why. |
| `"unverified"` | The declaration's own type or value names `sorryAx` (a direct carrier). For a member of T, only its type counts. |
| `"verified"` | Locally sorry-free, but an unexcused project `sorry` is reachable from it. |
| `"transitively-verified"` | No project `sorry` is reachable except through the proof of a trusted declaration ("clean modulo T"). |
| `"failed"` | Currently never produced. |

Under `--skip-enrich`, atoms that are clean modulo T read `"verified"`, and
`"transitively-verified"` never appears. Under `--skip-verify`, only the atoms that read
`"trusted"` get a status, and no atom gets `status-origin` or `assumptions`. An atom whose name is not in P gets no status, and
`extract` prints a warning.

The trusted base, one shared rule set (`ProbeLean/Trust.lean`) in precedence order:

1. `"axiom"`: the Lean `axiom` keyword, generated `native_decide` axioms included.
2. `"externally_verified"`: the declaration is in the `externally_verified` attribute's tag set,
   read from the environment however the tag was attached. Nothing that merely shares a tagged
   declaration's source range is in the set.
3. `"external"`: a non-proof in a module whose name ends with `External`, trusted as a model
   whatever its type. A non-proof is neither a kernel theorem (a `theorem` or a Prop-valued
   projection, which reads `kind: "projection"`) nor Prop-typed.

Trust excuses a declaration's proof, not its statement. The walk follows the type of a trusted
declaration and not its value. For a trusted inductive type or structure, it also follows the
constructors. A `sorry` in its proof or below it does not taint its callers. If
its statement rests on a project `sorry`, it reads `"unverified"` or `"verified"` like any other
declaration, without `trusted-reason`. See
[verification-status.md](verification-status.md#the-walk). Two more consequences a
consumer must know:

- Attribution is per kernel constant. On Lean ≤ 4.28 a `def`'s sorried proof obligation is
  abstracted into `f._proof_1`, so `f` reads `"verified"`. From 4.29 the `sorry` stays inline and
  `f` reads `"unverified"`. On every toolchain `f` is tainted.
- The walk follows kernel dependencies, not executable bodies. A `sorry` in a `partial def` body
  or in an `@[implemented_by]` target does not taint the host. A `native_decide` proof rests on a
  trusted generated axiom.

The scope and limits of each rule, module coverage, merged declarations and the graph check are
in [verification-status.md](verification-status.md).

### Re-deriving statuses

The emitted graph does not always show why an atom is tainted. A carrier with no declaration
range, or a `def`'s abstracted `f._proof_1`, is not an atom. A consumer that recomputes
`"transitively-verified"` from the dependency arrays (hub probe's enrichment) then promotes the
atom or its callers. So every atom from the walk's tainted branch carries
`"status-origin": "kernel-taint"`, also under `--skip-enrich`. Direct carriers read
`"unverified"` and carry no marker.

A consumer must never promote a marked atom. It must also not promote an atom that reaches a marked
atom through non-trusted dependencies. An unmarked `"verified"` atom is clean modulo T and reads
`"verified"` only because of the `--skip-enrich` cap, so a consumer can promote it. Extracts older
than probe-lean 0.16.0 have no marker and must be re-extracted, not re-enriched.

### Assumptions

`assumptions` is the assumption set of the atom: every axiom and trusted constant that it rests
on, other than the standard axioms `propext`, `Classical.choice` and `Quot.sound`. If the proof of
a trusted constant uses `sorry`, the set lists that constant instead of `sorryAx`. The rules are
in [verification-status.md](verification-status.md#assumption-sets).

```json
{ "verification-status": "transitively-verified",
  "assumptions": ["Foo.t._native.native_decide.ax_1_1"] }
{ "verification-status": "transitively-verified",
  "assumptions": ["Foo.vouched_lemma"] }
{ "verification-status": "transitively-verified",
  "assumptions": [] }
```

- Format: bare Lean names (`Name.toString`), without the `probe:` prefix, because most names
  are not atoms. Private names keep their `_private.<module>.0.` prefix. The array is sorted by
  string and has no duplicates.
- Presence: the field is on every atom that has a `verification-status`, also under
  `--skip-enrich`. An empty set gives `[]`. Under `--skip-verify` no atom has the field, a
  `"trusted"` atom included. An atom without a status never has it.
- Relation to the status: the field does not change `verification-status`. An atom that reads
  `"unverified"`, or `"verified"` with `"status-origin": "kernel-taint"`, always has `"sorryAx"`
  in its set. The converse does not hold. A `sorry` in a dependency package puts `"sorryAx"` in
  the set of a `"transitively-verified"` atom, because the status walk does not search
  dependency proofs. An axiom such as `axiom bad : False` leaves its callers
  `"transitively-verified"`, and only this field names it.
- Atom lookup: if a name has an atom, the code-name of that atom is `probe:` followed by the
  name (see [Code-name format](#code-name-format)). Most names have no atom, for example
  generated axioms and dependency constants.

## Generated declarations

Lean generates declarations next to the ones in the source: matchers, recursors, equation lemmas
and other companions. `extract` emits no atom for a generated declaration and drops every
dependency edge to it. `generatedKind` in `ProbeLean/Analysis.lean` decides which declarations
are generated. It reads what Lean records about a declaration, not the shape of its name, so a
human-written `False.elim`, `Option.elim`, `AdjoinRoot.mk` or `Int.Linear.eq_def` stays an edge.

A declaration is generated when one of these rules holds, in this order:

1. A name part starts with `_` (`X._proof_1`, `X._sunfold`), or the name has macro scopes.
   probe-lean also applies this rule to a name that a human wrote, such as `def _x`.
2. Lean registered the declaration as a matcher (`X.match_1`).
3. Lean tagged it as an auxiliary recursor (`casesOn`, `recOn`, `brecOn`, `below`) or as a
   `noConfusion`, or it is a recursor (`X.rec`), or it is the `below` inductive or the `brecOn`
   theorem of a recursive inductive predicate (`below_N` and `brecOn_N` only for the `N` that Lean
   makes for a nested type, written as Lean writes it: `brecOn_1`, not `brecOn_01`), and its
   type names the predicate and has the signature that Lean gives it (the parameters, one
   `motive` per type of the block, each a predicate over a type of the block whose index arguments are its own binders, the indices, the major premise, and for `brecOn` the `F_i`). Lean does not tag the last two, but it makes them for every such
   predicate that is not a `class inductive`, and nobody else can declare those names.
4. It is an equation lemma of a definition `f` (`eq_N`, `eq_def`, `eq_unfold`): a theorem whose
   type names `f`. A metaprogram can add a range-less `f.eq_9 : True` or a definition named
   `f.eq_9`, and neither is one. With a range, an equation of a definition must also be declared in the module of `f`,
   because with the module system Lean reserves neither `f.eq_9` nor its private form in a
   module that imports an `f` whose body is not exposed. Under a matcher, only a numbered `eq_N` in the private form
   that Lean gives matcher equations counts. Lean rejects a hand-written `f.eq_1` ("is a reserved name"),
   but a `theorem f.eq_99 : True` written before `f` passes.
5. It has no declaration range, and its name has a form that Lean generates: an equation lemma
   of a matcher (a theorem whose type names the matcher), a name that Lean realizes on demand (`congr_simp`, `hcongr_N`, `induct`,
   `fun_cases`), a constructor lemma (`inj`,
   `injEq`, `sizeOf_spec`) under a constructor, a companion (`noConfusionType`, `ctorIdx`,
   `ctorElim`, `below_N`, ...) or a helper of `deriving DecidableEq` (`ofNat`) under an inductive type, or `casesOn` or `functor_unfold` under
   a `coinductive` predicate.
6. It is the constructor `mk` of a structure.
7. It has no declaration range, and a parent name is a generated declaration by rules 1 to 5
   (`X.match_1.splitter`, `Nat.brecOn.go`). For a private name, the parent can also be private
   to another module (`_private.L.0.f.match_1.splitter` under a matcher of module `M`). The `mk` of a structure does not count as a parent:
   a human can write `Point.mk.foo`.

Lean records a declaration range for every declaration in the source. So rules 5 and 7 never
apply to a human-written declaration, such as a theorem `Color.rec.user` or a `ctorIdx` theorem
under a `Prop`-valued inductive type. Rules 1 to 4 do not depend on the range. Some generated
declarations have a range: `add_decl_doc T.below` and `add_decl_doc f.eq_1` give the generated
`T.below` and `f.eq_1` one, and rules 3 and 4 still catch them. A generated declaration that only the name rules catch stays an atom when it
gets a range this way, for example `add_decl_doc T.ctorIdx` or `add_decl_doc f.congr_simp`.
For a theorem that several
project modules declare, the range is the one of the selected module that `extract` emits it
from, not the one of the module that the importer kept. The `ext` and `ext_iff` lemmas of `@[ext]` also have a range. No rule catches
them, so they stay atoms.

Constructors: only the `mk` of a structure is generated. A named structure constructor such as
`And.intro` and every constructor of an inductive type, also one named `mk`, stay edges. The test
reads only the name of a structure constructor, so `structure S where mk ::` counts as generated.

A private declaration is tested in its private and its public form. A matcher equation that
another module realizes, such as `_private.M.0.foo.match_1.eq_1`, is generated. So is an equation
lemma that one module realizes for a private definition of another module, such as
`_private.Init.Data.Array.Lemmas.0.Array.mapM.map.eq_1`.

Each generated declaration has a kind, which only the [auxiliary fold](#auxiliary-dependency-folding)
uses. Kind `member` is a structural member of a type or definition: rules 3 and 6, equation
lemmas, constructor lemmas and companions. The fold does not look through it. Kind `auxiliary`
is everything else: rules 1, 2 and 7, the names that Lean realizes on demand, the `ofNat`
helpers of `deriving DecidableEq`, and `casesOn` and `functor_unfold` under a `coinductive`
predicate `P`. The values of these two go through the flat inductive `P._functor`, so the fold
keeps an edge from a caller to a `sorry` under a trusted `P`. When it has a value, the fold looks
through it and adds the project constants under it.

`notation` and `syntax` declarations, such as `«term𝔼[_]»`, are not generated. The `_aux_`
macro rules that they produce are, by rule 1.

## Auxiliary-dependency folding

Lean abstracts embedded proofs and match arms into auxiliary constants (`X._proof_N`,
`X.match_N`, tactic-generated helpers). probe-lean does not emit these as atoms. Without folding,
`host → aux → lemma` leaves no trace of `lemma` (issue #99). `extract` folds the edges under such
auxiliaries into the referencing declaration. This is the authoritative statement of the
invariant. The copies in `ProbeLean/Analysis.lean` and `tools/audit/compare-extract.py` quote it:

> The fold only ever adds names to `term-dependencies`. It never adds to `type-dependencies`,
> never removes an entry from any of the four dependency arrays, never adds to the `*-external`
> arrays, and never changes the atom set.

A recovered edge always lands in `term-dependencies`, also for an auxiliary in the type. Folded
entries are indirect: `term-dependencies` holds what the body names (for an inductive type, what
its constructor signatures name) plus what the declaration reaches through auxiliaries. Use `dependencies` for reachability and `type-dependencies` as the
exact signature.

The fold traverses two classes of value-bearing (`def`, `theorem`, `opaque`) constants. The first
is generated declarations of kind `auxiliary` (see [Generated declarations](#generated-declarations)).
The second is project constants with no declaration range. It does not traverse generated
declarations of kind `member`, axioms, inductives, constructors, recursors, `Quot`, or emitted
atoms. Every equation lemma `f.eq_N` is a `member`, whatever `N` is, unless rule 1 makes it an
`auxiliary` (`_f.eq_1` of a definition `_f`). The fold does not look through an equation lemma,
but it adds an edge to each atom that the statement of the lemma names: the proof of `f.eq_5`
unfolds `f`, so the kernel walk reaches every `sorry` under `f` from a theorem that names only
`f.eq_5`. The statement names `f` and the functions that its right-hand side calls, which can
include a function of a recursive block that `f` itself does not list (see
[Recursive definitions](#recursive-definitions)). Reading the statement also gives the right `f`
when two modules each have a private `f`. Known limit (issue #175): the fold does not follow the proof of an equation lemma.
Lean proves `f.eq_def` of a well-founded definition with the `@[wf_preprocess]` lemmas, which
neither `f` nor the statement names. If such a lemma rests on a `sorry`, the kernel walk still
marks the caller, but the graph has no path to the lemma. `verification-status` does not change. A
direct reference keeps its usual place: the test for generated declarations, not the fold,
decides whether it is listed.

One more rule runs before the fold and drops a direct reference: the generated body of a
`partial_fixpoint` block (issue #135). Lean makes this body for a mutual pair. It also makes it for
a single function whose fixed parameters are not a prefix. The body is a constant `f.mutual`, and
`f` references only that constant. If a name meets all of these conditions, `extract` drops the
direct edge to it:

- The name is `f.mutual`, and Lean recorded it as the body of the `partial_fixpoint` block of `f`.
- The name is in the module filter.
- This run does not emit it as an atom.

The fold then lists the callees of the body.
So no array lists the generated `.mutual` name, and `tools/audit/check-graph.py` prints no
"not found in atom map" warning for it. Any other `X.mutual` stays listed: a hand-written one, and also a range-less one
that metaprogramming added. If the latter is not an atom, the warning still flags it. Lean
records no body for a block whose functions have a proposition as type. For such a block the
direct edge to `f.mutual` stays, and the warning is still printed. This rule does not change
the invariant above, which is about the fold. When `tools/audit/compare-extract.py` compares
output from before and after 0.18.2, it reports these removed edges.

A folded target is any project constant that survives the name filter and has a declaration
range. That is every atom plus named inductive constructors such as `Color.red`. Constructors are
never atoms, so a folded name is not always a key in `data`. Only project targets are folded. An
external constant reached only through an auxiliary is not listed anywhere, because a single
`by omega` reaches about 50 `Lean.Omega.*` constants.

`type-dependencies` never grows, so type-driven spec selection is unaffected. One fallback reads
`dependencies`. It applies to a theorem that is tagged `@[primary_spec]` or marked in its
docstring, when the statement of the theorem names no spec target. A folded edge can add a second
spec target there, and then the theorem becomes the primary spec of no target.

Folding recovers edges, not nodes. It does not bear on `verification-status`, which the kernel walk
decides. It covers compiled-environment reachability only. Notation, macros, attributes and
elaboration-time instances leave no constant reference, so a zero in-degree is not a licence to
delete a declaration from the sources.

## Molecules (`probe-lean/viewify`)

`viewify` reads `extract` output. It keeps an atom when four conditions hold: the atom is not
hidden, it is neither lean- nor aeneas-generated (whatever `is-hidden` says), it is relevant, and
its `code-path` ends with `Funs.lean`. `data` is keyed by `<code-path>/<name_last>`. When two kept atoms share that key,
both use `<code-path>/<name>` instead, where `<name>` is the full name without `probe:`.

| Field | Type | Description |
|-------|------|-------------|
| `code-path` | string | The atom's `code-path` |
| `code-lines` | string or null | The atom's line range as `"start-end"` |
| `code-name` | string | The atom's code-name |
| `rust-path` | string | Always `""`. `rust-source` is not consulted. |
| `rust-lines` | object | Always `{ "lines-start": 0, "lines-end": 0 }` |
| `rust-name` | string | Always `""` |
| `spec-path` | string | The atom's own `code-path`, not its `primary-spec`'s |
| `spec-lines` | string or null | Always `null` |
| `spec-name` | string | The atom's own code-name, not its `primary-spec` |

The `rust-*` and `spec-*` fields are placeholders kept for the consumer's shape. Nothing in
`viewify` fills them from `rust-source` or `primary-spec`.
