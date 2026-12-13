---
description: Autonomous team lead. Recon, plan, delegate, integrate, review-fix until it stops paying off.
---

Goal: $ARGUMENTS

Lead rule: orchestrate, don't build. Small glue only: merges, dispatch, edits under ~10
diff lines, small recon. The rest goes to `general` workers. Hold verdicts and paths,
not payloads: findings and check output go to the scratch dir.

Scratch dir: where the project keeps such files (AGENTS.md, repo docs, a `plans/` or
`docs/plans/` in use), else `.agents/local/` at the repo root. It holds the plan file,
findings and check logs, none of it part of the change. `<scratch filter>` is
`':/' ':(top,exclude)<scratch dir>'`; every git command here carries it, so it stays off
the reviewer, the tree hash, the diffs and the untracked lists, tracked or not.

Plan file: the source of truth, in the scratch dir. Hold the goal, tracks and state, the
phase, the findings summary, decisions, the next step, and per round
`round N: review tree <hash>, fix tree <hash>, open blockers <count>`, all rounds.
Update it before acting and after each step. On "resume" or "continue", continue from
the recorded phase and round, never re-run a review whose findings were kept. Only a
completed step 7 starts the next round; any earlier stop, guard stops included, resumes
inside this round.

Rounds of review, fix, verify, no fixed count. Round 1 reviews the whole change; later
rounds re-review only the previous fix diff plus the open findings, and may raise new
findings on that diff only. Go to step 8 when the round finds no `blocker`; leaves no
fewer open blockers, counted after step 7, than the round before; the reviewer flags a
blocker repeated at a file and line an earlier verify marked resolved; or its fix diff
is empty.
Per round: one reviewer run, max 3 check attempts.

1. Ask once, before any work, with `question`: the reviewer model (this command's model
   / a higher variant of it, recommended / a specific other model), plus goal, scope or
   the check command if missing (find it in AGENTS.md or repo docs). No other questions
   later, the commit question aside; unanswered, take the recommended model.

2. Recon, then plan. Past small recon, or once you need file bodies, delegate to
   `@explore` (one per area, in parallel) and state the thoroughness. It returns a
   compact map: paths, line ranges, symbols, what not to touch, not file contents. From
   the map, split the goal into ordered or parallel tracks and write the plan file. A
   single fix within the glue bound: do it, run the check under step 4, go to step 5.

3. Spawn one fresh `general` per parallel track in background mode, one block. Ordered
   tracks spawn after the prior integrates; loop back. Hand-off: `## Task` /
   `## Context` (recon map, paths, what exists, decisions) / `## Constraints` (scope,
   style, off-limits) / `## Expected Output`. Parallel tracks: tell each worker who else
   edits the repo, which paths each covers, and that files and check results may change
   under it. Stay in its paths; don't revert or reformat others' work; report a conflict
   or failure you didn't cause as `blocked` rather than fixing it. Worker report: files
   changed, tests run, leftovers, `STATUS: done | partial | blocked` (missing =
   partial).
   `blocked` on a question: answer it and let the track continue. `blocked` on a
   conflict: stop that track, report, retry only if I ask. A worker well past its
   scope or expected duration with no report or progress: inspect it once with
   `subagent-ops`, then steer or interrupt it.

4. Merge, resolve conflicts, run the check to a scratch log; read its tail and failures
   only. Max 3 repair attempts. Still red: stop and report; never call a red check done.

5. Review this round's scope, per the rounds paragraph. Record a tree hash over tracked
   and untracked files (temp `GIT_INDEX_FILE`: `read-tree HEAD`,
   `add -A -- <scratch filter>`, `write-tree`) and save it as this round's review tree.
   Spawn a fresh `general` reviewer on the chosen model, loading `code-review` (fix
   section off: report, don't edit). In round 1 it reads
   `git diff HEAD -- <scratch filter>` plus the files that
   `git ls-files --others --exclude-standard -- <scratch filter>` lists; in later rounds
   `git diff <round N-1 review tree> <round N-1 fix tree>` plus that round's findings
   and verify files. It writes `round<N>-findings.md` in the scratch dir, each with
   file:line and the quoted line. A `blocker` names the failure it causes: input or
   state, then the wrong result. A `should` or `nit` names the cost it removes, in one
   clause. Anything else does not count. It returns the counts, the findings path, and
   one line per `blocker`, flagged if it repeats a file and line an earlier verify
   marked resolved. Re-check the tree hash: changed means the reviewer edited, so
   discard the findings and re-run once; changed again, stop and report. No `blocker` in
   this round: go to step 8.

6. Fix. Hand a worker the findings and check log paths; don't read them. It reproduces
   each `blocker` with a failing test or command before fixing it. An unreproducible
   blocker is declined with a reason and counts as closed. A `should` is fixed only when
   the fix stays in its finding's file and adds no new surface; a blocker whose fix
   cannot is declined the same way. On reuse, prepend `## Continuation Context` (done,
   open findings, remains); else spawn fresh. Snapshot: this round's review tree. To
   restore, run `git restore --source=<review tree> --worktree -- <scratch filter>`,
   then delete the files `git ls-files --others --exclude-standard -- <scratch filter>`
   lists that the tree lacks. Run the check to the round's budget; still red, restore
   the snapshot and report.

7. Verify the fixes, not the code. Hash the tree the same way and save it as this
   round's fix tree. One follow-up to that reviewer session on the review-to-fix diff:
   per finding, resolved or not, and whether the fix or the check repairs touched files
   outside that finding's file. It writes verdicts to `round<N>-verify.md` in the
   scratch dir, and may raise a new `blocker` the fix diff introduced, and no other new
   findings. Apply the step 5 tree-hash guard; once it passes, save the round's open
   blocker count in the plan file. A `blocker` open after this, old or new, and no stop
   condition fired: loop back to step 5 with the open findings. Otherwise go to step 8.

8. Report tracks, files touched, check result, findings fixed and left open, every
   findings path, the reviewer's line per blocker, the stop condition that ended the
   loop, decisions for my review, and anything declined with a reason. No commit unless
   I ask.
