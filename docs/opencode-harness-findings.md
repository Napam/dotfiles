# OpenCode harness findings

Date: 2026-12-21

Scope: read-only research on the OpenCode harness under
`unix/stow/opencode/dot-config/opencode/`. No changes were made during
research. This file is the only file added for this write-up.

Status: research only, no config changes made.

## What is strong

- Lead orchestration and ownership: `agents/lead.md` holds one owner for
  goal, decisions, dependencies and verification. It assigns file owners,
  pauses conflicting edits, and requires brief worker reports with changes,
  check results, evidence pointers and blockers.
- Fresh-reviewer loops: `commands/review-implement-loop.md` and
  `agents/lead.md` ask for a fresh reviewer each round so prior feedback
  does not anchor the next review.
- Code-review evidence standard: `skills/code-review/` asks for findings
  with location, consequence and a suggested fix, and closes blockers only
  with evidence of a fix or disproof.
- Stall handling: `skills/subagent-ops/` covers checking, redirecting and
  interrupting in-flight subagents instead of waiting blind.
- Layered memory: root `AGENTS.md`, the OpenCode `AGENTS.md`, and per-agent
  and per-skill files split general rules from task-specific rules. Rules
  stay short at the top level and expand only where a task needs them.

## Gaps

Findings below merge two independent reviews of the same config (mine, and
Astra's). Where they disagreed on mechanism or severity, that is recorded
under Corrections.

### 1. Permissions rely on defaults (P1)

File: `unix/stow/opencode/dot-config/opencode/opencode.jsonc`

- Lines 11-12 deny `read` on `**/.env` and `**/.env.*`.
- Lines 13-28 allow `external_directory` for `/tmp/**` and a long list of
  home-directory paths (`~/.agents/**`, four `~/.cache/<tool>/**` subpaths,
  `~/.cargo/**`,
  `~/.claude/**`, `~/.config/**`, `~/.go/**`, `~/.gradle/**`, `~/.local/**`,
  `~/.m2/**`, `~/.nuget/**`, `~/.pub-cache/**`, `~/.terraform.d/**`).
- Line 6 says these are exceptions to V2's built-in allow base, evaluated
  in order, last match wins.

Problems:

- The explicit `external_directory` allows are redundant. V2 allows
  external directories by default, so a path not listed is allowed anyway.
  The list looks like a lock-down but does not lock anything down.
- Fix direction: Astra recommended ask-first; owner declined in favor of
  deny-only. Keep external directories default-allowed and add explicit
  deny rules only for sensitive paths (for example the credentials file in
  the config dir, ssh keys, and root `.env`/`.env.*` if a hard deny is
  wanted). Measure unexpected allows on those sensitive paths (target
  zero) without adding ask prompts.
- Root `.env` nuance: `**/.env` needs a slash in the match, so a `.env`
  file at the resource root does not match the deny and falls through to
  the built-in ask. That is safe by accident, not by the stated rule. Add
  an explicit root-level pattern if deny-always is the intent.
- Secret files beyond `.env` are not covered. The same config directory
  holds `unix/stow/opencode/dot-config/opencode/service.json`, and no deny
  covers it or similar credential files. Denies cover `.env` names only.
  (Paths only here; no file contents were read for this finding.)

### 2. No caps on cost or rounds

- `opencode.jsonc` line 41: only `min` has a step cap (`steps: 8`,
  lines 39-48). No other agent has `steps`, a turn cap, or a budget cap.
- Review loops in `commands/review-implement-loop.md`,
  `commands/review-implement-browser-test-loop.md` and `commands/review.md`
  stop only when the reviewer finds no improvements. There is no round cap
  and no "stop after N rounds and report" rule.
- A reviewer that always finds one more nit can loop until context or
  budget runs out. Add a round cap and a spend or step cap per agent.

### 3. No evals for the harness itself

- `tests/` covers only the Meridian plugin (`tests/meridian-scrub.test.mjs`).
  Nothing tests agents, commands, skills or permissions.
- A config change (a new deny, a prompt edit, a model swap) has no
  repeatable check that behaviour improved or held steady.
- Recommendation: a small repeatable task set. Fixed prompts, fixed repo
  fixture, recorded pass/fail and cost per run. Not an eval platform:
  a folder of cases and a script that runs them.

### 4. Duplicated review prompts and fragile agent specs

- The same six review questions appear in three command files:
  `commands/review.md`, `commands/review-implement-loop.md` and
  `commands/review-implement-browser-test-loop.md`. Edits to the question
  list must be made three times and will drift.
- The browser variant differs in one dangerous way: its browser tester is
  told to implement fixes on the fly (step 3 of
  `review-implement-browser-test-loop.md`), while the other loops keep the
  reviewer read-only. The word "reviewer" covers two different roles.
- Agent selection uses positional placeholders: reviewer is `$1`,
  implementor is `$2` (last two lines of each loop file). In OpenCode
  commands the last placeholder consumes the remaining arguments, so a
  task description appended after the agent names lands in `$2`. The
  command breaks or misroutes unless the caller knows the rule.
- Fix direction: one shared review prompt, named arguments or a fixed
  agent per role, and a separate name for the browser tester that may edit.

### 5. No dedicated read-only reviewer agent (Astra)

- Loops ask a general subagent to review and say "no writing", but the
  general agent still has write tools. The read-only behaviour is prompt
  wording, not a permission deny.
- `skills/code-review/` is a skill, and skill guidance defaults to fixing
  findings. A reviewer loaded with it can drift from report-only to
  fix-it mode.
- Adopted recommendation (Astra): a dedicated reviewer agent with write
  and edit denied in its permission block. Enforcement should not depend
  on the prompt holding.

### 6. The `min` agent prompt is stale and `min` is not offline

File: `unix/stow/opencode/dot-config/opencode/agents/min.md`

- Lines 23-26 list old tool signatures: `read`/`edit`/`write` called with
  `filePath`, and `bash` with a command string. Current tool names and
  arguments differ (`shell`, path/content fields). A small local model
  follows the prompt literally, so stale signatures waste its 8 steps.
- Line 30 ("no text output before or after") and line 33 ("Do not explain.
  Just call the tool.") fight the harness step-limit summary: at the step
  cap the model still owes a final summary, and the prompt forbids it.
- `min` is not offline. `opencode.jsonc` lines 42-47 deny only `subagent`,
  `webfetch`, `todowrite` and `question`. `shell`, `websearch` and the
  `browse` MCP server (lines 78-86) remain available, so a "local only"
  agent can still reach the network and run commands.

### 7. Supply chain: unpinned code runs at startup

- `unix/stow/opencode/dot-config/opencode/cli.json` line 137:
  `"opencode-vim@latest"` in `plugins`. Latest means whatever is current
  on install day, with no version record in the repo.
- `opencode.jsonc` lines 84-86: the browse MCP server sets
  `OPENCODE_BROWSER_RUNTIME` to `auto-update`. The browser runtime
  updates itself outside the repo's change history.
- `unix/stow/opencode/dot-config/opencode/package-lock.json` is tracked
  in git even though that directory's `.gitignore` lists
  `package-lock.json` (along with `node_modules`, `bun.lock` and
  `service.json`). Tracked-but-ignored means the ignore rule gives no
  protection and diffs will fight it. Pick one: untrack and ignore, or
  track on purpose and drop the ignore line.

### 8. Context bloat

- `skills/avoid-ai-writing/SKILL.md` is 384 lines. Its core rules repeat
  the writing-style section in
  `unix/stow/opencode/dot-config/opencode/AGENTS.md` (line 1).
- Every loaded line costs attention on every task, including tasks that
  never trigger the skill's edge cases. Trim to the parts not already in
  `AGENTS.md`, or point at those files instead of restating them.

### 9. Observability is unused

Available and not used anywhere in this config:

- `opencode stats` for usage by model and agent.
- Sanitized session export for sharing a failure without secrets.
- OpenTelemetry export for traces across subagents.

Without measurement there is no way to tell if a prompt or model change
helped. Useful first measures: cost per successful task, steps per task,
review rounds per task, and how often `min` hits its 8-step cap.

### 10. Smaller items

- Lead model unpinned: `opencode.jsonc` lines 31-49 define models for
  `low`, `med`, `deep`, `build` and `min`, but `lead` has no entry. Lead
  runs on whatever the default resolves to, so a default change silently
  changes the orchestrator.
- No `formatter: true`: nothing runs formatters after edits, so format
  drift depends on each worker remembering.
- Checkpoint path has no gitignore backing: `agents/lead.md` line 60 puts
  long-task checkpoints in `.agents/local/`. No `.gitignore` rule covers
  `.agents/local/`, so a checkpoint can be committed by accident.
- No per-project template: new projects get no starter `AGENTS.md`,
  permission baseline or command set. Each project re-derives them.
- No `lsp` config present; a V1-style `lsp` block added later would be inert under the V2 schema (`cli.json:2`).

## Corrections

Astra's framing governs where the two reviews disagreed. The explicit
`external_directory` allows are redundant under the V2 default; Astra
recommended ask-first, owner declined in favor of deny-only (see Decisions
applied). Severity is P1 (the initial synthesis
used P0; no P0 incident is established and there is no evidence a secret
was actually read).

## Explicitly skipped (Astra)

Recommendations considered and rejected as overkill for this repo:

- No extra planner agent. Lead already plans; another layer adds handoff
  loss.
- No mandatory reviewer on every task. Review stays opt-in via lead and
  the loop commands.
- No worktree per worker. One shared checkout with file owners works at
  this scale.
- No large handbook. Layered `AGENTS.md` files already carry the rules;
  a manual would rot.
- No elaborate eval platform. A small task set and pass/fail counts give
  the signal; a platform is upkeep without a team to run it.

## Priority order

Merged order from both reviews:

1. Deny-only `external_directory` policy in `opencode.jsonc`: keep external
   directories default-allowed (Astra recommended ask-first; owner declined
   in favor of deny-only) and add explicit deny rules only for sensitive
   paths (for example the credentials file in the config dir, ssh keys, and
   root `.env`/`.env.*` if a hard deny is wanted). Measure unexpected
   allows on those sensitive paths (target zero) without adding ask prompts.
2. Dedicated read-only reviewer agent with write tools denied, plus loop
   caps and stop rules: max review rounds, and stop-and-report when the
   cap is hit.
3. Pin `opencode-vim` to an exact version in `cli.json` and pin or
   disable browse MCP auto-update in `opencode.jsonc`.
4. Fix the `min` prompt: current tool names and arguments, allow a final
   summary at the step limit, and close the offline holes (`shell`,
   `websearch`, browse) or rename the agent so "offline" is not implied.
5. Small eval task set for agents and commands, run by hand or script:
   pass/fail, steps and cost per case.

After those: context hygiene (trim `avoid-ai-writing`, deduplicate the
three review prompts) and observability (`opencode stats`, sanitized
export, OTEL) so later changes have numbers behind them.

## Decisions applied

Per owner ruling relayed by Lead, Astra's framing governs disagreements:

- Severity: P1, no P0 incident established.
- A dedicated read-only reviewer agent (write/edit denied) is the adopted
  recommendation in gap 5 and priority 2, not an open question.
- Eval scope: small repeatable task set only; no eval platform.
- 2026-12-21: owner does not want more ask-first rules. This overrides
  Astra's priority-1 ask-first `external_directory` recommendation.
  Rationale, as stated by owner: the owner generally does not want any
  more ask-first prompts. Adopted fix is deny-only for sensitive paths
  (see priority 1).

## Sources

OpenCode docs (as cited in research):

- https://opencode.ai/docs/agents
- https://opencode.ai/docs/permissions
- https://opencode.ai/docs/policies
- https://opencode.ai/docs/commands
- https://opencode.ai/docs/skills
- https://opencode.ai/docs/instructions
- https://opencode.ai/docs/config
- https://opencode.ai/docs/formatters
- https://opencode.ai/docs/cli/commands
- https://opencode.ai/docs/migrate-v1

Anthropic:

- Effective context engineering for AI agents:
  https://www.anthropic.com/research/effective-context-engineering-for-ai-agents
- Building effective agents:
  https://www.anthropic.com/research/building-effective-agents
- Demystifying evals for AI agents:
  https://www.anthropic.com/research/demystifying-evals-for-ai-agents
- How we built our multi-agent research system:
  https://www.anthropic.com/research/multi-agent-research-system
- Best practices for Claude Code:
  https://www.anthropic.com/research/claude-code-best-practices
  (current version: https://code.claude.com/docs/en/best-practices)

OpenAI:

- A practical guide to building AI agents:
  https://openai.com/business/guides-and-resources/a-practical-guide-to-building-ai-agents/
- Harness engineering:
  https://openai.com/index/harness-engineering/
