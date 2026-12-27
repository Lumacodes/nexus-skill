# nexus-skill

**Persistent, file-isolated memory for AI coding agents** (Antigravity, Claude Code, Codex, OpenCode, Cursor).

Instead of your agent re-scanning your repo every morning—or leaking context from `login.py` when you switch to `billing.py`—**nexus-skill** gives any `SKILL.md`-compatible agent a local, hash-verified working set outside your git tree.

> Built primarily as an **Agent Skill** (`skills/nexus/SKILL.md`), with an optional **Neovim reference engine** (`nvim/lua/nexus`) that automates SHA-256 caching, dependency graphs, and live prompt injection.

---

## How it works at a glance

```mermaid
flowchart LR
    A["New session / prompt"] --> B["SENTINEL: verify repo ID"]
    B --> C["REFLEX: load 40-line index + checkpoint"]
    C --> D{"SHA-256 match?"}
    D -- "Unchanged" --> E["Reuse cached file note (0 tokens)"]
    D -- "Changed" --> F["JANUS: refresh only changed file"]
    F --> G["Mark 1-hop dependents stale only if exports changed"]
    E --> H["PRISM: inject active file + 1-hop deps (~210 tokens)"]
    G --> H
```

## Token usage: Without NEXUS vs. With NEXUS

Measured on a 20-file Python project (`2,280` lines, `91,640` bytes):

```mermaid
xychart-beta
    title "Prompt context size on warm session (estimated tokens)"
    x-axis ["Full repo read (baseline)", "NEXUS 4-file suite", "NEXUS 20-file working set"]
    y-axis "Tokens" 0 --> 24000
    bar [22910, 245, 210]
```

| Scenario | Without NEXUS | With NEXUS | Reduction |
| --- | --- | --- | --- |
| Warm start on `auth.py` (20-file repo) | `~22,910` tokens | `~210` tokens | **99.1% fewer (`109x` smaller)** |
| Built-in 4-file suite (`Tests A–G`) | `~5,598` tokens | `~241` cached / `~245` prompt | **95.6% fewer** |
| Warm retrieval latency | — | `42.33 ms` | Local SHA-256 + JSON lookup |
| Cold index (20 files) | — | `1,230.18 ms` | `0` LLM tokens |

*Token estimates use `chars / 4` against raw source bytes vs. the exact `prompt_block` output.*

---

## Selective invalidation & zero cross-file bleed

When you change an exported function in `session.py`, NEXUS marks **only** its direct importer (`auth.py`) as needing re-validation. Unrelated files never enter the prompt or get invalidated:

```mermaid
flowchart TD
    S["session.py (export changed)"] -->|"direct importer"| A["auth.py -> marked NEEDS_VALIDATION"]
    S -.->|"no dependency edge"| R1["route_1.py .. route_17.py -> stay VALID (0 rescans)"]
```

And every project gets its own isolated namespace keyed by `sha256(realpath + git remote)`:

```text
~/.local/share/nvim/nexus/
├── app-53925ffd4fc2/           # ~/work/org1/app
│   ├── index.md                # Tier 1: <= 40 lines (stack, dirs, commands)
│   ├── continuity.md           # Tier 4: <= 30 lines (task, modified, next step)
│   ├── graph.json              # 1-hop import/export edges
│   ├── metrics.json            # Baseline vs. NEXUS token ledger
│   └── files/*.json            # Tier 2: SHA-256 hash + exports per file
└── app-e3a0b28c1254/           # ~/work/org2/app (same folder name, completely isolated)
```

---

## Architecture

| Component | Purpose |
| --- | --- |
| **SENTINEL** | Verifies canonical repo root + git remote so same-named folders never collide |
| **HIPPOCAMPUS** | Maintains 4 compact memory tiers outside your project's git working tree |
| **JANUS** | Computes `SHA-256` hashes and extracts imports/exports statically (Lua, Python, JS/TS, Rust, Go) |
| **CORTEX / PRISM** | Builds the minimal active-file + 1-hop working set and tracks token savings |
| **ECHO** | Saves short session checkpoints (`continuity.md`) instead of replaying chat history |

---

## Install

### For AI Coding Agents (Antigravity, Claude Code, Codex, OpenCode)

```sh
git clone https://github.com/Lumacodes/nexus-skill.git
cd nexus-skill
./install.sh --skill
```

This installs [skills/nexus/SKILL.md](./skills/nexus/SKILL.md) into detected agent skill folders (`~/.gemini/config/skills`, `~/.claude/skills`, `~/.agents/skills`).

### Optional: Neovim Automation Engine

If you use Neovim (`>= 0.10`), install both the skill and the Lua automation engine (`BufWritePost` hashing, `:Nexus` inspector, and `Tests A–G`):

```sh
./install.sh --all
```

Enable in `init.lua`:

```lua
require("nexus").setup()

-- Optional: pass verified context into CodeCompanion or any AI prompt hook
local bundle = require("nexus").get_prompt_bundle()
-- bundle.prompt_block
```

Commands: `:Nexus` (inspector), `:Nexus sync` (refresh index + active file), `:Nexus checkpoint` (save task state), `:Nexus test` (run Tests A–G).

---

## Verify

Run the 7-test suite (`Tests A–G`: persistence, unchanged reuse, targeted refresh, selective invalidation, project isolation, checkpoint recovery, token efficiency) directly from your terminal:

```sh
nvim --headless -u NONE -c 'set rtp+=./nvim' -c 'lua local ok=require("nexus.tests").run(); if not ok then os.exit(1) end' -c 'qa!'
```

Observed run: `7 / 7` passing in `722.7 ms`.

## License

MIT — [LICENSE](./LICENSE)
