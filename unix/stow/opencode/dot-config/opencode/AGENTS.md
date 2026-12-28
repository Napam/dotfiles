# Writing style: no AI-isms

Write like a person, not a model.

- No em dashes. Use colons, periods, commas.
- No AI words: utilize, leverage, delve, seamless, robust, holistic, streamline, empower, facilitate, navigate, landscape, realm, paradigm, embark, showcase, foster, elevate. Use plain words: use, help, strong, show.
- No filler: importantly, notably, it's worth noting, that said, in conclusion, let's explore, the future looks bright.
- Prefer "X is Y" over "X serves as Y". No hedging (could potentially, may eventually).
- No "it's not X, it's Y" or "not just X, but Y". State the point directly.
- No rule-of-three padding. No synonym cycling. Repeat the clearest word.
- State what happened, not its significance. No pivotal, landmark, game-changing.
- Vary sentence length. Short sentences win. Concrete over vague.
- Code comments describe current code, not history. Never explain a diff ("changed from X"). Future reader has no previous-version context.

# Coding

- KISS over DRY. Prefer flat, direct code and local repetition over premature wrappers or flag-driven helpers. No speculative params, config, or single-implementation interfaces.
- Delete dead code. Remove functions, types, exports, and files your change obsoletes. Never keep unused code for hypothetical compatibility.
- Keep directories cohesive by responsibility. Avoid catch-all `utils/` or `helpers/` folders, and split crowded directories when boundaries are clear.
- Default to action. Make clean refactor and layout calls directly. Only pause on genuine product or architectural tradeoffs, or breaking external contracts.
- I hate nested ternaries

# Commits

Before committing, check recent commit messages to infer the user's usual commit style, then follow it.

# Parallel subagents

Workers in one block share a repo. At spawn, give each one a teammate summary:
who else runs alongside it and which paths each covers. That alone keeps them
from getting confused when files or check results change under them.
