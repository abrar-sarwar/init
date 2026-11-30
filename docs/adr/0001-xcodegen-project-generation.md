# ADR 0001: Generate the Xcode project with XcodeGen

**Status:** Accepted · 2026-11-29

## Context
`.xcodeproj` files are merge-hostile and encourage drift between configurations. The brief
specifies XcodeGen.

## Decision
`project.yml` is the source of truth; `InIt.xcodeproj` is gitignored and regenerated with
`make generate`. Four configurations (Debug/Release × Development/Production) map to two xcconfig
files; two shared schemes are generated.

## Consequences
- Contributors must run `make generate` after cloning or changing `project.yml`.
- Build settings are reviewable as text; secrets stay in gitignored xcconfig includes.
