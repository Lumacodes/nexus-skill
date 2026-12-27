-- NEXUS JANUS: SHA-256 content validation, static interface extraction, and selective dependency invalidation

local M = {}

local uv = vim.uv

---Compute SHA-256 of a file's exact disk contents
---@param path string
---@return string|nil hash
---@return number bytes
function M.hash_file(path)
	local fd = uv.fs_open(path, "r", 438)
	if not fd then
		return nil, 0
	end
	local stat = uv.fs_fstat(fd)
	local size = stat and stat.size or 0
	local data = size > 0 and uv.fs_read(fd, size, 0) or ""
	uv.fs_close(fd)
	return vim.fn.sha256(data or ""), size
end

---Extract compact imports and exported symbols from source lines without LLM tokens
---@param path string
---@param lines string[]
---@return { imports: string[], exports: string[], responsibility: string }
function M.extract_structure(path, lines)
	local imports, exports = {}, {}
	local seen_imp, seen_exp = {}, {}
	local ext = vim.fn.fnamemodify(path, ":e"):lower()
	local responsibility = ""

	local function add_imp(v)
		v = vim.trim(v or "")
		if v ~= "" and not seen_imp[v] and #imports < 12 then
			seen_imp[v] = true
			table.insert(imports, v)
		end
	end

	local function add_exp(v)
		v = vim.trim(v or "")
		if v ~= "" and not seen_exp[v] and #exports < 16 then
			seen_exp[v] = true
			table.insert(exports, v)
		end
	end

	for i, line in ipairs(lines) do
		if i <= 5 and responsibility == "" then
			local comment = line:match("^%s*[-#/*]+%s*(.+)")
			if comment and #comment > 8 and not comment:match("^!") then
				responsibility = comment:sub(1, 90)
			end
		end

		if ext == "lua" then
			local req = line:match([=[require%s*%(?%s*["']([^"']+)["']]=])
			if req then
				add_imp(req)
			end
			local fn = line:match("^%s*function%s+([%w_.:]+)%s*%(")
				or line:match("^%s*M%.([%w_]+)%s*=%s*function%s*%(")
			if fn and not fn:match("^local") then
				add_exp(fn)
			end
		elseif ext == "py" then
			local from_mod = line:match("^%s*from%s+([%w_.]+)%s+import")
			local imp_mod = line:match("^%s*import%s+([%w_.]+)")
			if from_mod then
				add_imp(from_mod)
			elseif imp_mod then
				add_imp(imp_mod)
			end
			local def = line:match("^def%s+([%w_]+)%s*%(") or line:match("^class%s+([%w_]+)")
			if def and not def:match("^_") then
				add_exp(def)
			end
		elseif ext == "js" or ext == "ts" or ext == "jsx" or ext == "tsx" then
			local from_p = line:match([=[from%s+["']([^"']+)["']]=]) or line:match([=[require%s*%(["']([^"']+)["']%)]=])
			if from_p then
				add_imp(from_p)
			end
			local exp = line:match("^%s*export%s+async%s+function%s+([%w_]+)")
				or line:match("^%s*export%s+function%s+([%w_]+)")
				or line:match("^%s*export%s+class%s+([%w_]+)")
				or line:match("^%s*export%s+const%s+([%w_]+)")
				or line:match("^%s*export%s+interface%s+([%w_]+)")
				or line:match("^%s*export%s+type%s+([%w_]+)")
			if exp then
				add_exp(exp)
			end
		elseif ext == "rs" then
			local use_m = line:match("^%s*use%s+([^;]+);")
			if use_m then
				add_imp(use_m)
			end
			local pub = line:match("^%s*pub%s+fn%s+([%w_]+)")
				or line:match("^%s*pub%s+struct%s+([%w_]+)")
				or line:match("^%s*pub%s+enum%s+([%w_]+)")
				or line:match("^%s*pub%s+trait%s+([%w_]+)")
			if pub then
				add_exp(pub)
			end
		elseif ext == "go" then
			local imp = line:match([[%s+"([^"]+)"]])
			if imp and i <= 40 then
				add_imp(imp)
			end
			local fn = line:match("^func%s+([A-Z][%w_]*)%s*%(")
				or line:match("^type%s+([A-Z][%w_]*)%s+")
			if fn then
				add_exp(fn)
			end
		end
	end

	if responsibility == "" then
		responsibility = string.format("%s module (%d lines)", ext ~= "" and ext or "text", #lines)
	end

	return {
		imports = imports,
		exports = exports,
		responsibility = responsibility,
	}
end

---Resolve an import specifier to a relative path inside the repository when possible
---@param root string
---@param from_rel string
---@param imp string
---@param known_files table<string, boolean>
---@return string|nil
function M.resolve_import(root, from_rel, imp, known_files)
	if not imp or imp == "" then
		return nil
	end
	local candidates = {}
	if imp:sub(1, 1) == "." then
		local base_dir = vim.fn.fnamemodify(from_rel, ":h")
		local joined = vim.fs.normalize(base_dir .. "/" .. imp)
		for _, suffix in ipairs({ "", ".ts", ".tsx", ".js", ".jsx", ".py", "/index.ts", "/index.js", "/__init__.py" }) do
			table.insert(candidates, joined .. suffix)
		end
	else
		local slash = imp:gsub("%.", "/")
		for _, prefix in ipairs({ "", "lua/", "src/" }) do
			for _, suffix in ipairs({ ".lua", ".py", ".rs", ".ts", ".js", "/init.lua", "/__init__.py" }) do
				table.insert(candidates, prefix .. slash .. suffix)
			end
		end
	end
	for _, cand in ipairs(candidates) do
		cand = cand:gsub("^%./", "")
		if known_files[cand] or vim.fn.filereadable(vim.fs.joinpath(root, cand)) == 1 then
			return cand
		end
	end
	return nil
end

---Compare two export lists to detect whether public interfaces changed
---@param prev_exports string[]
---@param next_exports string[]
---@return boolean
function M.exports_changed(prev_exports, next_exports)
	return not vim.deep_equal(prev_exports or {}, next_exports or {})
end

return M
