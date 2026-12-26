local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")

local folder

local function text()
	return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

-- Opens markdown, presses keys and returns the text after that. The cursor starts at
-- "|", which is removed.
local function press(before, keys)
	vim.cmd("silent! %bwipeout!")
	local lines = vim.split(before, "\n")
	local row, col = 1, 0
	for number, line in ipairs(lines) do
		local found = line:find("|", 1, true)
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

local function under_cursor()
	local position = vim.api.nvim_win_get_cursor(0)
	return vim.fn.matchstr(vim.api.nvim_get_current_line(), ".", position[2])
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

T["styles the word under the cursor"] = function()
	eq(press("один д|ва три", "<Space>mb"), "один **два** три")
	eq(under_cursor(), "в")
	eq(press("one t|wo", "<Space>mi"), "one _two_")
	eq(press("one t|wo", "<Space>ms"), "one ~~two~~")
	eq(press("one t|wo", "<Space>mc"), "one `two`")
	eq(press("one| two", "<Space>mb"), "one two")
end

T["removes a style from anywhere inside it"] = function()
	eq(press("a **bold |text** b", "<Space>mb"), "a bold text b")
	eq(under_cursor(), "t")
	eq(press("a __b|old__", "<Space>mb"), "a bold")
	eq(press("a |**bold**", "<Space>mb"), "a bold")
	eq(press("a _b|_ c", "<Space>mi"), "a b c")
	eq(press("a ~~b c|~~", "<Space>ms"), "a b c")
	eq(press("a `` c`|d ``", "<Space>mc"), "a c`d")
	eq(press("***b|oth***", "<Space>mb"), "*both*")
	eq(press("***b|oth***", "<Space>mi"), "**both**")
	eq(press("**two\nli|nes**", "<Space>mb"), "two\nlines")
end

T["styles a selection"] = function()
	eq(press("one |two three", "ve<Space>mb"), "one **two** three")
	eq(press("one |two three", "v$<Space>mb"), "one **two three**")
	eq(press("one| two three", "vee<Space>mb"), "one **two three**")
	eq(press("|раз два", "ve<Space>mc"), "`раз` два")
	eq(press("|a`b", "v$<Space>mc"), "`` a`b ``")
	eq(press("w|or|d", "vl<Space>mi"), "w*or*|d")
end

T["a selection keeps list markers and headings out"] = function()
	eq(
		press("|- one\n  1. [ ] two\n\n> three\n# four", "VG<Space>mb"),
		"- **one**\n  1. [ ] **two**\n\n> **three**\n# **four**"
	)
	eq(press("|- **one**\n- **two**", "VG<Space>mb"), "- one\n- two")
end

T["a selection with styled parts gets one style"] = function()
	eq(press("|a **b** c **d** e", "V<Space>mb"), "**a b c d e**")
	eq(press("a **|b c d**", "ve<Space>mb"), "a b c d")
end

T["styles can be undone in one step"] = function()
	eq(press("|a **b** c", "V<Space>mb<Esc>u"), "a **b** c")
end

-- Upper case shows which text is selected.
T["the text stays selected"] = function()
	eq(press("one |two three", "ve<Space>mbU"), "one **TWO** three")
	eq(press("один |два три", "ve<Space>mbU"), "один **ДВА** три")
	eq(press("one tw|o three", "vb<Space>mbU"), "one **TWO** three")
	eq(press("one |two three", "ve<Space>mb<Space>miU"), "one **_TWO_** three")
	eq(press("one |two three", "ve<Space>mb<Space>mbU"), "one TWO three")
	eq(press("one **|two** three", "ve<Space>mbU"), "one TWO three")
	eq(press("|- a\n- b\n- c", "Vj<Space>mb<Space>mxU"), "- [ ] **A**\n- [ ] **B**\n- c")
	eq(press("|- a\n- b\n- c", "Vj<Space>mx<Space>mxU"), "- [X] A\n- [X] B\n- c")
	eq(press("a\nb|\nc", "Vk<Space>mbd"), "c")
	eq(press("|aa x\nbb x", "<C-v>jl<Space>mbU"), "**AA** x\n**BB** x")
end

T["code on several lines makes a code block"] = function()
	eq(press("a\n|b\n\nc\nd", "Vjj<Space>mc"), "a\n```\nb\n\nc\n```\nd")
	eq(press("a\n|b\nc\nd", "Vj<Space>mcU"), "a\n```\nB\nC\n```\nd")
	eq(press("a\n|b\nc\nd", "Vj<Space>mc<Space>mcU"), "a\nB\nC\nd")
	eq(press("on|e\ntwo", "vj<Space>mc"), "```\none\ntwo\n```")
	eq(press("|  a\n    b", "Vj<Space>mc"), "```\n  a\n    b\n```")
	eq(press("> |a\n> b", "Vj<Space>mc"), "> ```\n> a\n> b\n> ```")
	eq(press("- x\n\n  |a\n    b", "Vj<Space>mc"), "- x\n\n  ```\n  a\n    b\n  ```")
	eq(press("|```\na\n```", "VG<Space>mc"), "a")
	eq(press("|a\nb", "Vj<Space>mc<Esc>u"), "a\nb")
	eq(press("|a ``` b\nc", "Vj<Space>mc"), "````\na ``` b\nc\n````")
	eq(press("|a\nb", "<C-v>j<Space>mc"), "`a`\n`b`")
end

T["code removes a code block"] = function()
	eq(press("x\n```lua\n|a\nb\nc\n```\ny", "Vj<Space>mcU"), "x\nA\nB\nc\ny")
	eq(press("x\n|```lua\na\n```\ny", "Vjj<Space>mcU"), "x\nA\ny")
	eq(press("> ```\n> |a\n> b\n> ```", "Vj<Space>mc"), "> a\n> b")
	eq(press("```\n|a\nb", "Vj<Space>mc"), "a\nb")
end

T["checkbox"] = function()
	eq(press("- [ ] on|e", "<Space>mx"), "- [x] one")
	eq(press("  - [x] on|e", "<Space>mx"), "  - [ ] one")
	eq(press("> 1. [X] on|e", "<Space>mx"), "> 1. [ ] one")
	eq(press("- on|e", "<Space>mx"), "- [ ] one")
	eq(under_cursor(), "e")
	eq(press("on|e", "<Space>mx"), "- [ ] one")
	eq(press("|", "<Space>mx"), "")
	eq(press("# on|e", "<Space>mx"), "# one")
end

T["checkbox on several lines"] = function()
	eq(press("|- [x] a\ntext\n- [ ] b", "VG<Space>mx"), "- [x] a\ntext\n- [x] b")
	eq(press("|- [x] a\n- [x] b", "VG<Space>mx"), "- [ ] a\n- [ ] b")
	eq(press("|- a\n\nb", "VG<Space>mx"), "- [ ] a\n\n- [ ] b")
end

T["enter continues lists and quotes"] = function()
	eq(press("- one|", "A<CR>two"), "- one\n- two")
	eq(press("  * one|", "A<CR>two"), "  * one\n  * two")
	eq(press("- [x] one|", "A<CR>two"), "- [x] one\n- [ ] two")
	eq(press("> - one|", "A<CR>two"), "> - one\n> - two")
	eq(press("> one|", "A<CR>two"), "> one\n> two")
	eq(press("- one| two", "a<CR>"), "- one \n- two")
end

T["enter on an empty item ends the list"] = function()
	eq(press("- one|", "A<CR><CR>text"), "- one\ntext")
	eq(press("- [ ] one|", "A<CR><CR>text"), "- [ ] one\ntext")
	eq(press("> - one|", "A<CR><CR>text"), "> - one\n> text")
	eq(press("> one|", "A<CR><CR>text"), "> one\ntext")
end

T["enter numbers the list"] = function()
	eq(
		press("1. a|\n2. b\n   - x\n\n3. c\n\ntext\n\n1. d", "A<CR>new"),
		"1. a\n2. new\n3. b\n   - x\n\n4. c\n\ntext\n\n1. d"
	)
	eq(press("9) a|", "A<CR>b"), "9) a\n10) b")
	eq(press("1. a\n1. b|\n1. c", "A<CR>new"), "1. a\n1. b\n1. new\n1. c")
end

T["o and O start a new item"] = function()
	eq(press("- o|ne", "otwo"), "- one\n- two")
	eq(press("- o|ne", "Otwo"), "- two\n- one")
	eq(press("  - [x] o|ne", "otwo"), "  - [x] one\n  - [ ] two")
	eq(press("> o|ne", "otwo"), "> one\n> two")
	eq(press("> - o|ne", "Otwo"), "> - two\n> - one")
end

T["o and O number the list"] = function()
	eq(press("1. a|\n2. b", "onew"), "1. a\n2. new\n3. b")
	eq(press("1. a\n2. b|\n3. c", "Onew"), "1. a\n2. new\n3. b\n4. c")
	eq(press("|1. a", "Onew"), "1. new\n2. a")
	eq(press("1. a\n1. b|", "Onew"), "1. a\n1. new\n1. b")
end

T["o and O are undone in one step"] = function()
	eq(press("1. a|\n2. b", "onew<Esc>u"), "1. a\n2. b")
	eq(press("1. a|\n2. b", "Onew<Esc>u"), "1. a\n2. b")
end

T["o and O are normal in other places"] = function()
	eq(press("te|xt", "omore"), "text\nmore")
	eq(press("te|xt", "Omore"), "more\ntext")
	eq(press("te|xt", "2omore<Esc>"), "text\nmore\nmore")
	eq(press("```\n- o|ne\n```", "ox"), "```\n- one\nx\n```")
end

T["enter is normal in other places"] = function()
	eq(press("text|", "A<CR>more"), "text\nmore")
	eq(press("|- one", "i<CR>"), "\n- one")
	eq(press("```\n- one|\n```", "A<CR>x"), "```\n- one\nx\n```")
	eq(press("a-b|", "A<CR>x"), "a-b\nx")
end

return T
