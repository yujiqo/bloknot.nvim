-- Parts of sync that work without commits. tests/sync/ covers the rest.
local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local sync = require("bloknot.sync")

local root, messages
local notify = vim.notify

local function manual_sync()
	sync.sync({ manual = true })
	vim.wait(5000, function()
		return not sync.is_running()
	end, 10)
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			root = vim.fn.tempname()
			vim.fn.mkdir(root, "p")
			messages = {}
			vim.notify = function(message)
				table.insert(messages, message)
			end
			bloknot.setup({ root = root, auto_sync = false })
		end,
		post_case = function()
			vim.fn.delete(root, "rf")
			vim.notify = notify
		end,
	},
})

T["conflict_path"] = function()
	local time = os.time({ year = 2026, month = 1, day = 31, hour = 12, min = 5, sec = 9 })
	local suffix = ".conflict-2026-01-31-120509"
	eq(sync.conflict_path("notes/a.b.md", time), "notes/a.b" .. suffix .. ".md")
	eq(sync.conflict_path(".bloknot/pins", time), ".bloknot/pins" .. suffix)
	eq(sync.conflict_path("notes/.hidden", time), "notes/.hidden" .. suffix)
end

T["lock"] = function()
	local path = root .. "/lock"
	eq(sync.lock(path), true)
	eq(vim.fn.readfile(path), { tostring(vim.uv.os_getpid()) })

	vim.fn.writefile({ tostring(vim.uv.os_getppid()) }, path)
	eq(sync.lock(path), false)

	local job = vim.system({ "true" })
	job:wait()
	vim.fn.writefile({ tostring(job.pid) }, path)
	eq(sync.lock(path), true)
end

T["does nothing outside a git repo"] = function()
	manual_sync()
	eq(#messages, 1)
	eq(messages[1]:match("not synced: .*not a git repo") ~= nil, true)
	sync.sync()
	vim.wait(5000, function()
		return not sync.is_running()
	end, 10)
	eq(#messages, 1)
end

T["does nothing inside a bigger repo"] = function()
	vim.system({ "git", "init", "--quiet", root }):wait()
	vim.fn.mkdir(root .. "/notes")
	vim.fn.writefile({ "x" }, root .. "/notes/a.md")
	bloknot.setup({ root = root .. "/notes", auto_sync = false })
	manual_sync()
	eq(messages[1]:match("inside a bigger git repo") ~= nil, true)
	eq(vim.fn.filereadable(root .. "/.git/index"), 0)
end

T["stops when a merge isn't finished"] = function()
	vim.system({ "git", "init", "--quiet", root }):wait()
	vim.fn.writefile({}, root .. "/.git/MERGE_HEAD")
	vim.fn.writefile({ "x" }, root .. "/a.md")
	manual_sync()
	eq(messages[1]:match("isn't finished") ~= nil, true)
	eq(vim.fn.filereadable(root .. "/.git/index"), 0)
	eq(vim.fn.filereadable(root .. "/.git/bloknot.lock"), 0)
end

T["status"] = function()
	vim.cmd("Bloknot status")
	eq(messages[1]:match("not its own git repo") ~= nil, true)
	vim.system({ "git", "init", "--quiet", root }):wait()
	vim.fn.writefile({ "x" }, root .. "/a.conflict-2026-01-31-120509.md")
	vim.cmd("Bloknot status")
	eq(messages[2]:match("files to commit: 1") ~= nil, true)
	eq(messages[2]:match("conflict copy: a%.conflict") ~= nil, true)
end

return T
