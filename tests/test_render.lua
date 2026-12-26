local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local render = require("bloknot.render")

local file
local plain = false

local function wait()
	-- Rendering of a new buffer is scheduled.
	vim.wait(50, function()
		return false
	end)
	vim.cmd.redraw()
end

local function open(text)
	vim.fn.writefile(vim.split(text, "\n"), file)
	vim.cmd.edit(file)
	wait()
end

local function screen(row)
	local cells = {}
	for col = 1, vim.o.columns do
		table.insert(cells, vim.fn.screenstring(row, col))
	end
	return (table.concat(cells):gsub("%s+$", ""))
end

local function screen_lines(count)
	return vim.tbl_map(screen, vim.fn.range(1, count))
end

local function toggle()
	plain = not plain
	render.toggle()
	wait()
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			local folder = vim.fn.tempname()
			vim.fn.mkdir(folder, "p")
			file = folder .. "/a.md"
			vim.cmd("filetype plugin on")
			vim.o.number = true
			vim.o.laststatus = 0
			bloknot.setup({ root = folder, auto_sync = false })
		end,
		post_case = function()
			if plain then
				toggle()
			end
			vim.cmd("stopinsert")
			vim.cmd("silent! %bwipeout!")
			vim.o.number = false
		end,
	},
})

T["renders blocks"] = function()
	open(table.concat({
		"#### Heading",
		"* one",
		"  - two",
		"- [ ] open",
		"- [x] done",
		"1. first",
		"",
		"> quote",
		"> > nested > x",
		"",
		"-",
		"",
		"```lua",
		"local x",
		"```",
		"end",
	}, "\n"))
	eq(screen_lines(16), {
		"Heading",
		"• one",
		"  • two",
		"☐ open",
		"☑ done",
		"1. first",
		"",
		"▎ quote",
		"▎ ▎ nested > x",
		"",
		"•",
		"",
		"lua",
		"local x",
		"",
		"end",
	})
end

T["headings have lines that show their level"] = function()
	open("# One\n## Two *x*\n### Three")
	eq(screen_lines(5), { "One", "━━━", "Two x", "─────", "Three" })
end

T["code has a background, but not the line after it"] = function()
	open("`a` b\n```lua\nx\n```\nend")
	local function background(row, col)
		local id = vim.fn.screenattr(row, col)
		return id ~= vim.fn.screenattr(5, 10)
	end
	eq(background(1, 1), true)
	eq(background(1, 3), false)
	eq(background(2, 10), true)
	eq(background(3, 10), true)
	eq(background(4, 10), false)
end

T["wrapped quotes and lists are aligned"] = function()
	local words = ("word "):rep(17) .. "end"
	open("> > " .. words .. "\n- " .. words)
	vim.wo.linebreak = true
	vim.cmd.redraw()
	eq(vim.startswith(screen(1), "▎ ▎ word"), true)
	eq(vim.startswith(screen(2), "▎ ▎ word"), true)
	eq(vim.startswith(screen(3), "• word"), true)
	eq(vim.startswith(screen(4), "  word"), true)
end

T["tables"] = function()
	open(table.concat({
		"text",
		"",
		"| Имя | n | c |",
		"| :-- | -: | :-: |",
		"| **b** [l](u.md) | 1 | `x` |",
		"| 日本 |  | a \\| b |",
		"| short |",
		"",
		"a | b",
		"--|--",
		"1 | 2",
	}, "\n"))
	eq(screen_lines(15), {
		"text",
		"",
		"┌───────┬───┬───────┐",
		"│ Имя   │ n │   c   │",
		"├───────┼───┼───────┤",
		"│ b l   │ 1 │   x   │",
		"│ 日本  │   │ a | b │",
		"│ short │   │       │",
		"└───────┴───┴───────┘",
		"",
		"┌───┬───┐",
		"│ a │ b │",
		"├───┼───┤",
		"│ 1 │ 2 │",
		"└───┴───┘",
	})
end

-- An 80 column window has space for 80 - 7 = 73 characters in two columns.
local WIDE = "| a | n |\n| - | -: |\n| " .. ("word "):rep(20) .. "[l](u.md) | 1 |\n| b | 22 |"
local WIDE_DRAWN = {
	"text",
	"┌" .. ("─"):rep(73) .. "┬────┐",
	"│ a" .. (" "):rep(71) .. "│  n │",
	"├" .. ("─"):rep(73) .. "┼────┤",
	"│ " .. ("word "):rep(14) .. "  │  1 │",
	"│ " .. ("word "):rep(6) .. "l" .. (" "):rep(41) .. "│    │",
	"│ b" .. (" "):rep(71) .. "│ 22 │",
	"└" .. ("─"):rep(73) .. "┴────┘",
	"end",
}

T["a table that doesn't fit gets wrapped cells"] = function()
	open("text\n" .. WIDE .. "\n\nend")
	WIDE_DRAWN[9] = ""
	-- It looks the same with the cursor on any of its lines.
	for line = 1, 7 do
		vim.api.nvim_win_set_cursor(0, { line, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
		wait()
		eq(screen_lines(9), WIDE_DRAWN)
	end
end

T["a wide table that prettier formatted has no gaps"] = function()
	local function row(text, number)
		return "| " .. text .. (" "):rep(110 - #text) .. " | " .. number .. " |"
	end
	open(table.concat({
		"text",
		row("a", "n"),
		"| " .. ("-"):rep(110) .. " | -: |",
		row(("word "):rep(20) .. "[l](u.md)", "1"),
		row("b", "22"),
		"",
		"end",
	}, "\n"))
	local expected = vim.list_slice(WIDE_DRAWN, 1, 8)
	vim.list_extend(expected, { "", "end" })
	for line = 1, 7 do
		vim.api.nvim_win_set_cursor(0, { line, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
		wait()
		eq(screen_lines(10), expected)
	end
end

T["a wide table fits into the smallest window"] = function()
	open("text\n\n" .. WIDE .. "\n\nend")
	vim.cmd("vsplit")
	wait()
	eq(vim.startswith(screen(3), "┌─"), true)
	vim.cmd("only")
end

T["a table with too many columns for the window stays as code"] = function()
	open((("| aaaaaaaa "):rep(20) .. "|\n") .. ("| - "):rep(20) .. "|")
	eq(vim.startswith(screen(1), "| aaaaaaaa |"), true)
end

T["the view is the same after insert mode"] = function()
	open("text\n\n" .. WIDE .. "\n\nend")
	vim.api.nvim_win_set_cursor(0, { 6, 0 })
	vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
	wait()
	local before = screen_lines(12)
	vim.api.nvim_feedkeys(vim.keycode("i<Esc>"), "tx", false)
	wait()
	eq(screen_lines(12), before)
end

-- Presses keys and returns the screen as it is before the mode ends.
local function screen_after(keys)
	local seen
	vim.keymap.set({ "i", "x" }, "<F2>", function()
		wait()
		seen = screen_lines(5)
	end)
	vim.api.nvim_feedkeys(vim.keycode(keys .. "<F2><Esc>"), "tx", false)
	vim.keymap.del({ "i", "x" }, "<F2>")
	return seen
end

T["insert and visual mode show the markdown code"] = function()
	local text = { "# A", "| **a** | b |", "| - | - |", "> quote", "- [ ] x" }
	open(table.concat(text, "\n"))
	local rendered = screen_lines(5)
	eq(rendered[1], "A")
	for _, keys in ipairs({ "A", "R", "v", "V", "<C-v>" }) do
		eq(screen_after(keys), text)
		wait()
		eq(screen_lines(5), rendered)
	end
end

T["the cursor stays in place when the view changes"] = function()
	local lines = {}
	for _ = 1, 40 do
		vim.list_extend(lines, { "# Heading", "| a |", "| - |", "| b |", "" })
	end
	open(table.concat(lines, "\n"))
	vim.api.nvim_win_set_cursor(0, { 101, 0 })
	vim.cmd("normal! zz")
	wait()
	local before = vim.fn.winline()
	local inside
	vim.keymap.set("x", "<F2>", function()
		inside = vim.fn.winline()
	end)
	vim.api.nvim_feedkeys(vim.keycode("v<F2><Esc>"), "tx", false)
	vim.keymap.del("x", "<F2>")
	eq(math.abs(inside - before) <= 1, true)
	eq(math.abs(vim.fn.winline() - before) <= 1, true)
end

T["renders links and keeps brackets of normal text"] = function()
	open("[a](x.md) ![img](i.png) [[note]] [[note|text]]\n[r] [ref][r] [TODO] arr[0]\n\n[r]: x.md")
	eq(screen_lines(2), { "a img note text", "r ref [TODO] arr[0]" })
end

T["toggle shows the markdown code"] = function()
	local text = "# Heading\n- [ ] [a](x.md)\n```lua\nx\n```"
	open(text)
	eq(screen(1), "Heading")
	toggle()
	eq(screen_lines(5), vim.split(text, "\n"))
	toggle()
	eq(screen(1), "Heading")
end

T["line numbers are off only in markdown files"] = function()
	open("# Heading")
	eq(vim.wo.number, false)
	toggle()
	eq(vim.wo.number, false)
	vim.cmd.edit(vim.fn.tempname() .. ".txt")
	eq(vim.wo.number, true)
	eq(vim.wo.conceallevel, 0)
end

T["wins over options set by the user's config"] = function()
	local id = vim.api.nvim_create_autocmd("FileType", {
		pattern = "markdown",
		command = "setlocal conceallevel=0 number",
	})
	open("# Heading")
	vim.api.nvim_del_autocmd(id)
	eq(screen(1), "Heading")
end

T["updates after changes"] = function()
	open("- one")
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { "- [ ] one", "text" })
	vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
	wait()
	eq(screen_lines(2), { "☐ one", "text" })
end

T["leaves windows that only show markdown alone"] = function()
	local buffer = vim.api.nvim_create_buf(false, true)
	vim.bo[buffer].filetype = "markdown"
	vim.api.nvim_set_current_buf(buffer)
	vim.wo.number = true
	wait()
	eq(vim.wo.number, true)
end

return T
