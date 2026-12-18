import Lean

/-! The `externally_verified` tag, registered by the target under its own extension
name. Rule 2 reads its tag set from the olean entries. -/

open Lean

initialize externallyVerifiedAttr : TagAttribute ←
  registerTagAttribute `externally_verified "proof discharged outside Lean (fixture)"
