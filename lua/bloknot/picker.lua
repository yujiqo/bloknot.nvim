local bloknot = require("bloknot")
local notes = require("bloknot.notes")

local M = {}

local function label(note)
	if note.label then
		return note.label
	end
	local pin = note.pinned and "* " or "  "
	return pin .. os.date("%Y-%m-%d", note.time) .. "  " .. notes.title(note.path)
end

-- Opens the chosen file, or passes its path to on_pick.
local function choose(items, prompt, on_pick, previewer)
	if #items == 0 then
		vim.notify("bloknot: no files found", vim.log.levels.WARN)
		return
	end

	local has_fzf, fzf = pcall(require, "fzf-lua")
	if not has_fzf then
		vim.ui.select(items, {
			prompt = prompt,
			format_item = function(note)
				return label(note) .. "  " .. note.path
			end,
		}, function(note)
			if note then
				(on_pick or notes.open)(note.path)
			end
		end)
		return
	end

	local separator = require("fzf-lua.utils").nbsp
	local function entry_path(entry)
		return entry:match(".*" .. separator .. "(.+)$") or entry
	end
	local entries = vim.tbl_map(function(note)
		return label(note) .. " " .. separator .. note.path
	end, items)
	local pick_actions = {
		enter = function(selected)
			if selected[1] then
				on_pick(entry_path(selected[1]))
			end
		end,
	}
	fzf.fzf_exec(entries, {
		prompt = prompt .. "> ",
		cwd = bloknot.config.root,
		previewer = previewer and previewer(entry_path) or "builtin",
		actions = on_pick and pick_actions or fzf.defaults.actions.files,
		fzf_opts = { ["--tiebreak"] = "index", ["--no-multi"] = on_pick and true or nil },
		-- Without this, fzf-lua reads "[12]" or "10:30:" in a title as a buffer
		-- number or a line number.
		_fmt = { from = entry_path },
	})
end

function M.list(order)
	if not vim.list_contains({ "edited", "created", "visited" }, order) then
		vim.notify("bloknot: unknown order: " .. order, vim.log.levels.ERROR)
		return
	end
	choose(notes.sorted(order), "Notes (" .. order .. ")")
end

-- Asks for a note to link to. The current note is not in the list.
function M.pick(current, on_pick)
	local items = vim.tbl_filter(function(note)
		return note.path ~= current
	end, notes.sorted("edited"))
	choose(items, "Link to", on_pick)
end

-- Asks for one of the items, given as { path, label }. Preview is called with a buffer,
-- its window and a path.
function M.pick_asset(items, preview, on_pick)
	choose(items, "Link file", on_pick, function(entry_path)
		local Previewer = require("fzf-lua.previewer.builtin").base:extend()
		function Previewer:populate_preview_buf(entry)
			local buffer = self:get_tmp_buffer()
			self:set_preview_buf(buffer, true)
			preview(buffer, self.win.preview_winid, entry_path(entry))
		end
		return {
			_ctor = function()
				return Previewer
			end,
		}
	end)
end

-- Shows lines from notes, given as { path, line, col, text }.
function M.matches(found, prompt)
	local has_fzf, fzf = pcall(require, "fzf-lua")
	if has_fzf then
		local entries = vim.tbl_map(function(match)
			return ("%s:%d:%d:%s"):format(match.path, match.line, match.col, match.text)
		end, found)
		fzf.fzf_exec(entries, {
			prompt = prompt .. "> ",
			cwd = bloknot.config.root,
			previewer = "builtin",
			actions = fzf.defaults.actions.files,
		})
		return
	end
	vim.ui.select(found, {
		prompt = prompt,
		format_item = function(match)
			return ("%s:%d: %s"):format(match.path, match.line, match.text)
		end,
	}, function(match)
		if match then
			notes.open(match.path)
			vim.api.nvim_win_set_cursor(0, { match.line, match.col - 1 })
		end
	end)
end

local function find_text(query)
	local found = {}
	query = vim.fn.tolower(query)
	for _, path in ipairs(notes.paths()) do
		for number, line in ipairs(vim.fn.readfile(notes.full_path(path))) do
			if vim.fn.tolower(line):find(query, 1, true) then
				table.insert(found, { path = path, line = number, col = 1, text = line })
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
		M.matches(found, "Search results")
	end)
end

return M
