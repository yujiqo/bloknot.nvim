local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local notes = require("bloknot.notes")

local defaults = vim.deepcopy(bloknot.config)
local root

local function setup(opts)
	bloknot.config = vim.deepcopy(defaults)
	bloknot.setup(vim.tbl_extend("force", { root = root, auto_sync = false }, opts))
end

local function open(text)
	vim.fn.writefile({ text }, root .. "/a.md")
	vim.cmd.edit(root .. "/a.md")
	vim.wait(50, function()
		return false
	end)
end

local function current()
	return vim.fs.relpath(bloknot.config.root, vim.api.nvim_buf_get_name(0))
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			root = vim.fn.tempname()
			vim.fn.mkdir(root, "p")
			vim.cmd("filetype plugin on")
		end,
		post_case = function()
			setup({})
			vim.cmd("silent! %bwipeout!")
			vim.o.number = false
		end,
	},
})

T["folders for new notes"] = function()
	setup({ folders = { notes = "", daily = "/journal/days/" } })
	notes.new("My idea")
	eq(current(), "my-idea.md")
	notes.daily(0)
	eq(current(), "journal/days/" .. os.date("%Y-%m-%d") .. ".md")
	eq(notes.new_path("assets", "a.webp"), "assets/a.webp")
end

T["line numbers"] = function()
	vim.o.number = true
	setup({})
	open("text")
	eq(vim.wo.number, false)
	vim.cmd("silent! %bwipeout!")
	setup({ line_numbers = true })
	open("text")
	eq(vim.wo.number, true)
end

T["notes can open as markdown code"] = function()
	setup({ render = false })
	open("# text")
	eq(vim.wo.conceallevel, 0)
	require("bloknot.render").toggle()
	eq(vim.wo.conceallevel, 2)
end

T["checkhealth"] = function()
	setup({})
	open("text")
	vim.cmd("silent checkhealth bloknot")
	local report = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
	eq(report:find(bloknot.config.root .. " has 1 notes", 1, true) ~= nil, true)
	eq(report:find("the notes folder is not a git repo", 1, true) ~= nil, true)
	vim.cmd("silent! %bwipeout!")

	setup({ root = root .. "/missing" })
	vim.cmd("silent checkhealth bloknot")
	report = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
	eq(report:find("the notes folder doesn't exist", 1, true) ~= nil, true)
end

return T
