local bloknot = require("bloknot")
local git = require("bloknot.git")

local M = {}

local visits_file = vim.fs.joinpath(vim.fn.stdpath("state"), "bloknot", "visited.json")

local function read_visits()
	local ok, visits = pcall(function()
		return vim.json.decode(table.concat(vim.fn.readfile(visits_file), "\n"))
	end)
	return ok and visits or {}
end

function M.full_path(path)
	return vim.fs.joinpath(bloknot.config.root, path)
end

function M.record_visit(file)
	local path = vim.uv.fs_realpath(file)
	if not path or not vim.fs.relpath(bloknot.config.root, path) then
		return
	end
	local visits = read_visits()
	visits[path] = os.time()
	vim.fn.mkdir(vim.fs.dirname(visits_file), "p")
	vim.fn.writefile({ vim.json.encode(visits) }, visits_file)
end

-- Paths of all notes, relative to the root. Hidden files and folders are skipped.
function M.paths()
	local paths = {}
	local entries = vim.fs.dir(bloknot.config.root, {
		depth = math.huge,
		skip = function(dir)
			return not vim.startswith(vim.fs.basename(dir), ".")
		end,
	})
	for path, type in entries do
		local hidden = vim.startswith(vim.fs.basename(path), ".")
		if type ~= "directory" and not hidden and path:match("%.md$") then
			table.insert(paths, path)
		end
	end
	return paths
end

-- The heading on the first line of text, or the file name.
function M.title(path)
	local title = vim.fs.basename(path):gsub("%.md$", "")
	local file = io.open(M.full_path(path))
	if not file then
		return title
	end
	local number, in_frontmatter = 0, false
	for line in file:lines() do
		number = number + 1
		line = vim.trim(line)
		if line == "---" and (number == 1 or in_frontmatter) then
			in_frontmatter = not in_frontmatter
		elseif line ~= "" and not in_frontmatter then
			title = line:match("^#%s+(.+)$") or title
			break
		end
	end
	file:close()
	return title
end

-- Notes as { path, time }, newest first. Order is "edited", "created" or "visited".
function M.sorted(order)
	local visits = order == "visited" and read_visits() or {}
	local dates = order ~= "visited" and git.dates(bloknot.config.root) or {}
	local changed = order == "edited" and git.changed(bloknot.config.root) or {}

	local function note_time(path, stat)
		local date = dates[path] or {}
		if order == "visited" then
			return visits[vim.uv.fs_realpath(M.full_path(path))]
		elseif order == "created" then
			-- Some filesystems report 0 when they don't store the creation time.
			local birth = stat.birthtime.sec
			return date.created or (birth > 0 and birth or stat.mtime.sec)
		end
		return not changed[path] and date.edited or stat.mtime.sec
	end

	local notes = {}
	for _, path in ipairs(M.paths()) do
		local stat = vim.uv.fs_stat(M.full_path(path))
		local time = stat and note_time(path, stat)
		if time then
			table.insert(notes, { path = path, time = time })
		end
	end
	table.sort(notes, function(a, b)
		if a.time ~= b.time then
			return a.time > b.time
		end
		return a.path < b.path
	end)
	return notes
end

-- Takes an absolute path.
function M.edit(file)
	-- Opening the current note again fails if it has unsaved changes.
	if vim.api.nvim_buf_get_name(0) ~= file then
		vim.cmd.edit({ args = { file }, magic = { file = false } })
	end
end

function M.open(path)
	M.edit(M.full_path(path))
end

local function open_or_create(path, title)
	local full = M.full_path(path)
	local exists = vim.uv.fs_stat(full) ~= nil
	vim.fn.mkdir(vim.fs.dirname(full), "p")
	M.open(path)
	local empty = vim.api.nvim_buf_line_count(0) == 1 and vim.fn.getline(1) == ""
	if not exists and empty then
		vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# " .. title, "", "" })
		vim.api.nvim_win_set_cursor(0, { 3, 0 })
	end
	return exists
end

-- "Привет, World!" becomes "привет-world".
function M.slug(title)
	local chars = vim.tbl_map(function(char)
		if #char == 1 then
			return char:match("%w") or "-"
		end
		-- Classes 0, 1 and 3 are blanks, punctuation and emoji.
		return vim.list_contains({ 0, 1, 3 }, vim.fn.charclass(char)) and "-" or char
	end, vim.fn.split(vim.fn.tolower(title), "\\zs"))
	local slug = table.concat(chars):gsub("%-+", "-"):gsub("^%-", "")
	-- File names are limited to 255 bytes, and one character can take 4.
	return (vim.fn.strcharpart(slug, 0, 60):gsub("%-$", ""))
end

function M.new(title)
	title = vim.trim(title)
	local slug = M.slug(title)
	if slug == "" then
		vim.notify("bloknot: the title needs a letter or a number", vim.log.levels.ERROR)
		return
	end
	local path = "notes/" .. slug .. ".md"
	if open_or_create(path, title) then
		vim.notify("bloknot: opened the existing note " .. path)
	end
end

function M.daily(offset)
	local day = os.date("*t")
	-- Noon, so a clock change can't move the result to another day.
	local time = os.time({ year = day.year, month = day.month, day = day.day + offset, hour = 12 })
	local date = os.date("%Y-%m-%d", time)
	open_or_create("daily/" .. date .. ".md", date)
end

function M.random()
	local current = vim.api.nvim_buf_get_name(0)
	local paths = vim.tbl_filter(function(path)
		return M.full_path(path) ~= current
	end, M.paths())
	if #paths == 0 then
		vim.notify("bloknot: no other notes found", vim.log.levels.WARN)
		return
	end
	M.open(paths[vim.fn.rand() % #paths + 1])
end

return M
