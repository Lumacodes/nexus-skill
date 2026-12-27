# NEXUS

Persistent, file-isolated project context engine and agent skill for Neovim and AI coding agents.

NEXUS eliminates redundant repository reanalysis across sessions without cross-file contamination. It pairs a portable `SKILL.md` specification with a deterministic Neovim Lua engine that hashes files (`SHA-256`), tracks 1-hop import/export dependencies, isolates every project outside the git tree, and injects a compact context block into your AI chat.

## Architecture

| Subsystem | Role |
| --- | --- |
| **SENTINEL** | Computes collision-free project IDs (`<name>-<12-char sha256(realpath\|remote)>`) and enforces workspace boundaries |
| **HIPPOCAMPUS** | Stores 4-tier persistent memory outside the repository (`~/.local/share/nvim/nexus/<project-id>/`) |
| **JANUS** | Validates files via `SHA-256` and statically extracts imports/exports (Lua, Python, JS/TS, Rust, Go) at zero LLM tokens |
| **CORTEX / ORACLE / PRISM** | Assembles a strictly scoped working set (active file + direct 1-hop dependencies only) and tracks token savings |
| **ECHO** | Persists compact session checkpoints (`continuity.md`) without storing raw chat transcripts |

### Memory Tiers

1. **Tier 1 (`index.md`, max 40 lines)**: Project ID, languages, manifests, directory overview, and dev/test commands.
2. **Tier 2 (`files/<sha>.json`)**: Per-file responsibility, exports, imports, 1-hop dependencies, `SHA-256` content hash, and `VALID` / `NEEDS_VALIDATION` state.
3. **Tier 3 (`decisions.md`)**: Architectural decisions and rationale.
4. **Tier 4 (`continuity.md`, max 30 lines)**: Active task, modified files, verified checks, and next step.

## Installation

### 1. Agent Skill (`SKILL.md`)

Install globally for Antigravity, Claude Code, or other `SKILL.md`-compatible agents:

```sh
git clone https://github.com/Lumacodes/nexus-skill.git
cd nexus-skill
./install.sh --skill
```

Or copy `skills/nexus/SKILL.md` manually into your agent's skills directory (for example `~/.gemini/config/skills/nexus/SKILL.md` or `~/.claude/skills/nexus/SKILL.md`).

### 2. Neovim Integration (Neovim >= 0.10)

Copy `nvim/lua/nexus` into your Neovim config:

```sh
./install.sh --nvim
```

Or install both the skill and Neovim module:

```sh
./install.sh --all
```

Then enable NEXUS in your Neovim `init.lua`:

```lua
local nexus = require("nexus")
nexus.setup()
```

To inject verified NEXUS context into `codecompanion.nvim` or another Neovim AI plugin:

```lua
local bundle = require("nexus").get_prompt_bundle()
-- bundle.prompt_block contains the compact Tier 1 + Continuity + Active File + 1-Hop Deps block
```

## Neovim Commands

| Command | Action |
| --- | --- |
| `:Nexus` | Open floating Inspector (Project ID, cache hits, active working set, tracked files, token accounting) |
| `:Nexus sync` | Refresh Tier 1 index and hash/index the active buffer (0 LLM tokens) |
| `:Nexus checkpoint` | Save a compact continuity checkpoint for the next session |
| `:Nexus test` | Run automated verification suite (Tests A–G) |

## Verification (Tests A–G)

Run the built-in suite from Neovim (`:Nexus test`) or headless:

```sh
nvim --headless -c 'set rtp+=./nvim' -c 'lua local ok=require("nexus.tests").run(); if not ok then os.exit(1) end' -c 'qa!'
```

Observed results:

- **Test A (Persistence)**: Stored file note hash persists across retrieval.
- **Test B (Unchanged reuse)**: Unchanged file returns `status=hit` with zero reanalysis.
- **Test C (Targeted refresh)**: Internal file edit refreshes only the modified file; unrelated files remain `hit`.
- **Test D (Selective invalidation)**: Exported interface change in `session.py` marks dependent `login.py` stale (`needs_validation=true`) while unrelated `util.py` stays valid (`needs_validation=false`).
- **Test E (Project isolation)**: Two identically named repositories (`org1/app` and `org2/app`) resolve to separate namespaces (`app-337590f09fa9` and `app-d462dd97154c`).
- **Test F (Checkpoint recovery)**: `continuity.md` persists and recovers across sessions.
- **Test G (Token efficiency)**: Compact prompt block (`~245` tokens) replaces full raw file rereads (`~5598` baseline tokens across repeated validation steps).

## License

MIT — [LICENSE](./LICENSE)
