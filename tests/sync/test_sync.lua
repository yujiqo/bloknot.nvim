-- Real syncs between throwaway repos: "here" and "there" are two machines that
-- share the bare repo "remote". Run with scripts/test-sync.sh.
local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local sync = require("bloknot.sync")

assert(vim.env.BLOKNOT_SYNC_TEST, "run scripts/test-sync.sh")

local base, here, there, remote, messages
local notify = vim.notify

local function git(root, ...)
	assert(vim.startswith(root, base .. "/"), "not a temp repo: " .. root)
	local result = vim.system({ "git", "-C", root, ... }, { text = true }):wait()
	assert(result.code == 0, result.stderr)
	return vim.trim(result.stdout)
end

local function write(root, path, text)
	local full = root .. "/" .. path
	vim.fn.mkdir(vim.fs.dirname(full), "p")
	vim.fn.writefile(vim.split(text, "\n"), full)
end

local function read(root, path)
	local full = root .. "/" .. path
	return vim.fn.filereadable(full) == 1 and table.concat(vim.fn.readfile(full), "\n") or nil
end

local function sync_at(root)
	bloknot.setup({ root = root, auto_sync = false })
	messages = {}
	sync.sync({ manual = true })
	local done = vim.wait(20000, function()
		return not sync.is_running()
	end, 10)
	assert(done, "sync didn't finish")
	return table.concat(messages, "\n")
end

-- Both machines start with this note.
local function share(path, text)
	write(here, path, text)
	eq(sync_at(here), "bloknot: synced")
	sync_at(there)
	eq(read(there, path), text)
end

local function conflict_copies(root)
	return vim.fn.globpath(root, "**/*.conflict-*", false, true)
end

local function is_clean(root)
	eq(git(root, "status", "--porcelain"), "")
	eq(vim.fn.filereadable(root .. "/.git/MERGE_HEAD"), 0)
	eq(vim.fn.filereadable(root .. "/.git/bloknot.lock"), 0)
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			local temp = vim.fn.tempname()
			vim.fn.mkdir(temp, "p")
			base = vim.uv.fs_realpath(temp)
			here, there, remote = base .. "/here", base .. "/there", base .. "/remote.git"
			for _, root in ipairs({ here, there, remote }) do
				vim.fn.mkdir(root)
			end
			git(remote, "init", "--quiet", "--bare")
			for _, root in ipairs({ here, there }) do
				git(root, "init", "--quiet")
				git(root, "remote", "add", "origin", remote)
			end
			-- "there" needs a first commit, like a real clone.
			write(there, "README.md", "notes")
			vim.notify = function(message)
				table.insert(messages, message)
			end
			sync_at(there)
			git(here, "pull", "--quiet", "origin", "main")
		end,
		post_case = function()
			vim.cmd("silent! %bwipeout!")
			vim.fn.delete(base, "rf")
			vim.notify = notify
		end,
	},
})

T["sends new, changed and deleted notes"] = function()
	share("notes/привет [1].md", "one")
	write(here, "notes/привет [1].md", "two")
	sync_at(here)
	eq(sync_at(there), "bloknot: synced, changed files received: 1")
	eq(read(there, "notes/привет [1].md"), "two")
	vim.fn.delete(here .. "/notes/привет [1].md")
	sync_at(here)
	sync_at(there)
	eq(read(there, "notes/привет [1].md"), nil)
	is_clean(here)
	is_clean(there)
end

T["joins changes in different notes"] = function()
	share("a.md", "a")
	write(here, "a.md", "a here")
	write(there, "b.md", "b there")
	sync_at(here)
	sync_at(there)
	sync_at(here)
	for _, root in ipairs({ here, there }) do
		eq(read(root, "a.md"), "a here")
		eq(read(root, "b.md"), "b there")
		eq(conflict_copies(root), {})
		is_clean(root)
	end
end

T["keeps both versions when the same line changed"] = function()
	share("a [x].md", "start")
	write(here, "a [x].md", "from here")
	write(there, "a [x].md", "from there")
	sync_at(there)
	local message = sync_at(here)
	eq(message:match("changed on two machines") ~= nil, true)
	eq(read(here, "a [x].md"), "from here")
	local copies = conflict_copies(here)
	eq(#copies, 1)
	eq(vim.fn.readfile(copies[1]), { "from there" })

	sync_at(there)
	eq(read(there, "a [x].md"), "from here")
	eq(#conflict_copies(there), 1)
	is_clean(here)
	is_clean(there)
end

T["keeps both versions of a note created on two machines"] = function()
	write(here, "daily/2026-01-01.md", "here")
	write(there, "daily/2026-01-01.md", "there")
	sync_at(there)
	sync_at(here)
	eq(read(here, "daily/2026-01-01.md"), "here")
	eq(vim.fn.readfile(conflict_copies(here)[1]), { "there" })
	is_clean(here)
end

T["keeps a note that was deleted here and edited there"] = function()
	share("a.md", "start")
	vim.fn.delete(here .. "/a.md")
	write(there, "a.md", "edited")
	sync_at(there)
	sync_at(here)
	eq(read(here, "a.md"), "edited")
	is_clean(here)
end

T["keeps a note that was edited here and deleted there"] = function()
	share("a.md", "start")
	write(here, "a.md", "edited")
	vim.fn.delete(there .. "/a.md")
	sync_at(there)
	sync_at(here)
	eq(read(here, "a.md"), "edited")
	is_clean(here)
end

T["keeps an edit when the note was renamed on the other machine"] = function()
	share("old.md", "1\n2\n3\n4\n5\n6\n7\n8")
	write(here, "old.md", "1\n2\n3\n4\n5\n6\n7\nedited")
	vim.uv.fs_rename(there .. "/old.md", there .. "/new.md")
	sync_at(there)
	sync_at(here)
	eq(read(here, "new.md"), "1\n2\n3\n4\n5\n6\n7\nedited")
	eq(read(here, "old.md"), nil)
	is_clean(here)
end

T["handles a note renamed differently on two machines"] = function()
	share("old.md", "1\n2\n3")
	vim.uv.fs_rename(here .. "/old.md", here .. "/here.md")
	vim.uv.fs_rename(there .. "/old.md", there .. "/there.md")
	sync_at(there)
	sync_at(here)
	eq(read(here, "here.md"), "1\n2\n3")
	eq(read(here, "there.md"), "1\n2\n3")
	eq(read(here, "old.md"), nil)
	is_clean(here)
end

T["joins pins from two machines"] = function()
	local pins = require("bloknot.pins")
	bloknot.setup({ root = here, auto_sync = false })
	pins.toggle("b.md")
	bloknot.setup({ root = there, auto_sync = false })
	pins.toggle("a.md")
	sync_at(there)
	sync_at(here)
	sync_at(there)
	for _, root in ipairs({ here, there }) do
		bloknot.setup({ root = root, auto_sync = false })
		eq(pins.read(), { ["a.md"] = true, ["b.md"] = true })
		eq(vim.fn.globpath(root, ".bloknot/*conflict*", false, true), {})
		is_clean(root)
	end
end

T["reloads open notes"] = function()
	share("a.md", "old")
	vim.cmd.edit(vim.fn.fnameescape(here .. "/a.md"))
	write(there, "a.md", "new")
	sync_at(there)
	sync_at(here)
	eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "new" })
end

T["doesn't pull over unsaved changes"] = function()
	share("a.md", "old")
	vim.cmd.edit(vim.fn.fnameescape(here .. "/a.md"))
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { "typing" })
	write(there, "a.md", "new")
	sync_at(there)
	eq(sync_at(here):match("save a.md first") ~= nil, true)
	eq(read(here, "a.md"), "old")
	eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "typing" })

	vim.cmd("silent write")
	sync_at(here)
	eq(read(here, "a.md"), "typing")
	eq(vim.fn.readfile(conflict_copies(here)[1]), { "new" })
	is_clean(here)
end

T["commits when the remote can't be reached"] = function()
	share("a.md", "old")
	vim.uv.fs_rename(remote, remote .. ".gone")
	write(here, "a.md", "offline")
	eq(sync_at(here):match("sync failed") ~= nil, true)
	is_clean(here)
	vim.uv.fs_rename(remote .. ".gone", remote)
	eq(sync_at(here), "bloknot: synced")
	sync_at(there)
	eq(read(there, "a.md"), "offline")
end

T["commits without a remote"] = function()
	git(here, "remote", "remove", "origin")
	write(here, "a.md", "x")
	eq(sync_at(here):match("no remote named origin") ~= nil, true)
	is_clean(here)
end

T["ignores the repo that opened Neovim as its editor"] = function()
	vim.env.GIT_DIR = there .. "/.git"
	vim.env.GIT_INDEX_FILE = there .. "/.git/index"
	write(here, "a.md", "x")
	local ok, message = pcall(sync_at, here)
	vim.env.GIT_DIR = nil
	vim.env.GIT_INDEX_FILE = nil
	eq({ ok, message }, { true, "bloknot: synced" })
	eq(git(here, "ls-files", "a.md"), "a.md")
	is_clean(there)
end

T["commits and pushes on exit"] = function()
	local script = base .. "/exit.lua"
	vim.fn.writefile({
		('require("bloknot").setup({ root = %q })'):format(here),
		("vim.cmd.edit(%q)"):format(here .. "/exit.md"),
		'vim.api.nvim_buf_set_lines(0, 0, -1, false, { "bye" })',
		'vim.cmd("silent write")',
		'vim.cmd("qall")',
	}, script)
	local command = { vim.v.progpath, "--headless", "--noplugin", "-i", "NONE" }
	vim.list_extend(command, { "-u", "tests/init.lua", "-c", "luafile " .. script })
	eq(vim.system(command):wait(20000).code, 0)
	is_clean(here)
	sync_at(there)
	eq(read(there, "exit.md"), "bye")
end

-- Starts Neovim with a UI in this folder and returns its channel.
local function open_at(folder)
	local script = base .. "/open.lua"
	vim.fn.writefile({
		("vim.cmd.cd(%q)"):format(folder),
		('require("bloknot").setup({ root = %q })'):format(here),
	}, script)
	local command = { vim.v.progpath, "--embed", "--noplugin", "-i", "NONE" }
	vim.list_extend(command, { "-u", "tests/init.lua", "-c", "luafile " .. script })
	local channel = vim.fn.jobstart(command, { rpc = true })
	MiniTest.finally(function()
		vim.fn.jobstop(channel)
	end)
	vim.rpcrequest(channel, "nvim_ui_attach", 80, 24, {})
	return channel
end

local function wait_for_commit()
	return vim.wait(5000, function()
		-- Unlike git status, this never locks the index that the sync needs.
		return git(here, "ls-tree", "--name-only", "HEAD", "a.md") == "a.md"
	end, 50)
end

T["syncs on start in the notes folder"] = function()
	write(here, "a.md", "x")
	open_at(here)
	eq(wait_for_commit(), true)
end

T["waits for the first note in other folders"] = function()
	write(here, "a.md", "x")
	local channel = open_at(base)
	vim.wait(1000)
	eq(git(here, "status", "--porcelain"), "?? a.md")
	vim.rpcrequest(channel, "nvim_exec_autocmds", "FocusGained", {})
	vim.wait(1000)
	eq(git(here, "status", "--porcelain"), "?? a.md")
	vim.rpcrequest(channel, "nvim_cmd", { cmd = "edit", args = { here .. "/a.md" } }, {})
	eq(wait_for_commit(), true)
end

T["dates come from commits"] = function()
	share("a.md", "one")
	vim.uv.fs_utime(here .. "/a.md", 1000, 1000)
	bloknot.setup({ root = here, auto_sync = false })
	local notes = require("bloknot.notes")
	local function time(order)
		for _, note in ipairs(notes.sorted(order)) do
			if note.path == "a.md" then
				return note.time
			end
		end
	end
	local committed = tonumber(git(here, "log", "-1", "--format=%ct", "--", "a.md"))
	eq(time("edited"), committed)
	eq(time("created"), committed)
	write(here, "a.md", "two")
	vim.uv.fs_utime(here .. "/a.md", 2000, 2000)
	eq(time("edited"), 2000)
	eq(time("created"), committed)
end

return T
