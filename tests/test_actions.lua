local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local notes = require("bloknot.notes")
local pins = require("bloknot.pins")

local root, messages, question
local notify, input, confirm = vim.notify, vim.ui.input, vim.fn.confirm

local function write(path, text)
	local full = root .. "/" .. path
	vim.fn.mkdir(vim.fs.dirname(full), "p")
	notes.write(full, text)
end

local function read(path)
	return notes.read(root .. "/" .. path)
end

local function current()
	return vim.fs.relpath(root, vim.api.nvim_buf_get_name(0))
end

local function answer(choice)
	vim.fn.confirm = function(text)
		question = text
		return choice
	end
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			local temp = vim.fn.tempname()
			vim.fn.mkdir(temp, "p")
			root = vim.uv.fs_realpath(temp)
			messages, question = {}, nil
			vim.notify = function(message)
				table.insert(messages, message)
			end
			bloknot.setup({ root = root, auto_sync = false })
		end,
		post_case = function()
			vim.cmd("silent! %bwipeout!")
			vim.fn.delete(root, "rf")
			vim.notify, vim.ui.input, vim.fn.confirm = notify, input, confirm
		end,
	},
})

T["rename changes the file, the heading and every kind of link"] = function()
	write("notes/old [x].md", "# Old [x]\n\n[me](<old [x].md#old>) [top](#old)\n")
	write(
		"notes/a.md",
		"[Old \\[x\\]](old%20[x].md) и [Old \\[x\\]](./old%20[x].md#h) [mine](<old [x].md>)"
	)
	write("daily/b.md", "[r] and [other][r]\r\n\r\n[r]: ../notes/old%20[x].md 'title'\r\n")
	write("c.md", "[[old [x]]] [[a]] `[Old](notes/old%20[x].md)` [web](https://old.md)\n")
	write("d.md", "[abs](/notes/old%20[x].md)")
	notes.open("notes/old [x].md")
	vim.cmd("Bloknot rename Новая (заметка)")
	eq(current(), "notes/новая-заметка.md")
	eq(read("notes/old [x].md"), nil)
	eq(
		read("notes/новая-заметка.md"),
		"# Новая (заметка)\n\n[me](новая-заметка.md#old) [top](#old)\n"
	)
	eq(
		read("notes/a.md"),
		"[Новая (заметка)](новая-заметка.md) и [Новая (заметка)](новая-заметка.md#h) [mine](новая-заметка.md)"
	)
	eq(
		read("daily/b.md"),
		"[r] and [other][r]\r\n\r\n[r]: ../notes/новая-заметка.md 'title'\r\n"
	)
	eq(read("c.md"), "[[old [x]]] [[a]] `[Old](notes/old%20[x].md)` [web](https://old.md)\n")
	eq(read("d.md"), "[abs](notes/новая-заметка.md)")
	eq(
		messages,
		{ "bloknot: renamed to notes/новая-заметка.md, notes with updated links: 3" }
	)
	eq(vim.bo.modified, false)
	eq(vim.api.nvim_buf_get_lines(0, 0, 1, false), { "# Новая (заметка)" })
end

T["rename updates wikilinks"] = function()
	write("notes/old.md", "# Old\n")
	write("a.md", "[[old]] [[Old#h|text]] [[notes/old]]")
	notes.open("notes/old.md")
	vim.cmd("Bloknot rename New")
	eq(read("a.md"), "[[new]] [[new#h|text]] [[notes/new]]")
	write("daily/taken.md", "x")
	vim.cmd("Bloknot rename Taken")
	eq(read("a.md"), "[[notes/taken]] [[notes/taken#h|text]] [[notes/taken]]")
end

T["rename asks for a title and saves the note first"] = function()
	write("notes/old.md", "# Old\n")
	notes.open("notes/old.md")
	vim.api.nvim_buf_set_lines(0, -1, -1, false, { "unsaved" })
	vim.ui.input = function(opts, callback)
		eq(opts.default, "Old")
		callback(" New ")
	end
	vim.api.nvim_feedkeys(vim.keycode("<Space>nm"), "x", false)
	eq(read("notes/new.md"), "# New\nunsaved\n")
	vim.cmd("silent undo")
	eq(vim.api.nvim_buf_get_lines(0, 0, 1, false), { "# Old" })
end

T["rename can change only the heading"] = function()
	write("notes/same.md", "\n# Same\n")
	write("a.md", "[Same](notes/same.md) [[same]]")
	notes.open("notes/same.md")
	vim.cmd("Bloknot rename Same!")
	eq(read("notes/same.md"), "\n# Same!\n")
	eq(read("a.md"), "[Same!](notes/same.md) [[same]]")
end

T["rename keeps a note without a heading as it is"] = function()
	write("notes/old.md", "text\n\n# Not a title\n")
	notes.open("notes/old.md")
	vim.cmd("Bloknot rename New")
	eq(read("notes/new.md"), "text\n\n# Not a title\n")
end

T["rename doesn't overwrite another note"] = function()
	write("notes/old.md", "# Old\n")
	write("notes/taken.md", "# Taken\n")
	notes.open("notes/old.md")
	vim.cmd("Bloknot rename Taken")
	eq(#messages, 1)
	eq(read("notes/old.md"), "# Old\n")
	eq(read("notes/taken.md"), "# Taken\n")
end

T["rename stops if a note with a link is not saved"] = function()
	write("notes/old.md", "# Old\n")
	write("a.md", "[Old](notes/old.md)")
	notes.open("a.md")
	vim.api.nvim_buf_set_lines(0, -1, -1, false, { "typing" })
	notes.open("notes/old.md")
	vim.cmd("Bloknot rename New")
	eq(messages, { "bloknot: save a.md first, it links here" })
	eq(current(), "notes/old.md")
	eq(read("a.md"), "[Old](notes/old.md)")
end

T["rename reloads open notes, and going back still works"] = function()
	write("notes/old.md", "# Old\n")
	write("a.md", "[Old](notes/old.md)\n")
	notes.open("a.md")
	vim.cmd("Bloknot follow")
	vim.cmd("Bloknot rename New")
	vim.cmd("Bloknot back")
	eq(current(), "a.md")
	eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "[New](notes/new.md)" })
	vim.cmd("Bloknot follow")
	eq(current(), "notes/new.md")
end

T["rename works on a new note that isn't saved"] = function()
	vim.cmd("Bloknot new Draft")
	vim.cmd("Bloknot rename Final")
	eq(vim.startswith(read("notes/final.md"), "# Final\n"), true)
	eq(read("notes/draft.md"), nil)
end

T["delete"] = function()
	write("a.md", "[b](b.md)")
	write("b.md", "# B")
	notes.open("a.md")
	notes.open("b.md")
	vim.cmd("vsplit")
	vim.cmd("Bloknot pin")
	answer(2)
	vim.cmd("Bloknot delete")
	eq(read("b.md"), "# B")
	eq(question:match("not in git") ~= nil, true)
	eq(question:match("link here: 1") ~= nil, true)
	answer(1)
	vim.cmd("Bloknot delete")
	eq(read("b.md"), nil)
	eq(vim.fn.bufexists(root .. "/b.md"), 0)
	eq(#vim.api.nvim_list_wins(), 2)
	eq(current(), "a.md")
	eq(pins.read(), {})
	vim.cmd("only")
end

T["pin puts notes at the top of the list"] = function()
	write("new.md", "x")
	write("old.md", "x")
	vim.uv.fs_utime(root .. "/old.md", 1000, 1000)
	notes.open("old.md")
	vim.cmd("Bloknot pin")
	eq(notes.sorted("edited")[1].path, "old.md")
	eq(notes.sorted("created")[1].time >= notes.sorted("created")[2].time, true)
	eq(read(".bloknot/pins"), "old.md\n")
	eq(read(".bloknot/.gitattributes"), "pins merge=union\n")
	vim.cmd("Bloknot rename Older")
	eq(pins.read(), { ["older.md"] = true })
	vim.cmd("Bloknot pin")
	eq(pins.read(), {})
	vim.uv.fs_utime(root .. "/older.md", 1000, 1000)
	eq(notes.sorted("edited")[1].path, "new.md")
end

return T
