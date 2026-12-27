-- NEXUS PRISM + CORTEX + ORACLE: Scoped working-set retrieval, relevance scoring, and token accounting

local Sentinel = require("nexus.sentinel")
local Hippocampus = require("nexus.hippocampus")

local M = {}

---Assemble minimal, strictly isolated working set for active file without cross-file contamination
---@param identity table
---@param active_file? string
---@param opts? { include_checkpoint?: boolean, max_deps?: number }
---@return table context_bundle
function M.build_working_set(identity, active_file, opts)
	opts = opts or {}
	local max_deps = opts.max_deps or 4
	local index_text = Hippocampus.ensure_index(identity, false)
	local checkpoint_text = opts.include_checkpoint ~= false and Hippocampus.load_checkpoint(identity) or nil

	local active_res = nil
	local dep_notes = {}

	if active_file and active_file ~= "" and vim.fn.filereadable(active_file) == 1 then
		active_res = Hippocampus.validate_or_refresh_file(identity, active_file)
		local note = active_res.note
		if note and note.deps and #note.deps > 0 then
			-- ORACLE / PRISM: pull ONLY direct 1-hop dependencies, scored by relevance
			for _, dep_rel in ipairs(note.deps) do
				if #dep_notes >= max_deps then
					break
				end
				local dep_abs = vim.fs.joinpath(identity.root, dep_rel)
				if vim.fn.filereadable(dep_abs) == 1 then
					local dep_res = Hippocampus.validate_or_refresh_file(identity, dep_abs)
					if dep_res.note then
						table.insert(dep_notes, {
							rel = dep_rel,
							confidence = "high",
							status = dep_res.status,
							text = Hippocampus.format_file_note(dep_res.note),
						})
					end
				end
			end
		end
	end

	-- Calculate compact NEXUS context string + token overhead
	local sections = {
		string.format("[NEXUS VERIFIED CONTEXT | project=%s | root=%s]", identity.id, identity.root),
		index_text,
	}
	if checkpoint_text and checkpoint_text ~= "" then
		table.insert(sections, "--- CONTINUITY ---\n" .. checkpoint_text)
	end
	if active_res and active_res.note then
		table.insert(
			sections,
			string.format("--- ACTIVE FILE (%s) ---\n%s", active_res.status:upper(), Hippocampus.format_file_note(active_res.note))
		)
	end
	if #dep_notes > 0 then
		local d_lines = { "--- DIRECT 1-HOP DEPENDENCIES ---" }
		for _, d in ipairs(dep_notes) do
			table.insert(d_lines, string.format("[%s | %s]\n%s", d.confidence, d.status, d.text))
		end
		table.insert(sections, table.concat(d_lines, "\n"))
	end

	table.insert(
		sections,
		"[ISOLATION RULE] Scope strictly to active file and direct 1-hop dependencies above. Do not rescan repo or pull unrelated files unless an explicit dependency requires it."
	)

	local prompt_block = table.concat(sections, "\n\n")
	local metrics = Hippocampus.load_metrics(identity)

	return {
		identity = identity,
		active = active_res,
		deps = dep_notes,
		prompt_block = prompt_block,
		nexus_tokens = Hippocampus.estimate_tokens(prompt_block),
		metrics = metrics,
	}
end

return M
