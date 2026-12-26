local bloknot = require("bloknot")
local notes = require("bloknot.notes")

local M = {}

local function label(note)
	return os.date("%Y-%m-%d", note.time) .. "  " .. notes.title(note.path)
end

function M.list(order)
	if not vim.list_contains({ "edited", "created", "visited" }, order) then
		vim.notify("bloknot: unknown order: " .. order, vim.log.levels.ERROR)
		return
	end
	local items = notes.sorted(order)
	if #items == 0 then
		vim.notify("bloknot: no notes found", vim.log.levels.WARN)
		return
	end

	local has_fzf, fzf = pcall(require, "fzf-lua")
	if not has_fzf then
		vim.ui.select(items, {
			prompt = "Notes (" .. order .. ")",
			format_item = function(note)
				return label(note) .. "  " .. note.path
			end,
		}, function(note)
			if note then
				notes.open(note.path)
			end
		end)
		return
	end

	local separator = require("fzf-lua.utils").nbsp
	local entries = vim.tbl_map(function(note)
		return label(note) .. " " .. separator .. note.path
	end, items)
	fzf.fzf_exec(entries, {
		prompt = "Notes (" .. order .. ")> ",
		cwd = bloknot.config.root,
		previewer = "builtin",
		actions = fzf.defaults.actions.files,
		fzf_opts = { ["--tiebreak"] = "index" },
		-- Without this, fzf-lua reads "[12]" or "10:30:" in a title as a buffer
		-- number or a line number.
		_fmt = {
			from = function(entry)
				return entry:match(".*" .. separator .. "(.+)$") or entry
			end,
		},
	})
end

local function find_text(query)
	local found = {}
	query = vim.fn.tolower(query)
	for _, path in ipairs(notes.paths()) do
		for number, line in ipairs(vim.fn.readfile(notes.full_path(path))) do
			if vim.fn.tolower(line):find(query, 1, true) then
				table.insert(found, { path = path, line = number, text = line })
			end
		end
	end
	return found
end

function M.search()
	local has_fzf, fzf = pcall(require, "fzf-lua")
	if has_fzf then
		fzf.live_grep({
			prompt = "Search notes> ",
			cwd = bloknot.config.root,
			rg_opts = "--column --line-number --no-heading --color=always --smart-case "
				.. "--max-columns=4096 --glob '*.md' -e",
		})
		return
	end

	vim.ui.input({ prompt = "Search notes: " }, function(query)
		if not query or query == "" then
			return
		end
		local found = find_text(query)
		if #found == 0 then
			vim.notify("bloknot: nothing found for " .. query, vim.log.levels.WARN)
			return
		end
		vim.ui.select(found, {
			prompt = "Search results",
			format_item = function(match)
				return ("%s:%d: %s"):format(match.path, match.line, match.text)
			end,
		}, function(match)
			if match then
				notes.open(match.path)
				vim.api.nvim_win_set_cursor(0, { match.line, 0 })
			end
		end)
	end)
end

return M
