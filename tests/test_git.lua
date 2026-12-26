local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local git = require("bloknot.git")

local T = MiniTest.new_set()

-- Each entry is one commit: { time, status, path, status, path, ... }.
local function parse(...)
	local log = ""
	for _, entry in ipairs({ ... }) do
		log = log .. "\1" .. entry[1] .. "\0"
		if entry[2] then
			log = log .. "\n" .. table.concat(entry, "\0", 2) .. "\0"
		end
	end
	return git.parse_log(log)
end

T["uses the first and last change of a note"] = function()
	local dates = parse({ 30, "M", "a.md" }, { 20 }, { 10, "A", "a.md", "A", "b.md" })
	eq(dates["a.md"], { created = 10, edited = 30 })
	eq(dates["b.md"], { created = 10, edited = 10 })
end

T["follows renames without counting them as edits"] = function()
	local dates = parse(
		{ 30, "R100", "b.md", "c.md" },
		{ 20, "R090", "a.md", "b.md" },
		{ 10, "A", "a.md" }
	)
	eq(dates["c.md"], { created = 10, edited = 20 })
end

T["follows two renames made together"] = function()
	local dates = parse(
		{ 30, "R100", "a.md", "b.md", "R100", "b.md", "c.md" },
		{ 20, "A", "b.md" },
		{ 10, "A", "a.md" }
	)
	eq(dates["b.md"], { created = 10, edited = 10 })
	eq(dates["c.md"], { created = 20, edited = 20 })
end

T["ignores a deleted note with the same path"] = function()
	local dates = parse({ 30, "A", "a.md" }, { 20, "D", "a.md" }, { 10, "A", "a.md" })
	eq(dates["a.md"], { created = 30, edited = 30 })
end

T["ignores the history of a note that is deleted now"] = function()
	eq(parse({ 20, "D", "a.md" }, { 10, "A", "a.md" })["a.md"], {})
end

T["handles an empty log"] = function()
	eq(git.parse_log(""), {})
end

T["reads the history of this repo"] = function()
	eq(type(git.dates(vim.fn.getcwd())["LICENSE"].edited), "number")
end

return T
