---
name: code-review
description: >
  Review, clean up, and fix code against prioritized lenses: approach, simplicity (KISS/YAGNI),
  semantics (naming, patterns, magic constants, layout), reliability, correctness, and
  docs/comments. Must use when the user asks to review code, a diff, or a PR; "what could be
  improved"; "does this look good"; "critique"; "audit"; "clean this up"; "simplify"; "refactor";
  or "check your work". Contains user preferences for code quality, so USE THIS SKILL for any
  review, cleanup, or quality pass.
---

Review the given code or diff through six lenses, top-down. Question the approach before the
details. Fixing a naming nit on a design you would kill is wasted work.

Every finding needs evidence (`file:line`, `file:L1-L2`, or `file`/`dir/` for module-level or
missing-file issues) and a concrete consequence. Skip any lens with nothing to say. If the code
is genuinely fine, say so. Do not manufacture nits. Focus on the target code or diff, and
proactively clean up untouched surrounding code when warranted (dead code left behind, shared
invariants drifting, broken callers, overcrowded directories).

## 0. Context and approach (`approach`)

Read the intent before judging: what this code does, who calls it, and how adjacent code is
organized (directory layout, tests, docs, neighboring files). Starting cold at "is it simple?"
misses the real problem.

Ask design-level YAGNI here: does this function or module need to exist, does it duplicate an
existing system, or does it solve a problem nobody has?

**Act top-down:** If the approach is clearly wrong and a simpler design fits the codebase,
rework it directly. Pause and ask only when the fix involves a real product or architectural
tradeoff (multiple valid directions) or breaks an external contract.

## 1. Simple: KISS, YAGNI (`simple`)

- Fight complexity creep. Look for fewer moving parts, flatter control flow, and less indirection.
- Cut dead or speculative code: unused functions, types, exports, helpers, files, dead branches,
  and params, config, or fields with no real caller. YAGNI says delete it until needed.
- Every abstraction must earn its complexity over inlining. A wrapper or single-implementation
  interface that saves a few lines is a net loss.
- KISS beats DRY. Some repetition is fine when it keeps code local and obvious. Flag duplication
  only when extracting a helper or shared constant reduces net complexity (such as shared
  invariants that would drift). Never merge callers by adding flags.

## 2. Semantics: does the code say what it means (`semantics`)

- Names are truthful and specific. Rename vague or misleading ones (`x`, `tmp`, `data`, `handle*`).
- Match the patterns and systems the codebase already has (error handling, logging, config, utils)
  instead of inventing a parallel one.
- Move magic literals (numbers, strings, URLs, thresholds) into named variables or shared
  constants. A bare literal hides intent.
- Co-location: keep related functions, types, tests, and components together in places that match
  project conventions.
- Directory boundaries: keep directories cohesive around a clear responsibility. Flag catch-all
  dumping grounds (`utils/`, `helpers/`, `common/`) and crowded folders mixing unrelated concerns
  that should split by domain. Avoid premature nesting, boilerplate layer folders, or one-file
  subdirectories when a flat layout is still clear.

## 3. Reliability: survives the real world (`reliability`)

- Error paths: failures are detected, handled, and surfaced instead of swallowed.
- Edge cases: empty input, boundary values, overflow, duplicates, invalid config, unexpected types.
- Resource cleanup (files, sockets, transactions, subscriptions) runs on every path, including errors.
- Failure isolation: one bad input cannot corrupt shared state or take down the whole call.
- Security-sensitive patterns only: secrets logged or committed, injection, auth or authorization
  gaps. Skip hypothetical vulnerabilities.
- Performance only for clear algorithmic red flags (N+1 queries, quadratic loops). Never praise
  premature optimization.

## 4. Correct: does it actually work (`correct`)

- Off-by-one errors, wrong operators (`<` vs `<=`), reversed conditions, unhandled states.
- Concurrency: races, mutable shared state, non-atomic read-modify-write.
- Return values and behavior match what callers expect.
- Side effects hiding inside functions that look pure.
- New behavior has test coverage if the project has tests, especially edge cases this review found.
- Bugfixes address the root cause instead of the symptom.

## 5. Documentation and comments (`docs`)

- Docs describing this code's interface or behavior (module headers, API docs, ADRs) match the
  code. Skip prose-style critique of READMEs.
- Comments match what the code does. A wrong comment is worse than none. Fix it or delete it.
- Comments explain why, stay concise, and describe current code rather than history or diffs.
  Skip restating the obvious.
- Write comments to survive edits: state the invariant or intent. Leave out variable names and
  step-by-step narration.

## Fixing

Fix by default. Apply all defensible findings yourself unless the user explicitly asks for
review-only. Clean up dead code, simplify bloat, split overcrowded directories when the
boundaries are clear, and write appropriate tests for bugfixes or missing coverage under `correct`.

- Leave a finding unedited only when it requires a product or architectural decision, or breaks
  an external contract.
- After editing, re-read each changed hunk and verify the fix kept unrelated behavior intact.
- Run the project's test or lint command if one exists.
- Do not commit unless asked.

## Reporting

Format per finding:

```
[blocker] reliability · path/to/file.go:42 · drops the error then returns nil
```

- **Severity** (`blocker` | `should` | `nit`) sets priority.
- **Lens** (`approach` | `simple` | `semantics` | `reliability` | `correct` | `docs`) names the
  problem area.
- **Order:** Sort by severity (`blocker` → `should` → `nit`), with `approach` and `simple` first
  within the same severity.
- **Standard of proof:** A `blocker` names the failure it causes: the input or state, then the
  wrong output or crash (or, for `approach`, why the design fails). A `should` or `nit` names the
  cost it removes in one clause. No concrete consequence, no finding. Act on or report only
  findings you would defend.
- **When fixes were applied (default):** Report concisely. Give a one-line tagged list of fixes
  applied, any open judgment calls with a recommendation, and the test or lint result.
- **When review-only was requested:** Report the tagged findings with a concrete fix for each. If
  an `approach` blocker exists, report only that and stop.
