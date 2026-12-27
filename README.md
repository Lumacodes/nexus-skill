<div align="center">

# nexus-skill

**Persistent, file-isolated memory for AI coding agents.**  
*Antigravity · Claude Code · Codex · OpenCode · Cursor*

![Skill](https://img.shields.io/badge/format-SKILL.md-2aa198?style=flat-square)
![Tests](https://img.shields.io/badge/tests-7%2F7%20passing-859900?style=flat-square)
![Token Reduction](https://img.shields.io/badge/context-99.1%25%20smaller-268bd2?style=flat-square)
![License](https://img.shields.io/badge/license-MIT-586e75?style=flat-square)

[How it works](#how-it-works) · [Benchmarks](#benchmarks) · [Isolation](#isolation) · [Install](#install) · [Verify](#verify)

</div>

---

Coding agents fail at context in three predictable ways:

| Problem | What actually happens | How NEXUS fixes it |
| --- | --- | --- |
| **New session tomorrow** | Context starts empty—so the agent burns tokens re-scanning directories and re-reading files | Loads a 40-line project index + cached file notes (`42.33 ms`, `0` LLM scan tokens) |
| **Switching files in a long chat** | Old symbols stay in the prompt—bloating token count and bleeding into unrelated files | Isolates prompts strictly to the active file + 1-hop imports (`SHA-256` verified) |
| **Re-analyzing after a small edit** | Editing 1 line in a 400-line file forces the agent to re-read the entire file | Extracts only the changed `git diff` hunk (`~178` vs `~1,948` tokens, **90.9% fewer**) |

---

## How it works

```mermaid
flowchart LR
    A["Prompt / New Session"] --> B["SENTINEL: Verify Repo ID"]
    B --> C["REFLEX: Load Index + Checkpoint"]
    C --> D{"SHA-256 Match?"}
    D -- "Yes (unchanged)" --> E["Reuse Cached Note (0 tokens)"]
    D -- "No (modified)" --> F["JANUS: Refresh Active File"]
    F --> G["Flag 1-Hop Dependents Only if Exports Changed"]
    E --> H["PRISM: Inject Minimal Working Set (~210 tokens)"]
    G --> H
```

1. **Identify**: Hash the canonical workspace root and git remote so two folders with the same name never share memory.
2. **Validate**: Compare each relevant file's `SHA-256` hash against its cached note. Unchanged files skip re-reading.
3. **Scope**: Inject only the project index, last checkpoint, active file note, and direct 1-hop dependencies.

---

## Benchmarks

Measured locally in headless Neovim (`0.12.6`, macOS `x86_64`) against a 20-file Python project (`2,280` lines, `91,640` bytes: `auth.py -> session.py -> db.py` plus `17` independent route files):

```mermaid
xychart-beta
    title "Prompt context size on warm open (estimated tokens)"
    x-axis ["Full repo baseline", "NEXUS 4-file suite", "NEXUS 20-file repo"]
    y-axis "Tokens" 0 --> 24000
    bar [22910, 245, 210]
```

| Metric | Baseline (raw files) | NEXUS | Result |
| --- | --- | --- | --- |
| Warm start on `auth.py` (20-file repo) | `~22,910` tokens | `~210` tokens | **99.1% fewer (`109x` smaller)** |
| Re-analyze 400-line file after 1-line edit | `~1,948` tokens (full reread) | `~178` tokens (`changed_hunk` diff) | **90.9% fewer** |
| Built-in 4-file suite (`Tests A–G`) | `~5,598` tokens | `~241` cached / `~245` prompt | **95.6% fewer** |
| Warm retrieval time | — | `42.33 ms` | Local lookup + `SHA-256` check |
| Cold 20-file index | — | `1,230.18 ms` | `0` LLM tokens |
| Export change in `session.py` | Re-scan or guess | `auth.py` marked stale; `17` routes stay `VALID` | **0 false invalidations** |

> Token estimates use `chars / 4` against actual raw source bytes vs. the exact `prompt_block` string NEXUS generates.

---

## Isolation

```mermaid
flowchart TD
    S["session.py (export added)"] -->|"direct importer"| A["auth.py -> NEEDS_VALIDATION"]
    S -.->|"unrelated module"| R["route_1.py .. route_17.py -> VALID (untouched)"]
```

<details>
<summary><strong>Storage layout &amp; 4 memory tiers (stored outside git)</strong></summary>

Every repository gets an independent directory keyed by `sha256(realpath + git remote)`:

```text
~/.local/share/nvim/nexus/
├── app-53925ffd4fc2/           # ~/work/org1/app
│   ├── index.md                # Tier 1: <= 40 lines (languages, dirs, commands)
│   ├── files/*.json            # Tier 2: SHA-256 hash, exports, 1-hop deps
│   ├── decisions.md            # Tier 3: architectural notes (optional)
│   ├── continuity.md           # Tier 4: <= 30 lines (task, modified, next step)
│   ├── graph.json              # Forward & reverse dependency edges
│   └── metrics.json            # Baseline vs. NEXUS token accounting
└── app-e3a0b28c1254/           # ~/work/org2/app (same folder name, separate store)
```

| Subsystem | Responsibility |
| --- | --- |
| **SENTINEL** | Canonical project identity and workspace boundary checks |
| **HIPPOCAMPUS** | 4-tier persistent store outside your repo's git working tree |
| **JANUS** | `SHA-256` validation and static import/export parsing (Lua, Python, JS/TS, Rust, Go) |
| **CORTEX / PRISM** | Active-file + 1-hop dependency working-set assembly and token accounting |
| **ECHO** | Compact session checkpoints instead of replaying full chat logs |

</details>

---

## Install

### Agent Skill (`SKILL.md`)

```sh
git clone https://github.com/Lumacodes/nexus-skill.git
cd nexus-skill
./install.sh --skill
```

Installs [skills/nexus/SKILL.md](./skills/nexus/SKILL.md) into detected agent skill directories (`~/.gemini/config/skills`, `~/.claude/skills`, `~/.agents/skills`).

<details>
<summary><strong>Optional: Neovim automation engine (&gt;= 0.10)</strong></summary>

Install both the skill and the Lua automation engine (`BufWritePost` hashing, `:Nexus` inspector, and `Tests A–G`):

```sh
./install.sh --all
```

Add to `init.lua`:

```lua
require("nexus").setup()

-- Optional: pass verified context into CodeCompanion or any AI prompt hook
local bundle = require("nexus").get_prompt_bundle()
-- bundle.prompt_block
```

Commands: `:Nexus` (inspector), `:Nexus sync` (refresh index + active file), `:Nexus checkpoint` (save task state), `:Nexus test` (run `Tests A–G`).

</details>

---

## Verify

Run the 7-test suite (`Tests A–G`) directly from your terminal—no Neovim config changes required:

```sh
nvim --headless -u NONE -c 'set rtp+=./nvim' -c 'lua local ok=require("nexus.tests").run(); if not ok then os.exit(1) end' -c 'qa!'
```

Observed run: `7 / 7` passing in `722.7 ms` (persistence, unchanged hash reuse, targeted refresh, selective invalidation, same-name repo isolation, checkpoint recovery, token efficiency).

---

<div align="center">

MIT · [LICENSE](./LICENSE) · Built by [.subha](https://github.com/Lumacodes)

</div>
