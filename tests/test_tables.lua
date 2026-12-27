local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")

local folder

local function text()
	return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

-- Opens markdown, presses keys and returns the text after that. The cursor starts at
-- "^", which is removed.
local function press(before, keys)
	vim.cmd("silent! %bwipeout!")
	local lines = vim.split(before, "\n")
	local row, col = 1, 0
	for number, line in ipairs(lines) do
		local found = line:find("^", 1, true)
		if found then
			row, col = number, found - 1
			lines[number] = line:sub(1, found - 1) .. line:sub(found + 1)
		end
	end
	vim.fn.writefile(lines, folder .. "/a.md")
	vim.cmd.edit(folder .. "/a.md")
	vim.api.nvim_win_set_cursor(0, { row, col })
	vim.api.nvim_feedkeys(vim.keycode(keys), "tx", false)
	return text()
end

local T = MiniTest.new_set({
	hooks = {
		pre_once = function()
			vim.cmd("filetype plugin on")
		end,
		pre_case = function()
			folder = vim.fn.tempname()
			vim.fn.mkdir(folder, "p")
			-- The files are not in the notes folder, because editing works everywhere.
			bloknot.setup({ root = vim.fn.tempname(), auto_sync = false })
			vim.fn.mkdir(bloknot.config.root, "p")
		end,
		post_case = function()
			vim.cmd("silent! %bwipeout!")
		end,
	},
})

local SMALL = "| a   | b   |\n| --- | --- |\n| c   | d   |"

T["creates a table"] = function()
	local empty = "|     |     |\n| --- | --- |\n|     |     |"
	eq(press("^", "<Space>mt"), empty)
	eq(press("a^", "<Space>mt"), "a\n\n" .. empty)
	eq(press("a\n^\nb", "<Space>mt"), "a\n\n" .. empty .. "\n\nb")
	eq(press("> a^", "<Space>mt"), "> a\n>\n> |     |     |\n> | --- | --- |\n> |     |     |")
	eq(press("^", "<Space>mta<Tab>b<Tab>c<Tab>d"), "| a   | b   |\n| --- | --- |\n| c   | d    |")
	eq(press("^", "<Space>mta<Tab>b<Tab>c<Tab>d<Esc>u"), "")
	eq(press(SMALL:gsub("c", "^c"), "<Space>mt"), SMALL)
end

T["tab goes through the cells"] = function()
	eq(
		press("|^a|b|\n|-|-|\n|c|d|", "a<Tab>x<Tab>y"),
		"| a   | bx  |\n| --- | --- |\n| cy   | d   |"
	)
	eq(press("|a|b|\n|-|-|\n|^c|d|", "a<S-Tab>x"), "| a   | bx   |\n| --- | --- |\n| c   | d   |")
	eq(press("|^a|b|\n|-|-|", "a<S-Tab>x"), "| ax   | b   |\n| --- | --- |")
	eq(press("|a|b|\n|-|-|\n|c|^d|", "a<Tab>x"), SMALL .. "\n| x    |     |")
	eq(press("a^", "a<Tab>b"), "a   b")
end

T["enter goes through the rows"] = function()
	eq(press("|a|^b|\n|-|-|\n|c|d|", "a<CR>x"), "| a   | b   |\n| --- | --- |\n| c   | dx   |")
	eq(press("|a|b|\n|-|-|\n|c|^d|", "a<CR>x"), SMALL .. "\n| x    |     |")
	eq(press("|a|b|\n|-|-|\n|c|^d|", "a<CR><CR>x"), SMALL .. "\n\nx")
	eq(
		press("> |a|b|\n> |-|-|\n> |c|^d|", "a<CR><CR>x"),
		"> " .. SMALL:gsub("\n", "\n> ") .. "\n>\n> x"
	)
end

T["o and O add rows"] = function()
	eq(press("|a|b|\n|-|-|\n|^c|d|", "ox"), SMALL .. "\n| x    |     |")
	local above = "| a   | b   |\n| --- | --- |\n| x    |     |\n| c   | d   |"
	eq(press("|a|b|\n|-|-|\n|^c|d|", "Ox"), above)
	eq(press("|^a|b|\n|-|-|\n|c|d|", "ox"), above)
	eq(press("|a|b|\n|^-|-|\n|c|d|", "Ox"), above)
	eq(press("|^a|b|\n|-|-|", "Ox"), "x\n|a|b|\n|-|-|")
	eq(press("|a|b|\n|-|-|\n|^c|d|", "ox<Esc>u"), "|a|b|\n|-|-|\n|c|d|")
end

T["adds and deletes columns"] = function()
	eq(
		press("|a|b|\n|-|-:|\n|^c|d|", "<Space>mlx"),
		"| a   | x    |   b |\n| --- | --- | --: |\n| c   |     |   d |"
	)
	eq(
		press("|a|b|\n|-|-|\n|^c|d|", "<Space>mhx"),
		"| x    | a   | b   |\n| --- | --- | --- |\n|     | c   | d   |"
	)
	eq(press("|a|b|\n|-|-|\n|^c|d|", "<Space>mdx"), "| b   |\n| --- |\n|    |")
	eq(press("|a|\n|-|\n|^c|", "<Space>md"), "|a|\n|-|\n|c|")
	eq(press("te^xt", "<Space>md<Space>ma<Space>ml"), "text")
end

T["changes the alignment"] = function()
	local before = "|a|b|\n|-|-|\n|long text|^d|"
	eq(press(before, "<Space>ma"), "| a         |  b  |\n| --------- | :-: |\n| long text |  d  |")
	eq(
		press(before, "<Space>ma<Space>max"),
		"| a         |   b |\n| --------- | --: |\n| long text |    |"
	)
	eq(
		press(before, "<Space>ma<Space>ma<Space>ma"),
		"| a         | b   |\n| --------- | --- |\n| long text | d   |"
	)
end

T["keeps all text of unusual tables"] = function()
	eq(
		press("a | b\n--- | ---\n^x \\| y | `z\\|` | more\nя", "<Space>ma"),
		"|   a    | b     |      |\n| :----: | ----- | ---- |\n| x \\| y | `z\\|` | more |\nя"
	)
	eq(
		press("- | ^日本 | b |\n  | - | - |\n  | привет |", "<Space>ma"),
		"- |  日本  | b   |\n  | :----: | --- |\n  | привет |     |"
	)
	local code = "```\n|a|b|\n|-|-|\n|^c|d|\n```"
	eq(press(code, "<Space>ma"), (code:gsub("%^", "")))
	eq(press("a | b^", "A<CR>c"), "a | b\nc")
end

return T
