-- Automated NEXUS Verification Suite (Tests A-G)

local Sentinel = require("nexus.sentinel")
local Hippocampus = require("nexus.hippocampus")
local Prism = require("nexus.prism")

local M = {}

local function write_file(path, lines)
	vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
	vim.fn.writefile(lines, path)
end

function M.run()
	local tmp_base = vim.fn.tempname()
	vim.fn.mkdir(tmp_base, "p")

	local repo_a = vim.fs.joinpath(tmp_base, "org1", "app")
	local repo_b = vim.fs.joinpath(tmp_base, "org2", "app")

	-- Repo A: login.py -> session.py, plus unrelated util.py
	local session_py = vim.fs.joinpath(repo_a, "session.py")
	local login_py = vim.fs.joinpath(repo_a, "login.py")
	local util_py = vim.fs.joinpath(repo_a, "util.py")
	local big_lines = { "# Session manager", "def create_session(user_id):", "    return {'uid': user_id}" }
	for i = 1, 80 do
		table.insert(big_lines, string.format("# padding line %d for realistic file size measurement", i))
	end
	write_file(session_py, big_lines)
	write_file(login_py, { "# Login flow", "from session import create_session", "def login(u):", "    return create_session(u)" })
	write_file(util_py, { "# Math helpers", "def add(a, b):", "    return a + b" })

	-- Repo B: identically named 'app' directory
	local other_py = vim.fs.joinpath(repo_b, "session.py")
	write_file(other_py, { "# Completely different app", "def other_fn():", "    return 42" })

	local id_a = Sentinel.identify(session_py)
	local id_b = Sentinel.identify(other_py)
	vim.fn.delete(id_a.store_dir, "rf")
	vim.fn.delete(id_b.store_dir, "rf")

	local results = {}
	local function check(name, cond, detail)
		table.insert(results, { name = name, pass = not not cond, detail = detail or "" })
	end

	-- Index & analyze Repo A files
	Hippocampus.ensure_index(id_a, true)
	local r_sess = Hippocampus.validate_or_refresh_file(id_a, session_py)
	local r_login = Hippocampus.validate_or_refresh_file(id_a, login_py)
	local r_util = Hippocampus.validate_or_refresh_file(id_a, util_py)

	-- Test A: Session persistence across fresh retrieval
	local loaded_note = Hippocampus.get_file_note(id_a, "session.py")
	check("Test A (Persistence)", loaded_note ~= nil and loaded_note.hash == r_sess.note.hash, r_sess.status)

	-- Test B: Unchanged file cache hit (0 reanalysis)
	local m_before = Hippocampus.load_metrics(id_a)
	local r_hit = Hippocampus.validate_or_refresh_file(id_a, session_py)
	local m_after = Hippocampus.load_metrics(id_a)
	check(
		"Test B (Unchanged reuse)",
		r_hit.status == "hit" and m_after.cache_hits == m_before.cache_hits + 1 and m_after.reanalyses == m_before.reanalyses,
		string.format("status=%s hits=%d", r_hit.status, m_after.cache_hits)
	)

	-- Test C: Changed file refreshes only itself (unrelated util.py stays hit)
	table.insert(big_lines, "    # internal comment change")
	write_file(session_py, big_lines)
	local r_mod = Hippocampus.validate_or_refresh_file(id_a, session_py)
	local r_util2 = Hippocampus.validate_or_refresh_file(id_a, util_py)
	check(
		"Test C (Targeted refresh)",
		r_mod.status == "refreshed" and r_util2.status == "hit" and #r_mod.invalidated_dependents == 0,
		string.format("session=%s util=%s", r_mod.status, r_util2.status)
	)

	-- Test D: Interface change selectively invalidates login.py, NOT util.py
	table.insert(big_lines, "def revoke_session(sid):")
	table.insert(big_lines, "    return True")
	write_file(session_py, big_lines)
	local r_iface = Hippocampus.validate_or_refresh_file(id_a, session_py)
	local login_note = Hippocampus.get_file_note(id_a, "login.py")
	local util_note = Hippocampus.get_file_note(id_a, "util.py")
	check(
		"Test D (Selective invalidation)",
		login_note.needs_validation == true and util_note.needs_validation == false,
		string.format("login_stale=%s util_stale=%s", tostring(login_note.needs_validation), tostring(util_note.needs_validation))
	)

	-- Test E: Project isolation for identical folder names ('app' vs 'app')
	Hippocampus.ensure_index(id_b, true)
	Hippocampus.validate_or_refresh_file(id_b, other_py)
	local b_note = Hippocampus.get_file_note(id_b, "session.py")
	check(
		"Test E (Project isolation)",
		id_a.id ~= id_b.id and id_a.store_dir ~= id_b.store_dir and b_note.exports[1] == "other_fn",
		string.format("A=%s B=%s", id_a.id, id_b.id)
	)

	-- Test F: Continuity checkpoint persistence & recovery
	Hippocampus.save_checkpoint(id_a, {
		task = "Harden session revocation",
		status = "In progress",
		modified = { "session.py" },
		next_step = "Revalidate login.py",
	})
	local recovered = Hippocampus.load_checkpoint(id_a)
	check("Test F (Checkpoint recovery)", recovered ~= nil and recovered:find("Harden session revocation", 1, true) ~= nil)

	-- Test G: Measured token efficiency (NEXUS compact retrieval vs baseline raw file reads)
	local bundle = Prism.build_working_set(id_a, login_py)
	local metrics = Hippocampus.load_metrics(id_a)
	check(
		"Test G (Token efficiency)",
		metrics.baseline_tokens > metrics.nexus_tokens and bundle.nexus_tokens > 0,
		string.format("baseline=%d nexus_logged=%d prompt_block=%d", metrics.baseline_tokens, metrics.nexus_tokens, bundle.nexus_tokens)
	)

	-- Clean up temporary test repos and test stores
	vim.fn.delete(tmp_base, "rf")
	vim.fn.delete(id_a.store_dir, "rf")
	vim.fn.delete(id_b.store_dir, "rf")

	local all_pass = true
	for _, r in ipairs(results) do
		if not r.pass then
			all_pass = false
		end
		print(string.format("[%s] %s (%s)", r.pass and "PASS" or "FAIL", r.name, r.detail))
	end
	return all_pass, results
end

return M
