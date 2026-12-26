local bloknot = require("bloknot")

local M = {}

local function file(name)
	return vim.fs.joinpath(bloknot.config.root, ".bloknot", name)
end

-- Set of pinned paths, relative to the root.
function M.read()
	local pins = {}
	if vim.fn.filereadable(file("pins")) == 1 then
		for _, path in ipairs(vim.fn.readfile(file("pins"))) do
			if path ~= "" then
				pins[path] = true
			end
		end
	end
	return pins
end

local function write(pins)
	local paths = vim.tbl_keys(pins)
	table.sort(paths)
	vim.fn.mkdir(vim.fs.dirname(file("pins")), "p")
	vim.fn.writefile(paths, file("pins"))
	-- When two machines change the list, git keeps the lines from both.
	vim.fn.writefile({ "pins merge=union" }, file(".gitattributes"))
end

-- Returns true if the note is pinned now.
function M.toggle(path)
	local pins = M.read()
	pins[path] = not pins[path] or nil
	write(pins)
	return pins[path] == true
end

-- Without a new path, the pin is removed.
function M.move(old, new)
	local pins = M.read()
	if pins[old] then
		pins[old] = nil
		if new then
			pins[new] = true
		end
		write(pins)
	end
end

return M
