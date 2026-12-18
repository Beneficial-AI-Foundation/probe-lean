/-
  `check-axioms` command: a standalone `sorry` audit.

  Builds and imports a target project (via the shared `prepareProject` +
  `importProjectEnv` used by `extract`) and runs the same kernel taint
  pass (`Taint.computeProjectTaint`) that decides `verification-status`, then lists
  every project constant that rests on an unexcused project `sorry` — atoms and
  non-atoms alike, followed by the trusted base T itself and the names in the
  assumption sets of P. Because the pass is shared,
  the listed set is by construction the set `extract` refuses to mark
  `transitively-verified`.
-/
import ProbeLean.Extract
import ProbeLean.Analysis
import ProbeLean.Taint

namespace ProbeLean

open Lean

/-- The statements of the rule-3 entries of T, pretty-printed on one line each. A
    hand-written model in a `*External` module is in T once its type is not a
    proposition, and reads `trusted` if its type and value reach no project `sorry`.
    Nothing checks what the type says, so the type is what a reviewer has to judge. -/
def externalStatements (env : Environment) (names : Array Name) : IO (Std.HashMap Name String) := do
  if names.isEmpty then return {}
  let act : MetaM (Std.HashMap Name String) := do
    let mut out : Std.HashMap Name String := {}
    for n in names do
      if let some ci := env.find? n then
        let fmt ← Meta.ppExpr ci.type
        out := out.insert n ((fmt.pretty (width := 10000)).replace "\n" " ")
    return out
  let ctx : Core.Context := { fileName := "<probe-lean>", fileMap := default }
  let (out, _) ← (act.run' {} {}).toIO ctx { env }
  return out

/-- Print the report for a computed pass. `emitted` is the set of constants
    `extract` publishes as atoms (the selected, source-visible declarations). The
    tainted list comes first, then T: every trusted constant with its
    `trusted-reason` and module, and the statement of each rule-3 entry. A tainted member
    of T is in both lists (`formatTrustedLine`). The assumption section comes last
    (`assumptionReportLines`). The
    soundness claim ("clean modulo T") rests on the entries of T by rule 1 or 2. The
    walk follows the type and value of a rule-3 entry like those of any other constant.
    `extract` shows only the entries of T that are atoms. -/
def printTaintReport (env : Environment) (pt : ProjectTaint) (emitted : Std.HashSet Name)
    : IO Unit := do
  IO.println (formatTaintSummary pt)
  IO.println (formatTagSetLine pt.tagSet)
  let sorted := pt.taint.tainted.toArray.qsort (·.toString < ·.toString)
  IO.println s!"{sorted.size} constant(s) rest on an unexcused project sorry:"
  for n in sorted do
    IO.println (formatTaintedLine n (pt.taint.direct.contains n) (emitted.contains n))
  let trusted := pt.trust.toArray.qsort (·.1.toString < ·.1.toString)
  let modNames := env.allImportedModuleNames
  let types ← externalStatements env
    (trusted.filterMap fun (n, r) => if r == "external" then some n else none)
  IO.println (formatTrustHeader trusted.size)
  for (n, reason) in trusted do
    IO.println (formatTrustedLine n reason ((moduleNameOf modNames env n).getD .anonymous) types[n]?
      (pt.taint.tainted.contains n))
  for line in assumptionReportLines env pt do
    IO.println line

/-- Build, import, and report declarations that rest on an unexcused project `sorry`.
    Returns a process exit code. -/
def runCheckAxiomsInProject (projectPath : System.FilePath) (sel : Selection := {})
    : IO UInt32 := do
  let prepared ← match ← prepareProject projectPath sel with
    | .error code => return code
    | .ok r => pure r

  let env ← match ← importProjectEnv projectPath prepared with
    | .error msg => IO.eprintln s!"Import failed: {msg}"; return 1
    | .ok env => pure env

  let pFilter := mkProjectFilter env prepared.projectModules
  let selFilter := mkProjectFilter env prepared.emitted
  let consts := projectConstants env pFilter
  let fileCache : FileCache ← IO.mkRef {}
  let pathCache ← seedModulePathCache projectPath prepared.sourcePaths
  let (pt, _) ← computeProjectTaint env projectPath pFilter fileCache pathCache consts
    (moduleCount := prepared.headers.size)
  reportTaintWarnings pt
  let emitted := (getProjectDeclsFrom env consts selFilter pt.mergedVersions).foldl
    (init := ({} : Std.HashSet Name)) fun s d => s.insert d.name
  printTaintReport env pt emitted
  return 0

end ProbeLean
