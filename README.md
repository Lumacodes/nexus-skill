# nexus-skill

Stop your coding agent from re-reading your entire repo every morning and bleeding context across unrelated files.

**nexus-skill** gives Neovim and `SKILL.md`-compatible coding agents (Antigravity, Claude Code, Codex, OpenCode) a local, hash-verified memory cache outside your git repo. When you close your editor and come back tomorrow, the agent picks up with your project map, the active file's exports/dependencies, and your last checkpoint—without scanning 20 files or mixing notes from yesterday's work.

## Measured results

Benchmarked locally in headless Neovim (`0.12.6`, macOS `x86_64`) on a 20-file Python project (`2,280` lines, `91,640` bytes, with `auth.py -> session.py -> db.py` plus `17` independent route files):

| Metric | Without NEXUS (full repo read) | With NEXUS | Difference |
| --- | --- | --- | --- |
| Context size on warm open (`auth.py`) | `~22,910` tokens (`91,640` bytes) | `~210` tokens (`index.md` + `auth.py` note + 1-hop `session.py`) | **99.1% fewer tokens** (`109x` smaller) |
| Warm retrieval latency | — | `42.33 ms` (includes SHA-256 checks) | Sub-50ms local lookup |
| Initial 20-file index | — | `1,230.18 ms` (0 LLM tokens) | Pure local Lua/SHA-256 |
| Interface change in `session.py` | Re-scan repo or guess dependents | Marks `auth.py` stale; `17` unrelated files stay `VALID` | **0 false invalidations** |
| Built-in test suite (`Tests A–G`) | — | `7 / 7` passing in `722.7 ms` | Verified end-to-end |

*Token figures use a `chars / 4` estimate against the actual raw files vs. the exact `prompt_block` text NEXUS injects.*

On the built-in 4-file test repo (`Tests A–G`), repeated validation across edits dropped logged context from `~5,598` raw tokens to `~241` cached tokens (`~245` tokens for the live prompt block).

## Why this exists

Two things go wrong when you use AI coding agents day after day:

1. **Cold-start tax.** You close Neovim tonight, reopen it tomorrow, and the agent spends 5–10 tool calls running `find`, `grep`, and reading files just to remember what language, test runner, and entry points your repo uses.
2. **Context bleed.** If you fix `login.py` and then switch to `billing.py` in the same session, leftover symbols and assumptions from `login.py` sit in the prompt window and cause mistakes.

NEXUS fixes both with plain local engineering:

- **One namespace per real repo (`sentinel.lua`)**: Projects are keyed by `sha256(realpath + git remote)` and stored under `~/.local/share/nvim/nexus/<project-id>/`. Two folders both named `app` never share memory, and nothing gets written into your project's git tree.
- **SHA-256 file validation (`janus.lua`)**: Every tracked file stores its content hash plus statically parsed imports and exports (Lua, Python, JS/TS, Rust, Go). Unchanged files hit the cache without re-reading.
- **Selective invalidation (`hippocampus.lua`)**: Changing a comment or function body refreshes only that file's note. Changing an exported function marks only its direct reverse dependents (`rdeps`) as needing validation.
- **1-hop working set (`prism.lua`)**: Your prompt gets only four small pieces—project index (`<= 40` lines), last continuity checkpoint (`<= 30` lines), active file note, and direct 1-hop dependencies.

## Layout

```text
nexus-skill/
├── skills/nexus/SKILL.md       # Portable Agent Skill (Antigravity, Claude Code, Codex)
├── nvim/lua/nexus/
│   ├── init.lua                # Commands (:Nexus), autocmds (BufWritePost, VimLeavePre), inspector UI
│   ├── sentinel.lua            # Canonical repo identity & path isolation
│   ├── janus.lua               # SHA-256 hashing & static import/export extraction
│   ├── hippocampus.lua         # 4-tier persistent memory store & metrics
│   ├── prism.lua               # Working-set assembly & token accounting
│   └── tests.lua               # Automated verification suite (Tests A–G)
└── install.sh                  # Installs skill, Neovim module, or both
```

## Install

```sh
git clone https://github.com/Lumacodes/nexus-skill.git
cd nexus-skill
./install.sh --all
```

Or install only one part:

```sh
./install.sh --skill   # Copies SKILL.md into ~/.gemini/config/skills, ~/.claude/skills, ~/.agents/skills
./install.sh --nvim    # Copies Lua modules into ~/.config/nvim/lua/nexus
```

In your Neovim `init.lua`:

```lua
require("nexus").setup()
```

To pass the verified context block into `codecompanion.nvim` (or your own AI prompt hook):

```lua
local bundle = require("nexus").get_prompt_bundle()
-- bundle.prompt_block -> compact verified context string
```

## Commands in Neovim

- `:Nexus` — Open floating inspector (project ID, hit/refresh counts, working set, token savings, checkpoint).
- `:Nexus sync` — Rebuild the Tier 1 project index and hash/index the current file.
- `:Nexus checkpoint` — Save a short task note (`Task`, `Modified`, `Next`) for tomorrow.
- `:Nexus test` — Run Tests A–G.

You can also run the test suite from your shell without touching your Neovim config:

```sh
nvim --headless -u NONE -c 'set rtp+=./nvim' -c 'lua local ok=require("nexus.tests").run(); if not ok then os.exit(1) end' -c 'qa!'
```

## License

MIT — [LICENSE](./LICENSE)
