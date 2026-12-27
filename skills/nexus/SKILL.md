---
name: nexus
description: Persistent, file-isolated engineering context engine (SENTINEL, HIPPOCAMPUS, JANUS, CORTEX, PRISM, ECHO). Eliminates redundant repo reanalysis across sessions, enforces project/file isolation, validates files via SHA-256 and selective dependency invalidation, and minimizes token consumption.
---

# NEXUS — Persistent Engineering Context & Isolation

Use deterministic project memory and strict working-set isolation so coding sessions resume with high engineering continuity and minimal token burn.

## 1. Core Invariants
1. **Verify project identity first (SENTINEL)**:
   - Identify projects by canonical workspace root + Git remote URL (`~/.local/share/nvim/nexus/<name>-<sha256>/`), never by folder basename alone.
   - Never import or mix memory across separate repositories or identically named folders.
2. **Isolate the active working set (CORTEX + PRISM)**:
   - Scope strictly to the active file, direct 1-hop dependencies/interfaces, and required tests/configs.
   - Never carry assumptions, symbols, or stale edits from unrelated earlier files into the active task.
   - Never modify unrelated files opportunistically.
3. **Never reread unchanged files unnecessarily (JANUS + REFLEX)**:
   - Check the NEXUS verified context block / `files/<sha>.json` note first.
   - If a file's SHA-256 hash matches and `status: VALID`, reuse its stored responsibility, exports, and dependency graph instead of re-reading the entire file.
   - Only re-inspect source lines when the file changed, is marked `NEEDS_VALIDATION`, or the task requires line-level detail.
4. **Selective invalidation only**:
   - When one file changes, refresh only that file's note.
   - Mark reverse dependents (`graph.json` `rdeps`) stale only if exported interfaces changed — never invalidate the whole repository.
5. **Source-of-truth priority**:
   - Current source code > current runtime/config > current Git state > verified NEXUS memory > assumptions.

## 2. Four-Tier Memory Structure (`~/.local/share/nvim/nexus/<project-id>/`)
- **Tier 1 (`index.md`, max 40 lines)**: Project identity, languages, manifests, directory overview, build/test commands.
- **Tier 2 (`files/<sha>.json`)**: Relative path, SHA-256 content hash, responsibility, exports, imports, 1-hop dependencies, validation status.
- **Tier 3 (`decisions.md`)**: Architectural decisions and rationale (when applicable).
- **Tier 4 (`continuity.md`, max 30 lines)**: Active task, modified files, verified checks, next actionable step (never raw chat transcripts).

## 3. Execution Pipeline
1. **Identify**: Verify canonical root + remote, locate isolated memory namespace, load Tier 1 `index.md`.
2. **Understand**: Load Tier 4 `continuity.md` (if present), define minimal working set.
3. **Investigate**: Validate active file + 1-hop dependencies via SHA-256; read source only on cache miss or stale dependency.
4. **Execute**: Apply minimal, verified edits strictly within scope.
5. **Learn**: Refresh only changed file notes, selectively invalidate affected dependents, save compact checkpoint.

## 4. Safety
- Never store credentials or secrets in memory files.
- Never pollute repository git working trees by default.
- Never claim tests passed or memory saved without running verification.
