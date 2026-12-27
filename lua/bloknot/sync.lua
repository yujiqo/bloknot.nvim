local bloknot = require("bloknot")
local git = require("bloknot.git")
local notes = require("bloknot.notes")

local M = {}

local SAVE_DELAY = 30 * 1000
local FOCUS_DELAY = 5 * 60
local EXIT_TIMEOUT = 10 * 1000

local timer = assert(vim.uv.new_timer())
local running = false
local last_start = 0
local last_success, last_error

local function run(...)
	return git.run(bloknot.config.root, { ... })
end

-- Like run, but stops the sync if git fails.
local function must(...)
	local result = run(...)
	if result.code ~= 0 then
		local message = vim.trim(result.stderr ~= "" and result.stderr or result.stdout)
		error(message ~= "" and message or "git " .. (...) .. " failed", 0)
	end
	return result.stdout
end

-- "notes/a.md" becomes "notes/a.conflict-2026-01-31-120000.md".
function M.conflict_path(path, time)
	local suffix = os.date(".conflict-%Y-%m-%d-%H%M%S", time)
	local name, extension = path:match("^(.*[^/])(%.[^./]+)$")
	return (name or path) .. suffix .. (extension or "")
end

-- Returns false if another running Neovim holds the lock.
function M.lock(path)
	for _ = 1, 2 do
		local file, message, code = vim.uv.fs_open(path, "wx", tonumber("644", 8))
		if file then
			vim.uv.fs_write(file, tostring(vim.uv.os_getpid()))
			vim.uv.fs_close(file)
			return true
		elseif code ~= "EEXIST" then
			error(message, 0)
		end
		local ok, lines = pcall(vim.fn.readfile, path)
		local pid = ok and tonumber(lines[1])
		if pid and pid ~= vim.uv.os_getpid() and vim.uv.kill(pid, 0) == 0 then
			return false
		end
		-- The Neovim that made this file closed before it could delete it.
		vim.uv.fs_unlink(path)
	end
	return false
end

-- Keeps the local version in the file and saves the other one next to it. If one
-- side deleted the file, the side that still has it wins.
local function resolve_conflicts()
	local versions = {}
	for _, entry in ipairs(git.split(must("ls-files", "--unmerged", "-z"))) do
		local version, path = entry:match("^%d+ %x+ (%d)\t(.*)$")
		versions[path] = versions[path] or {}
		versions[path][version] = true
	end

	local copies = {}
	for path, has in pairs(versions) do
		local ours, theirs = has["2"], has["3"]
		if ours and theirs then
			local copy = M.conflict_path(path)
			must("checkout", "--theirs", "--", path)
			local root = bloknot.config.root
			assert(vim.uv.fs_rename(vim.fs.joinpath(root, path), vim.fs.joinpath(root, copy)))
			must("checkout", "--ours", "--", path)
			must("add", "--", path, copy)
			copies[path] = copy
		elseif ours or theirs then
			must("checkout", ours and "--ours" or "--theirs", "--", path)
			must("add", "--", path)
		else
			must("rm", "--quiet", "--cached", "--", path)
		end
	end
	must("commit", "--quiet", "-m", "notes " .. os.date("%Y-%m-%d") .. ", keep both versions")
	return copies
end

-- Returns { [path] = path of the conflict copy }.
local function merge(ref)
	local result = run("merge", "--quiet", "--no-edit", "--ff", ref)
	if result.code == 0 then
		return {}
	end
	if run("rev-parse", "--quiet", "--verify", "MERGE_HEAD").code ~= 0 then
		error(vim.trim(result.stderr ~= "" and result.stderr or result.stdout), 0)
	end
	local ok, copies = pcall(resolve_conflicts)
	if not ok then
		run("merge", "--abort")
		error(copies, 0)
	end
	return copies
end

-- The first of these paths that is open with unsaved changes.
local function find_unsaved(paths)
	return vim.iter(paths):find(function(path)
		return notes.is_unsaved(notes.full_path(path))
	end)
end

local function pull_and_push(branch)
	local ref = "refs/remotes/origin/" .. branch
	local received, copies = {}, {}
	-- The second attempt is for when another machine pushes between our pull and push.
	for attempt = 1, 2 do
		must("fetch", "--quiet", "origin")
		if run("rev-parse", "--quiet", "--verify", ref).code ~= 0 then
			must("push", "--quiet", "--set-upstream", "origin", branch)
			break
		end

		local incoming =
			git.split(must("diff", "--no-renames", "--name-only", "-z", "HEAD..." .. ref))
		if must("rev-list", "--count", "HEAD.." .. ref) ~= "0\n" then
			local unsaved = find_unsaved(incoming)
			if unsaved then
				return { skipped = "save " .. unsaved .. " first, it changed on another machine" }
			end
			copies = vim.tbl_extend("force", copies, merge(ref))
			vim.list_extend(received, incoming)
			notes.reload()
		end

		if must("rev-list", "--count", ref .. "..HEAD") == "0\n" then
			break
		end
		local push = run("push", "--quiet", "origin", branch)
		if push.code == 0 then
			break
		elseif attempt == 2 then
			error(vim.trim(push.stderr), 0)
		end
	end
	return { received = received, copies = copies }
end

local function commit_and_sync(git_dir, leaving)
	for _, name in ipairs({
		"MERGE_HEAD",
		"CHERRY_PICK_HEAD",
		"REVERT_HEAD",
		"rebase-merge",
		"rebase-apply",
	}) do
		if vim.uv.fs_stat(vim.fs.joinpath(git_dir, name)) then
			error("a git merge or rebase isn't finished in the notes folder", 0)
		end
	end
	local head = run("symbolic-ref", "--quiet", "--short", "HEAD")
	if head.code ~= 0 then
		error("the notes repo is not on a branch", 0)
	end
	local branch = vim.trim(head.stdout)

	must("add", "--all")
	if run("diff", "--cached", "--quiet").code ~= 0 then
		must("commit", "--quiet", "-m", "notes " .. os.date("%Y-%m-%d"))
	end
	if run("rev-parse", "--quiet", "--verify", "HEAD").code ~= 0 then
		return { skipped = "the notes repo is empty" }
	end
	if run("remote", "get-url", "origin").code ~= 0 then
		return { skipped = "notes are committed, but the repo has no remote named origin" }
	end
	if leaving then
		-- If this fails, the next start pulls and pushes again.
		run("push", "--quiet", "origin", branch)
		return {}
	end
	return pull_and_push(branch)
end

local function sync_steps(leaving)
	local result = run("rev-parse", "--show-toplevel", "--absolute-git-dir")
	if result.code ~= 0 then
		return { skipped = vim.trim(result.stderr) }
	end
	local top, git_dir = unpack(vim.split(result.stdout, "\n"))
	if top ~= bloknot.config.root then
		return { skipped = "the notes folder is inside a bigger git repo: " .. top }
	end

	local lock_file = vim.fs.joinpath(git_dir, "bloknot.lock")
	if not M.lock(lock_file) then
		M.schedule()
		return { skipped = "another Neovim is syncing now" }
	end
	local ok, outcome = pcall(commit_and_sync, git_dir, leaving)
	vim.uv.fs_unlink(lock_file)
	if not ok then
		error(outcome, 0)
	end
	return outcome
end

local function report(manual, result)
	if result.skipped then
		if manual then
			vim.notify("bloknot: not synced: " .. result.skipped, vim.log.levels.WARN)
		end
		return
	end
	last_success = os.time()
	for path, copy in pairs(result.copies or {}) do
		vim.notify(
			("bloknot: %s changed on two machines. The other version is in %s"):format(path, copy),
			vim.log.levels.WARN
		)
	end
	local count = #(result.received or {})
	if count > 0 then
		vim.notify("bloknot: synced, changed files received: " .. count)
	elseif manual then
		vim.notify("bloknot: synced")
	end
end

function M.is_running()
	return running
end

function M.sync(opts)
	opts = opts or {}
	timer:stop()
	if running then
		M.schedule()
		return
	end
	running = true
	last_start = os.time()
	coroutine.wrap(function()
		local ok, result = pcall(sync_steps, opts.leaving)
		running = false
		if ok then
			last_error = nil
			report(opts.manual, result)
			return
		end
		-- Automatic syncs repeat, so they show the same error only once.
		if opts.manual or result ~= last_error then
			vim.notify("bloknot: sync failed: " .. result, vim.log.levels.ERROR)
		end
		last_error = result
	end)()
end

function M.schedule()
	timer:start(SAVE_DELAY, 0, vim.schedule_wrap(M.sync))
end

function M.status()
	local root = bloknot.config.root
	local function output(...)
		return git.output(root, { ... })
	end

	if vim.trim(output("rev-parse", "--show-toplevel")) ~= root then
		vim.notify("bloknot: the notes folder is not its own git repo", vim.log.levels.WARN)
		return
	end
	local changed = git.split(output("status", "--porcelain", "--no-renames", "-uall", "-z"))
	local branch = vim.trim(output("symbolic-ref", "--quiet", "--short", "HEAD"))
	local ahead, behind = output(
		"rev-list",
		"--left-right",
		"--count",
		"HEAD...refs/remotes/origin/" .. branch
	):match("(%d+)\t(%d+)")
	local size = 0
	for kilobytes in output("count-objects", "-v"):gmatch("size[-pack]*: (%d+)") do
		size = size + tonumber(kilobytes)
	end

	local lines = {
		"last sync: " .. (last_success and os.date("%H:%M", last_success) or "not in this session"),
		"files to commit: " .. #changed,
		"commits to push: " .. (ahead or "unknown, not pushed yet"),
		"commits to pull: " .. (behind or "unknown, not pushed yet"),
		("repo size: %.1f MB"):format(size / 1024),
	}
	if last_error then
		table.insert(lines, "last error: " .. last_error)
	end
	for _, path in ipairs(notes.paths()) do
		if path:match("%.conflict%-%d%d%d%d%-%d%d%-%d%d%-%d+%.md$") then
			table.insert(lines, "conflict copy: " .. path)
		end
	end
	vim.notify(table.concat(lines, "\n"))
end

local function in_notes()
	local root = bloknot.config.root
	return vim.fs.relpath(root, vim.fn.getcwd()) ~= nil
		or vim.fs.relpath(root, vim.api.nvim_buf_get_name(0)) ~= nil
end

function M.start()
	local group = vim.api.nvim_create_augroup("bloknot_sync", { clear = true })

	vim.api.nvim_create_autocmd("BufWritePost", {
		group = group,
		callback = function(args)
			local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(args.buf))
			local path = file and vim.fs.relpath(bloknot.config.root, file)
			if path and not vim.startswith(path, ".git/") then
				M.schedule()
			end
		end,
	})

	vim.api.nvim_create_autocmd("FocusGained", {
		group = group,
		callback = function()
			if os.time() - last_start >= FOCUS_DELAY and in_notes() then
				M.sync()
			end
		end,
	})

	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = group,
		callback = function()
			local function is_done()
				return not running
			end
			vim.wait(EXIT_TIMEOUT, is_done, 20)
			if timer:is_active() and not running then
				M.sync({ leaving = true })
				vim.wait(EXIT_TIMEOUT, is_done, 20)
			end
		end,
	})

	vim.api.nvim_create_autocmd({ "UIEnter", "BufWinEnter" }, {
		group = group,
		callback = function()
			if last_start == 0 and #vim.api.nvim_list_uis() > 0 and in_notes() then
				M.sync()
			end
		end,
	})
end

return M
