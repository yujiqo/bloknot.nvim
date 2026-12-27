local M = {}

local function start(root, args, on_exit)
	local env = vim.fn.environ()
	-- Git sets these when it opens Neovim as its editor. They would make the
	-- command use that repo instead of the notes.
	for _, name in ipairs({ "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX" }) do
		env[name] = nil
	end
	env.GIT_TERMINAL_PROMPT = "0"
	env.GIT_OPTIONAL_LOCKS = "0"
	return vim.system(vim.list_extend({ "git", "--literal-pathspecs", "-C", root }, args), {
		text = true,
		clear_env = true,
		env = env,
		timeout = 5 * 60 * 1000,
		-- Without a terminal, ssh fails instead of asking for a password on top
		-- of Neovim.
		detach = true,
	}, on_exit)
end

-- Runs git without blocking Neovim. Only works inside a coroutine.
function M.run(root, args)
	local thread = coroutine.running()
	start(
		root,
		args,
		vim.schedule_wrap(function(result)
			coroutine.resume(thread, result)
		end)
	)
	return coroutine.yield()
end

-- Blocks until git exits. Returns nil if git is not installed.
function M.wait(root, args, timeout)
	local ok, job = pcall(start, root, args)
	return ok and job:wait(timeout) or nil
end

-- The output of git, or "" if it failed.
function M.output(root, args)
	local result = M.wait(root, args)
	return result and result.code == 0 and result.stdout or ""
end

function M.split(output)
	return vim.split(output, "\0", { plain = true, trimempty = true })
end

-- Reads the output of the command in M.dates, which has the newest commit first.
-- Returns { [current path] = { created = time, edited = time } }.
function M.parse_log(log)
	local dates = {}
	-- Maps a path in older commits to the current path of that note. False means
	-- the older file with this path was a different note.
	local current, older = {}, {}
	local time

	local function note_at(path)
		local name = current[path]
		if name == nil then
			name = path
		end
		if name then
			dates[name] = dates[name] or {}
		end
		return name
	end

	local function set_edited(name)
		dates[name].edited = math.max(dates[name].edited or 0, time)
	end

	local tokens = vim.split(log, "\0", { plain = true })
	local i = 1
	while i <= #tokens do
		local token = tokens[i]:gsub("^\n", "")
		local status = token:sub(1, 1)
		if status == "\1" then
			current = vim.tbl_extend("force", current, older)
			older = {}
			time = tonumber(token:sub(2))
			i = i + 1
		elseif status == "" then
			i = i + 1
		elseif status == "R" then
			local from, to = tokens[i + 1], tokens[i + 2]
			local name = note_at(to)
			if name and token ~= "R100" then
				set_edited(name)
			end
			if older[to] == nil then
				older[to] = false
			end
			older[from] = name
			i = i + 3
		else
			local path = tokens[i + 1]
			local name = note_at(path)
			if name and status ~= "D" then
				set_edited(name)
			end
			if name and status == "A" then
				dates[name].created = time
			end
			if (status == "A" or status == "D") and older[path] == nil then
				older[path] = false
			end
			i = i + 2
		end
	end
	return dates
end

function M.dates(root)
	return M.parse_log(M.output(root, {
		"-c",
		"diff.renames=true",
		"log",
		"--no-show-signature",
		"--relative",
		"--name-status",
		"-z",
		"--format=%x01%ct",
	}))
end

-- Set of tracked files that differ from the last commit.
function M.changed(root)
	local out = M.output(root, { "diff", "HEAD", "--name-only", "-z", "--relative" })
	local changed = {}
	for _, path in ipairs(M.split(out)) do
		changed[path] = true
	end
	return changed
end

return M
