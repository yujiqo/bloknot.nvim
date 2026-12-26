local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local notes = require("bloknot.notes")

local root, messages
local notify, select, input = vim.notify, vim.ui.select, vim.ui.input

local function write(path, text, time)
	local full = root .. "/" .. path
	vim.fn.mkdir(vim.fs.dirname(full), "p")
	vim.fn.writefile(text or {}, full)
	if time then
		vim.uv.fs_utime(full, time, time)
	end
end

local function current()
	return vim.fs.relpath(root, vim.api.nvim_buf_get_name(0))
end

local function buffer_lines()
	return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			local temp = vim.fn.tempname()
			vim.fn.mkdir(temp .. "/my notes [1]", "p")
			root = vim.uv.fs_realpath(temp) .. "/my notes [1]"
			messages = {}
			vim.notify = function(message)
				table.insert(messages, message)
			end
			bloknot.setup({ root = root, auto_sync = false })
		end,
		post_case = function()
			vim.cmd("silent! %bwipeout!")
			vim.fn.delete(root, "rf")
			vim.notify, vim.ui.select, vim.ui.input = notify, select, input
		end,
	},
})

T["slug"] = function()
	eq(notes.slug("My first note"), "my-first-note")
	eq(notes.slug("  C++ / Rust: what's next?  "), "c-rust-what-s-next")
	eq(notes.slug("Привет, «Мир» — ещё"), "привет-мир-ещё")
	eq(notes.slug("日本語 🎉 ノート"), "日本語-ノート")
	eq(notes.slug("../../etc"), "etc")
	eq(notes.slug("🎉!"), "")
	eq(notes.slug(("語"):rep(200)), ("語"):rep(60))
end

T["new creates a note with a heading"] = function()
	vim.cmd("Bloknot new My  100% new | note")
	eq(current(), "notes/my-100-new-note.md")
	eq(buffer_lines(), { "# My  100% new | note", "", "" })
	eq(vim.api.nvim_win_get_cursor(0), { 3, 0 })
	vim.cmd("silent write")
	eq(vim.fn.filereadable(root .. "/notes/my-100-new-note.md"), 1)
end

T["new opens an existing note without changing it"] = function()
	write("notes/idea.md", { "old text" })
	vim.cmd("Bloknot new Idea!")
	eq(current(), "notes/idea.md")
	eq(buffer_lines(), { "old text" })
	eq(#messages, 1)
end

T["new asks for a title"] = function()
	vim.ui.input = function(_, callback)
		callback("Asked")
	end
	vim.cmd("Bloknot new")
	eq(current(), "notes/asked.md")
end

T["new rejects a title without letters"] = function()
	vim.cmd("Bloknot new !!!")
	eq(#messages, 1)
	eq(vim.api.nvim_buf_get_name(0), "")
end

T["today and yesterday"] = function()
	vim.cmd("Bloknot today")
	local today = current():match("^daily/(%d%d%d%d%-%d%d%-%d%d)%.md$")
	eq(today, os.date("%Y-%m-%d"))
	eq(buffer_lines(), { "# " .. today, "", "" })
	vim.cmd("Bloknot today")
	eq(buffer_lines(), { "# " .. today, "", "" })
	vim.cmd("silent write")
	vim.cmd("Bloknot yesterday")
	local yesterday = current():match("^daily/(%d%d%d%d%-%d%d%-%d%d)%.md$")
	eq(yesterday < today, true)
end

T["paths finds notes in any folder and skips hidden ones"] = function()
	for _, path in ipairs({ "top.md", "a/b/c/deep.md", ".git/x.md", "a/.trash/y.md", ".z.md" }) do
		write(path)
	end
	write("notes/image.png")
	local paths = notes.paths()
	table.sort(paths)
	eq(paths, { "a/b/c/deep.md", "top.md" })
end

T["title"] = function()
	write("a.md", { "", "# Heading one", "text" })
	write("b.md", { "---", "tags: x", "# comment", "---", "# After frontmatter" })
	write("c.md", { "text", "# Later heading" })
	write("d.md")
	eq(notes.title("a.md"), "Heading one")
	eq(notes.title("b.md"), "After frontmatter")
	eq(notes.title("c.md"), "c")
	eq(notes.title("d.md"), "d")
end

T["sorts by file date without git"] = function()
	write("old.md", {}, 1000)
	write("new.md", {}, 3000)
	write("middle.md", {}, 2000)
	eq(notes.sorted("edited"), {
		{ path = "new.md", time = 3000 },
		{ path = "middle.md", time = 2000 },
		{ path = "old.md", time = 1000 },
	})
end

T["visited lists only opened notes"] = function()
	write("seen.md")
	write("unseen.md")
	notes.open("seen.md")
	local visited = notes.sorted("visited")
	eq(#visited, 1)
	eq(visited[1].path, "seen.md")
end

T["random opens another note"] = function()
	write("a.md")
	write("b.md")
	notes.open("a.md")
	vim.cmd("Bloknot random")
	eq(current(), "b.md")
	vim.fn.delete(root .. "/a.md")
	vim.cmd("Bloknot random")
	eq(#messages, 1)
end

T["list without fzf-lua"] = function()
	write("a.md", { "# Title [12]" }, os.time({ year = 2026, month = 1, day = 2 }))
	vim.ui.select = function(items, opts, callback)
		eq(opts.format_item(items[1]), "  2026-01-02  Title [12]  a.md")
		callback(items[1])
	end
	vim.cmd("Bloknot list")
	eq(current(), "a.md")
end

T["search without fzf-lua"] = function()
	write("a.md", { "# A", "", "Большой Текст" })
	write("b.md", { "# B" })
	vim.ui.input = function(_, callback)
		callback("текст")
	end
	vim.ui.select = function(items, _, callback)
		eq(#items, 1)
		callback(items[1])
	end
	vim.cmd("Bloknot search")
	eq(current(), "a.md")
	eq(vim.api.nvim_win_get_cursor(0), { 3, 0 })
end

T["reports bad input"] = function()
	vim.cmd("Bloknot nope")
	vim.cmd("Bloknot list nope")
	vim.fn.delete(root, "rf")
	vim.cmd("Bloknot today")
	eq(#messages, 3)
end

T["completes commands"] = function()
	eq(vim.fn.getcompletion("Bloknot ran", "cmdline"), { "random" })
	eq(vim.fn.getcompletion("Bloknot list ", "cmdline"), { "created", "edited", "visited" })
	eq(vim.fn.getcompletion("Bloknot new li", "cmdline"), {})
end

return T
