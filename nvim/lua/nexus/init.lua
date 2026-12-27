-- NEXUS: Autonomous Project Intelligence, Incremental Validation & Continuity Engine

local Sentinel = require("nexus.sentinel")
local Hippocampus = require("nexus.hippocampus")
local Prism = require("nexus.prism")

local M = {}

local active_modified = {}

---Identify active project and validate/refresh active buffer
---@param buf? number
---@return table|nil bundle
function M.sync_buffer(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
		return nil
	end
	local name = vim.api.nvim_buf_get_name(buf)
	if name == "" or vim.fn.filereadable(name) == 0 then
		return nil
	end
	local identity = Sentinel.identify(name)
	local res = Hippocampus.validate_or_refresh_file(identity, name)
	Hippocampus.ensure_index(identity, false)
	if res.rel then
		active_modified[identity.id] = active_modified[identity.id] or {}
		if not vim.tbl_contains(active_modified[identity.id], res.rel) then
			table.insert(active_modified[identity.id], res.rel)
		end
	end
	return res
end

---Build compact, isolated prompt context for the current project and file
---@param path? string
---@return table bundle
function M.get_prompt_bundle(path)
	local target = path
	if not target or target == "" then
		local buf = vim.api.nvim_get_current_buf()
		local name = vim.api.nvim_buf_get_name(buf)
		if vim.bo[buf].buftype == "" and name ~= "" then
			target = name
		end
	end
	local identity = Sentinel.identify(target)
	return Prism.build_working_set(identity, target)
end

---Render floating NEXUS Inspector showing project isolation, Tier 1-4 memory, graph & token savings
function M.open_inspector()
	local bundle = M.get_prompt_bundle()
	local id = bundle.identity
	local m = bundle.metrics
	local graph = Hippocampus.load_graph(id)
	local saved = math.max(0, (m.baseline_tokens or 0) - (m.nexus_tokens or 0))
	local pct = (m.baseline_tokens or 0) > 0 and math.floor((saved / m.baseline_tokens) * 100) or 0

	local lines = {
		"NEXUS · Project Context Engine",
		string.rep("─", 54),
		"Project ID : " .. id.id,
		"Root       : " .. id.root,
		"Branch     : " .. (id.branch ~= "" and id.branch or "none"),
		"Store      : " .. vim.fn.fnamemodify(id.store_dir, ":~"),
		"",
		string.format(
			"Tokens     : baseline ~%d  |  nexus ~%d  |  saved ~%d (%d%%)",
			m.baseline_tokens or 0,
			m.nexus_tokens or 0,
			saved,
			pct
		),
		string.format(
			"Cache      : %d hits  |  %d refreshes  |  %d selective invalidations",
			m.cache_hits or 0,
			m.reanalyses or 0,
			m.invalidations or 0
		),
		"",
		"Active Working Set:",
	}

	if bundle.active and bundle.active.note then
		table.insert(lines, "  [" .. bundle.active.status:upper() .. "] " .. bundle.active.rel)
		table.insert(lines, "    " .. (bundle.active.note.responsibility or ""))
	else
		table.insert(lines, "  (no active file buffer)")
	end
	for _, d in ipairs(bundle.deps or {}) do
		table.insert(lines, "  [1-HOP " .. d.status:upper() .. "] " .. d.rel)
	end

	table.insert(lines, "")
	table.insert(lines, "Tracked Files (" .. tostring(vim.tbl_count(graph.files or {})) .. "):")
	local count = 0
	for rel, _ in pairs(graph.files or {}) do
		count = count + 1
		if count > 8 then
			table.insert(lines, "  …")
			break
		end
		local note = Hippocampus.get_file_note(id, rel)
		local st = note and (note.needs_validation and "STALE" or "VALID") or "?"
		table.insert(lines, string.format("  %-6s %s", st, rel))
	end

	local cp = Hippocampus.load_checkpoint(id)
	if cp then
		table.insert(lines, "")
		table.insert(lines, "Continuity Checkpoint:")
		for _, l in ipairs(vim.split(cp, "\n")) do
			table.insert(lines, "  " .. l)
		end
	end

	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	vim.bo[buf].bufhidden = "wipe"

	local width = math.min(72, vim.o.columns - 6)
	local height = math.min(#lines + 2, vim.o.lines - 6)
	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		style = "minimal",
		border = "rounded",
		title = " NEXUS ",
		title_pos = "center",
	})
	vim.keymap.set("n", "q", function()
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_close(win, true)
		end
	end, { buffer = buf, nowait = true })
	vim.keymap.set("n", "<Esc>", function()
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_close(win, true)
		end
	end, { buffer = buf, nowait = true })
end

---Save an explicit continuity checkpoint for the current project
---@param opts? { task?: string, status?: string, next_step?: string }
function M.checkpoint(opts)
	opts = opts or {}
	local identity = Sentinel.identify()
	Hippocampus.ensure_index(identity, false)
	local mod = active_modified[identity.id] or {}
	local cp = Hippocampus.save_checkpoint(identity, {
		task = opts.task or ("Working in " .. identity.name),
		status = opts.status or "Checkpoint saved",
		modified = mod,
		next_step = opts.next_step or "Resume active file",
	})
	return cp, identity
end

---Setup autocmds and :Nexus commands
function M.setup()
	local group = vim.api.nvim_create_augroup("NexusEngine", { clear = true })

	-- Incremental SHA-256 validation & selective invalidation on every file save (0 LLM tokens)
	vim.api.nvim_create_autocmd("BufWritePost", {
		group = group,
		callback = function(ev)
			pcall(M.sync_buffer, ev.buf)
		end,
	})

	-- Save durable continuity checkpoint cleanly on exit
	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = group,
		callback = function()
			local identity = Sentinel.identify()
			if next(active_modified[identity.id] or {}) ~= nil then
				pcall(M.checkpoint, { status = "Session closed cleanly" })
			end
		end,
	})

	vim.api.nvim_create_user_command("Nexus", function(cmd)
		local arg = vim.trim(cmd.args or "")
		if arg == "" then
			M.open_inspector()
		elseif arg == "sync" then
			local identity = Sentinel.identify()
			Hippocampus.ensure_index(identity, true)
			local res = M.sync_buffer()
			vim.notify(
				string.format("NEXUS synced %s (%s)", identity.id, res and res.status or "index"),
				vim.log.levels.INFO
			)
		elseif arg == "checkpoint" then
			vim.ui.input({ prompt = "Checkpoint task summary: " }, function(input)
				if input and vim.trim(input) ~= "" then
					local _, id = M.checkpoint({ task = input, status = "In progress" })
					vim.notify("NEXUS checkpoint saved for " .. id.id, vim.log.levels.INFO)
				end
			end)
		elseif arg == "test" then
			require("nexus.tests").run()
		else
			vim.notify("Usage: :Nexus [sync|checkpoint|test]", vim.log.levels.WARN)
		end
	end, {
		nargs = "?",
		complete = function()
			return { "sync", "checkpoint", "test" }
		end,
		desc = "NEXUS Project Context Engine",
	})
end

return M
