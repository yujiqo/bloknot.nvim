local M = {}

local function git(root, args)
	local command = vim.list_extend({ "git", "-C", root }, args)
	local ok, job = pcall(vim.system, command, { text = true })
	local result = ok and job:wait()
	return result and result.code == 0 and result.stdout or ""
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
	return M.parse_log(git(root, {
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
	local out = git(root, { "diff", "HEAD", "--name-only", "-z", "--relative" })
	local changed = {}
	for _, path in ipairs(vim.split(out, "\0", { plain = true, trimempty = true })) do
		changed[path] = true
	end
	return changed
end

return M
