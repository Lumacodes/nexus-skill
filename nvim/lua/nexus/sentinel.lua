-- NEXUS SENTINEL: Canonical project identity, workspace verification, and strict isolation

local M = {}

local uv = vim.uv

---Resolve canonical real path for a directory or file path
---@param path string
---@return string
function M.realpath(path)
	if not path or path == "" then
		return ""
	end
	return uv.fs_realpath(path) or vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

---Find canonical project root from a file path or cwd
---@param path? string
---@return string root
---@return boolean is_git
function M.project_root(path)
	local start = path and path ~= "" and M.realpath(path) or M.realpath(vim.fn.getcwd())
	if start == "" then
		start = M.realpath(vim.env.HOME)
	end
	if vim.fn.filereadable(start) == 1 then
		start = vim.fn.fnamemodify(start, ":h")
	end
	local git_marker = vim.fs.find(".git", { path = start, upward = true })[1]
	if git_marker then
		return M.realpath(vim.fn.fnamemodify(git_marker, ":h")), true
	end
	local manifest = vim.fs.find(
		{ "package.json", "pyproject.toml", "Cargo.toml", "go.mod", "Makefile" },
		{ path = start, upward = true }
	)[1]
	if manifest then
		return M.realpath(vim.fn.fnamemodify(manifest, ":h")), false
	end
	return start, false
end

---Compute verified, collision-free project identity and storage namespace
---@param path? string
---@return table identity
function M.identify(path)
	local root, is_git = M.project_root(path)
	local remote = ""
	local branch = ""
	if is_git then
		local r = vim.fn.system({ "git", "-C", root, "config", "--get", "remote.origin.url" })
		if vim.v.shell_error == 0 then
			remote = vim.trim(r)
		end
		local b = vim.fn.system({ "git", "-C", root, "branch", "--show-current" })
		if vim.v.shell_error == 0 then
			branch = vim.trim(b)
		end
	end
	-- Never identify by directory basename alone; hash canonical root + remote URL
	local seed = root .. "|" .. remote
	local hash = vim.fn.sha256(seed):sub(1, 12)
	local base = vim.fn.fnamemodify(root, ":t"):gsub("[^%w._-]", "_")
	if base == "" then
		base = "workspace"
	end
	local id = base .. "-" .. hash
	local store_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "nexus", id)
	return {
		id = id,
		name = base,
		root = root,
		is_git = is_git,
		remote = remote,
		branch = branch,
		store_dir = store_dir,
	}
end

---Verify a stored identity matches the active project before loading memory
---@param stored_meta? table
---@param current table
---@return boolean
function M.verify_namespace(stored_meta, current)
	if type(stored_meta) ~= "table" then
		return false
	end
	return stored_meta.id == current.id and stored_meta.root == current.root
end

---Ensure path stays inside project root (blocks cross-project/unsafe path leaks)
---@param root string
---@param target string
---@return boolean
function M.is_within_root(root, target)
	local r = M.realpath(root)
	local t = M.realpath(target)
	if r == "" or t == "" then
		return false
	end
	if t == r then
		return true
	end
	local prefix = r:sub(-1) == "/" and r or (r .. "/")
	return t:sub(1, #prefix) == prefix
end

return M
