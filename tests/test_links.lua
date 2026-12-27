local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local links = require("bloknot.links")
local notes = require("bloknot.notes")

local root, messages, opened
local notify, select, open = vim.notify, vim.ui.select, vim.ui.open

local function write(path, text)
	local full = root .. "/" .. path
	vim.fn.mkdir(vim.fs.dirname(full), "p")
	vim.fn.writefile(vim.split(text, "\n"), full)
end

local function current()
	return vim.fs.relpath(root, vim.api.nvim_buf_get_name(0))
end

-- Opens a note with the cursor on the first match of a pattern.
local function open_at(path, pattern)
	notes.open(path)
	vim.api.nvim_win_set_cursor(0, { 1, 0 })
	vim.fn.search(pattern, "c")
end

local function press(keys)
	vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
end

local function pick(path)
	vim.ui.select = function(items, _, callback)
		for _, item in ipairs(items) do
			if item.path == path then
				return callback(item)
			end
		end
		error("not in the list: " .. path)
	end
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			local temp = vim.fn.tempname()
			vim.fn.mkdir(temp, "p")
			root = vim.uv.fs_realpath(temp)
			messages, opened = {}, {}
			vim.notify = function(message)
				table.insert(messages, message)
			end
			vim.ui.open = function(target)
				table.insert(opened, target)
			end
			bloknot.setup({ root = root, auto_sync = false })
		end,
		post_case = function()
			vim.cmd("silent! %bwipeout!")
			vim.fn.delete(root, "rf")
			vim.notify, vim.ui.select, vim.ui.open = notify, select, open
		end,
	},
})

T["parse finds every kind of link and skips code"] = function()
	local text = table.concat({
		"[a](x%20y.md#h 'title') [b](<c d.md>) ![i](i.png) <https://a.b>",
		"[[Wiki#H|alias]] [ref][R] [r] [r][] [none]",
		"- [ ] task `[no](no.md)` [t](t.md)",
		"```",
		"[no](no.md)",
		"```",
		"[r]: ref.md",
	}, "\n")
	local targets = vim.tbl_map(function(link)
		return link.target
	end, links.parse(text))
	table.sort(targets)
	eq(targets, {
		"Wiki#H|alias",
		"c d.md",
		"https://a.b",
		"i.png",
		"ref.md",
		"ref.md",
		"ref.md",
		"t.md",
		"x%20y.md#h",
	})
end

T["relative"] = function()
	eq(links.relative("/n/notes/a.md", "/n/notes/b.md"), "b.md")
	eq(links.relative("/n/daily/a.md", "/n/notes/b.md"), "../notes/b.md")
	eq(links.relative("/n/a.md", "/n/x/y/b.md"), "x/y/b.md")
	eq(links.relative("/n/x/y/a.md", "/n/b.md"), "../../b.md")
	eq(links.relative("/n/a.md", "/n/привет (1) 5%.md"), "привет%20%281%29%205%25.md")
end

T["follow and back"] = function()
	write("notes/a.md", "# A\n\nsee [b](../daily/b%20c.md) here")
	write("daily/b c.md", "# B\n\n[top](/top)")
	write("top.md", "# Top")
	open_at("notes/a.md", "\\[b")
	press("<CR>")
	eq(current(), "daily/b c.md")
	vim.fn.search("top")
	press("<CR>")
	eq(current(), "top.md")
	press("<BS>")
	eq(current(), "daily/b c.md")
	press("<BS>")
	eq(current(), "notes/a.md")
	eq(vim.api.nvim_win_get_cursor(0), { 3, 4 })
	press("<BS>")
	eq(#messages, 1)
end

T["follow wikilinks"] = function()
	write("a.md", "[[my note|x]] [[deep/My Note.md]] [[missing]]")
	write("deep/My Note.md", "x")
	for _, pattern in ipairs({ "my note", "deep" }) do
		open_at("a.md", pattern)
		press("<CR>")
		eq(current(), "deep/My Note.md")
	end
	open_at("a.md", "missing")
	press("<CR>")
	eq(current(), "a.md")
	eq(#messages, 1)
end

T["follow a link to a heading"] = function()
	write("a.md", "[1](b.md#whats-new-в-c--rust) [2](b.md#nope) [[b#What's new в C++ / Rust]]")
	write(
		"b.md",
		"# B\n\n```\n# What's new в C++ / Rust\n```\n\n## What's new в C++ / Rust\n\n[up](#b)"
	)
	open_at("a.md", "1")
	press("<CR>")
	eq(vim.api.nvim_win_get_cursor(0), { 7, 0 })
	vim.fn.search("up")
	press("<CR>")
	eq(vim.api.nvim_win_get_cursor(0), { 1, 0 })
	press("<BS>")
	eq(vim.api.nvim_win_get_cursor(0)[1], 9)
	open_at("a.md", "What")
	press("<CR>")
	eq(vim.api.nvim_win_get_cursor(0), { 7, 0 })
	eq(messages, {})
	open_at("a.md", "2")
	press("<CR>")
	eq(current(), "b.md")
	eq(#messages, 1)
end

T["follow opens web links and other files outside Neovim"] = function()
	write("a.md", "[w](https://a.b/c_(d)) see https://x.y/z. ![i](i.png)")
	write("i.png", "")
	for _, pattern in ipairs({ "w", "x\\.y", "i\\](i" }) do
		open_at("a.md", pattern)
		press("<CR>")
	end
	eq(opened, { "https://a.b/c_(d)", "https://x.y/z", root .. "/i.png" })
	eq(current(), "a.md")
end

T["enter without a link moves down"] = function()
	write("a.md", "one\n  two")
	open_at("a.md", "one")
	press("<CR>")
	eq(vim.api.nvim_win_get_cursor(0), { 2, 2 })
end

T["link adds a link after the cursor"] = function()
	write("notes/b.md", "# Заметка [1]")
	write("daily/a.md", "см  дальше")
	open_at("daily/a.md", " ")
	pick("notes/b.md")
	press("<Space>nk")
	eq(vim.api.nvim_get_current_line(), "см [Заметка \\[1\\]](../notes/b.md) дальше")
	open_at("daily/a.md", "Зам")
	press("<CR>")
	eq(current(), "notes/b.md")
end

T["link uses the selected text"] = function()
	write("b.md", "# B")
	write("a.md", "один два три")
	pick("b.md")
	open_at("a.md", "два")
	press("ve<Space>nk")
	eq(vim.api.nvim_get_current_line(), "один [два](b.md) три")
	eq(vim.fn.mode(), "n")
	open_at("a.md", "три")
	press("veo<Space>nk")
	eq(vim.api.nvim_get_current_line(), "один [два](b.md) [три](b.md)")
end

T["link rejects a selection on two lines"] = function()
	write("a.md", "one\ntwo")
	open_at("a.md", "one")
	press("Vj<Space>nk")
	eq(#messages, 1)
	eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "one", "two" })
end

T["the current note is not offered"] = function()
	write("a.md", "a")
	open_at("a.md", "a")
	press("<Space>nk")
	eq(messages, { "bloknot: no files found" })
end

T["backlinks"] = function()
	write("notes/a.md", "# A\n\n[self](a.md)")
	write("notes/b.md", "x\n\n  [one](a.md) [two](./a.md#a)")
	write("daily/c.md", "[[A]]\n`[code](../notes/a.md)`")
	write("daily/d.md", "[web](https://a.md) [other](a.md)")
	open_at("notes/a.md", "A")
	local found
	vim.ui.select = function(items, _, callback)
		found = vim.tbl_map(function(item)
			return item.path .. ":" .. item.line
		end, items)
		for _, item in ipairs(items) do
			if item.path == "notes/b.md" then
				callback(item)
			end
		end
	end
	press("<Space>nb")
	table.sort(found)
	eq(found, { "daily/c.md:1", "notes/b.md:3" })
	eq(current(), "notes/b.md")
	eq(vim.api.nvim_win_get_cursor(0), { 3, 2 })
	press("<Space>nb")
	eq(messages, { "bloknot: no notes link here" })
end

T["link keys are only in notes"] = function()
	local other = vim.fn.tempname() .. ".md"
	vim.cmd.edit(other)
	eq(vim.fn.maparg("<CR>", "n"), "")
	write("a.md", "a")
	open_at("a.md", "a")
	eq(vim.fn.maparg("<CR>", "n") ~= "", true)
	vim.cmd("Bloknot new Fresh")
	eq(vim.fn.maparg("<CR>", "n") ~= "", true)
end

return T
