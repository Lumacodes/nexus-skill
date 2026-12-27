-- NEXUS HIPPOCAMPUS: Four-tier persistent, isolated project memory store

local Sentinel = require("nexus.sentinel")
local Janus = require("nexus.janus")

local M = {}

local function ensure_dir(dir)
	vim.fn.mkdir(dir, "p")
end

local function read_json(path)
	if vim.fn.filereadable(path) == 0 then
		return nil
	end
	local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
	return ok and data or nil
end

local function write_json(path, tbl)
	ensure_dir(vim.fn.fnamemodify(path, ":h"))
	local ok, encoded = pcall(vim.json.encode, tbl)
	if ok and encoded then
		vim.fn.writefile({ encoded }, path)
		return true
	end
	return false
end

local function read_text(path)
	if vim.fn.filereadable(path) == 0 then
		return nil
	end
	return table.concat(vim.fn.readfile(path), "\n")
end

local function write_lines(path, lines, max_lines)
	ensure_dir(vim.fn.fnamemodify(path, ":h"))
	if max_lines and #lines > max_lines then
		lines = vim.list_slice(lines, 1, max_lines)
	end
	vim.fn.writefile(lines, path)
end

local function file_key(rel_path)
	return vim.fn.sha256(rel_path):sub(1, 16)
end

---Initialize or verify the namespace metadata for a project
---@param identity table
---@return table meta
function M.ensure_project(identity)
	ensure_dir(identity.store_dir)
	ensure_dir(vim.fs.joinpath(identity.store_dir, "files"))
	local meta_path = vim.fs.joinpath(identity.store_dir, "meta.json")
	local meta = read_json(meta_path)
	if not Sentinel.verify_namespace(meta, identity) then
		meta = {
			version = 1,
			id = identity.id,
			name = identity.name,
			root = identity.root,
			remote = identity.remote,
			created_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		}
		write_json(meta_path, meta)
	end
	return meta
end

---Load or create dependency graph { deps = { [rel] = string[] }, rdeps = { [rel] = string[] }, files = { [rel] = key } }
---@param identity table
---@return table
function M.load_graph(identity)
	local path = vim.fs.joinpath(identity.store_dir, "graph.json")
	return read_json(path) or { deps = {}, rdeps = {}, files = {} }
end

function M.save_graph(identity, graph)
	return write_json(vim.fs.joinpath(identity.store_dir, "graph.json"), graph)
end

---Load token accounting metrics
---@param identity table
---@return table
function M.load_metrics(identity)
	local path = vim.fs.joinpath(identity.store_dir, "metrics.json")
	return read_json(path) or {
		sessions = 0,
		cache_hits = 0,
		reanalyses = 0,
		invalidations = 0,
		baseline_tokens = 0,
		nexus_tokens = 0,
	}
end

function M.save_metrics(identity, metrics)
	return write_json(vim.fs.joinpath(identity.store_dir, "metrics.json"), metrics)
end

---Estimate token count deterministically from text (~4 chars/token)
---@param text string
---@return number
function M.estimate_tokens(text)
	if not text or text == "" then
		return 0
	end
	return math.ceil(#text / 4)
end

---Build or refresh Tier 1 project index.md (hard cap: 40 lines) deterministically
---@param identity table
---@param force? boolean
---@return string
function M.ensure_index(identity, force)
	M.ensure_project(identity)
	local index_path = vim.fs.joinpath(identity.store_dir, "index.md")
	if not force and vim.fn.filereadable(index_path) == 1 then
		return read_text(index_path) or ""
	end

	local root = identity.root
	local langs, tools = {}, {}
	local manifests = {
		{ file = "package.json", lang = "JavaScript/TypeScript", cmd = "npm run dev / npm test" },
		{ file = "tsconfig.json", lang = "TypeScript", cmd = "npx tsc --noEmit" },
		{ file = "pyproject.toml", lang = "Python", cmd = "pytest / python3" },
		{ file = "requirements.txt", lang = "Python", cmd = "python3" },
		{ file = "Cargo.toml", lang = "Rust", cmd = "cargo test / cargo run" },
		{ file = "go.mod", lang = "Go", cmd = "go test ./... / go run ." },
		{ file = "init.lua", lang = "Lua (Neovim)", cmd = "nvim --headless" },
	}
	for _, m in ipairs(manifests) do
		if vim.fn.filereadable(vim.fs.joinpath(root, m.file)) == 1 then
			langs[m.lang] = true
			table.insert(tools, m.file .. " -> " .. m.cmd)
		end
	end

	local dirs = {}
	for name, kind in vim.fs.dir(root) do
		if kind == "directory" and name:sub(1, 1) ~= "." and name ~= "node_modules" and name ~= "target" then
			table.insert(dirs, name .. "/")
		end
	end
	table.sort(dirs)

	local lang_list = vim.tbl_keys(langs)
	table.sort(lang_list)
	local lines = {
		"# Project Index: " .. identity.name,
		"id: " .. identity.id,
		"root: " .. identity.root,
		"branch: " .. (identity.branch ~= "" and identity.branch or "none"),
		"languages: " .. (#lang_list > 0 and table.concat(lang_list, ", ") or "mixed"),
		"dirs: " .. (#dirs > 0 and table.concat(vim.list_slice(dirs, 1, 10), ", ") or "./"),
	}
	if #tools > 0 then
		table.insert(lines, "commands:")
		for _, t in ipairs(vim.list_slice(tools, 1, 6)) do
			table.insert(lines, "- " .. t)
		end
	end
	write_lines(index_path, lines, 40)
	return table.concat(lines, "\n")
end

---Retrieve Tier 2 note for a relative path
---@param identity table
---@param rel_path string
---@return table|nil
function M.get_file_note(identity, rel_path)
	local path = vim.fs.joinpath(identity.store_dir, "files", file_key(rel_path) .. ".json")
	return read_json(path)
end

---Validate or incrementally refresh a single file's Tier 2 intelligence
---Returns { note, status ("hit" | "refreshed" | "missing"), invalidated_dependents }
---@param identity table
---@param abs_path string
---@return table
function M.validate_or_refresh_file(identity, abs_path)
	M.ensure_project(identity)
	if not Sentinel.is_within_root(identity.root, abs_path) then
		return { status = "outside_project", invalidated_dependents = {} }
	end

	local rel = vim.fs.relpath(identity.root, Sentinel.realpath(abs_path)) or abs_path
	local current_hash, size = Janus.hash_file(abs_path)
	local graph = M.load_graph(identity)
	local metrics = M.load_metrics(identity)

	if not current_hash then
		-- Handle deleted file cleanly: mark dependents stale, drop file note
		local inv = {}
		for _, dep_rel in ipairs(graph.rdeps[rel] or {}) do
			local dep_note = M.get_file_note(identity, dep_rel)
			if dep_note then
				dep_note.needs_validation = true
				dep_note.stale_reason = "deleted dependency: " .. rel
				write_json(vim.fs.joinpath(identity.store_dir, "files", file_key(dep_rel) .. ".json"), dep_note)
				table.insert(inv, dep_rel)
			end
		end
		return { status = "missing", rel = rel, invalidated_dependents = inv }
	end

	local existing = M.get_file_note(identity, rel)
	local baseline_tok = math.ceil(size / 4)

	if existing and existing.hash == current_hash and not existing.needs_validation then
		local note_text = M.format_file_note(existing)
		metrics.cache_hits = metrics.cache_hits + 1
		metrics.baseline_tokens = metrics.baseline_tokens + baseline_tok
		metrics.nexus_tokens = metrics.nexus_tokens + M.estimate_tokens(note_text)
		M.save_metrics(identity, metrics)
		return { note = existing, status = "hit", rel = rel, invalidated_dependents = {} }
	end

	-- Changed or new file: extract compact structural summary without scanning the repo
	local ok, lines = pcall(vim.fn.readfile, abs_path)
	lines = (ok and lines) or {}
	local parsed = Janus.extract_structure(abs_path, lines)

	local resolved_deps = {}
	for _, imp in ipairs(parsed.imports) do
		local target_rel = Janus.resolve_import(identity.root, rel, imp, graph.files)
		if target_rel and target_rel ~= rel then
			table.insert(resolved_deps, target_rel)
		end
	end

	-- Update forward & reverse dependency edges
	for _, old_dep in ipairs(graph.deps[rel] or {}) do
		if graph.rdeps[old_dep] then
			graph.rdeps[old_dep] = vim.tbl_filter(function(x)
				return x ~= rel
			end, graph.rdeps[old_dep])
		end
	end
	graph.deps[rel] = resolved_deps
	for _, dep in ipairs(resolved_deps) do
		graph.rdeps[dep] = graph.rdeps[dep] or {}
		if not vim.tbl_contains(graph.rdeps[dep], rel) then
			table.insert(graph.rdeps[dep], rel)
		end
	end
	graph.files[rel] = file_key(rel)
	M.save_graph(identity, graph)

	-- Selective dependency invalidation: only mark dependents if exported interfaces changed
	local invalidated = {}
	if existing and Janus.exports_changed(existing.exports, parsed.exports) then
		for _, rdep in ipairs(graph.rdeps[rel] or {}) do
			local dep_note = M.get_file_note(identity, rdep)
			if dep_note then
				dep_note.needs_validation = true
				dep_note.stale_reason = "interface changed in " .. rel
				write_json(vim.fs.joinpath(identity.store_dir, "files", file_key(rdep) .. ".json"), dep_note)
				table.insert(invalidated, rdep)
			end
		end
		metrics.invalidations = metrics.invalidations + #invalidated
	end

	local commit = ""
	local diff_excerpt = ""
	if identity.is_git then
		local c = vim.fn.system({ "git", "-C", identity.root, "rev-parse", "--short", "HEAD" })
		if vim.v.shell_error == 0 then
			commit = vim.trim(c)
		end
		if existing then
			local base_ref = (existing.commit and existing.commit ~= "" and existing.commit ~= commit) and existing.commit
				or "HEAD"
			local d = vim.fn.systemlist({ "git", "-C", identity.root, "diff", "-U2", base_ref, "--", rel })
			if vim.v.shell_error == 0 and #d > 0 then
				-- Keep only compact hunk lines (max 18 lines) so re-analysis stays cheap
				local hunks = {}
				for _, dl in ipairs(d) do
					if dl:match("^@@") or dl:match("^[+-][^+-]") then
						table.insert(hunks, dl)
						if #hunks >= 18 then
							break
						end
					end
				end
				diff_excerpt = table.concat(hunks, "\n")
			end
		end
	end

	local note = {
		version = (existing and existing.version or 0) + 1,
		rel = rel,
		hash = current_hash,
		commit = commit,
		lines = #lines,
		bytes = size,
		responsibility = parsed.responsibility,
		exports = parsed.exports,
		imports = parsed.imports,
		deps = resolved_deps,
		diff_excerpt = diff_excerpt ~= "" and diff_excerpt or nil,
		needs_validation = false,
		updated_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
	write_json(vim.fs.joinpath(identity.store_dir, "files", file_key(rel) .. ".json"), note)

	metrics.reanalyses = metrics.reanalyses + 1
	metrics.baseline_tokens = metrics.baseline_tokens + baseline_tok
	metrics.nexus_tokens = metrics.nexus_tokens + M.estimate_tokens(M.format_file_note(note))
	M.save_metrics(identity, metrics)

	return { note = note, status = "refreshed", rel = rel, invalidated_dependents = invalidated }
end

---Format a Tier 2 file note into <= 20 compact lines
---@param note table
---@return string
function M.format_file_note(note)
	if not note then
		return ""
	end
	local out = {
		string.format("file: %s (%d lines, sha256:%s)", note.rel, note.lines or 0, (note.hash or ""):sub(1, 10)),
		"role: " .. (note.responsibility or "module"),
	}
	if note.exports and #note.exports > 0 then
		table.insert(out, "exports: " .. table.concat(note.exports, ", "))
	end
	if note.deps and #note.deps > 0 then
		table.insert(out, "deps: " .. table.concat(note.deps, ", "))
	elseif note.imports and #note.imports > 0 then
		table.insert(out, "imports: " .. table.concat(note.imports, ", "))
	end
	if note.needs_validation then
		table.insert(out, "status: NEEDS_VALIDATION (" .. (note.stale_reason or "dependency changed") .. ")")
	else
		table.insert(out, "status: VALID")
	end
	if note.diff_excerpt and note.diff_excerpt ~= "" then
		table.insert(out, "changed_hunk:\n" .. note.diff_excerpt)
	end
	return table.concat(out, "\n")
end

---Save Tier 4 continuity checkpoint (compact, never stores transcripts)
---@param identity table
---@param data { task?: string, status?: string, modified?: string[], verified?: string[], next_step?: string }
function M.save_checkpoint(identity, data)
	M.ensure_project(identity)
	local lines = {
		"Project: " .. identity.id,
		"Task: " .. (data.task or "Active development"),
		"Status: " .. (data.status or "In progress"),
		"Updated: " .. os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
	if data.modified and #data.modified > 0 then
		table.insert(lines, "Modified:")
		for _, f in ipairs(vim.list_slice(data.modified, 1, 8)) do
			table.insert(lines, "- " .. f)
		end
	end
	if data.verified and #data.verified > 0 then
		table.insert(lines, "Verified:")
		for _, v in ipairs(vim.list_slice(data.verified, 1, 6)) do
			table.insert(lines, "- " .. v)
		end
	end
	if data.next_step and data.next_step ~= "" then
		table.insert(lines, "Next: " .. data.next_step)
	end
	write_lines(vim.fs.joinpath(identity.store_dir, "continuity.md"), lines, 30)
	return table.concat(lines, "\n")
end

function M.load_checkpoint(identity)
	return read_text(vim.fs.joinpath(identity.store_dir, "continuity.md"))
end

return M
