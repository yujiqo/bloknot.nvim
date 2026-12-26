local bloknot = require("bloknot")
local git = require("bloknot.git")
local links = require("bloknot.links")
local notes = require("bloknot.notes")
local pins = require("bloknot.pins")

local M = {}

local function relative_to_root(file)
	return vim.fs.relpath(bloknot.config.root, file)
end

local function schedule_sync()
	if bloknot.config.auto_sync then
		require("bloknot.sync").schedule()
	end
end

-- Edits are { first byte, last byte, new text }, counted like in string.sub.
local function apply(text, edits)
	table.sort(edits, function(a, b)
		return a[1] > b[1]
	end)
	local previous
	for _, edit in ipairs(edits) do
		-- Links like [a][ref] and [b][ref] share one address, which changes once.
		if edit[1] ~= previous then
			text = text:sub(1, edit[1] - 1) .. edit[3] .. text:sub(edit[2] + 1)
		end
		previous = edit[1]
	end
	return text
end

local function heading_edit(text, line_number, title)
	local start = 1
	for _ = 2, line_number do
		start = text:find("\n", start, true) + 1
	end
	local first, last = text:find("#%s+[^\r\n]*", start)
	return { first, last, "# " .. title }
end

local function rename(file, title)
	local slug = notes.slug(title)
	if slug == "" then
		vim.notify("bloknot: the title needs a letter or a number", vim.log.levels.ERROR)
		return
	end
	if vim.bo.modified or not vim.uv.fs_stat(file) then
		vim.cmd("silent write")
	end
	local new_file = vim.fs.joinpath(vim.fs.dirname(file), slug .. ".md")
	local moves = new_file ~= file
	if moves and vim.uv.fs_stat(new_file) then
		local path = relative_to_root(new_file)
		vim.notify("bloknot: this note already exists: " .. path, vim.log.levels.ERROR)
		return
	end

	local old_title, heading_line = notes.title(relative_to_root(file))
	local changed = {}
	for _, source in ipairs(links.links_to(file)) do
		if source.file ~= file and notes.is_unsaved(source.file) then
			vim.notify(
				"bloknot: save " .. source.path .. " first, it links here",
				vim.log.levels.WARN
			)
			return
		end
		local edits = {}
		for _, link in ipairs(source.links) do
			vim.list_extend(edits, links.retarget(link, source.file, new_file, old_title, title))
		end
		changed[source.file] = apply(source.text, edits)
	end

	if moves then
		-- "silent" hides the message about the written file, which would make Neovim
		-- ask to press Enter.
		vim.cmd(("silent lua vim.lsp.util.rename(%q, %q)"):format(file, new_file))
		if vim.uv.fs_stat(file) or not vim.uv.fs_stat(new_file) then
			return
		end
		pins.move(relative_to_root(file), relative_to_root(new_file))
	end

	local text = changed[file] or notes.read(file) or notes.read(new_file)
	changed[file] = nil
	if heading_line then
		text = apply(text, { heading_edit(text, heading_line, title) })
	end
	notes.write(new_file, text)
	for other, other_text in pairs(changed) do
		notes.write(other, other_text)
	end
	notes.reload()
	schedule_sync()

	local count = vim.tbl_count(changed)
	local message = "bloknot: renamed to " .. relative_to_root(new_file)
	vim.notify(message .. (count > 0 and ", notes with updated links: " .. count or ""))
end

function M.rename(title)
	local file = notes.current()
	if not file then
		return
	end
	if title ~= "" then
		rename(file, title)
		return
	end
	local old_title = notes.title(relative_to_root(file))
	vim.ui.input({ prompt = "New title: ", default = old_title }, function(input)
		if input and vim.trim(input) ~= "" then
			rename(file, vim.trim(input))
		end
	end)
end

function M.delete()
	local file = notes.current()
	if not file then
		return
	end
	local buffer = vim.api.nvim_get_current_buf()
	local path = relative_to_root(file)
	local root = bloknot.config.root

	local in_git = git.output(root, { "ls-files", "--", path }) ~= ""
	local saved = in_git and not git.changed(root)[path] and not vim.bo.modified
	local count = 0
	for _, source in ipairs(links.links_to(file)) do
		count = count + (source.file ~= file and 1 or 0)
	end
	local question = {
		"Delete " .. path .. "?",
		saved and "You can restore it from git."
			or "Its last changes are not in git, so they will be lost.",
	}
	if count > 0 then
		table.insert(question, "Notes that link here: " .. count)
	end
	local choice = vim.fn.confirm(table.concat(question, "\n"), "&Delete\n&Cancel", 2)
	vim.cmd.redraw()
	if choice ~= 1 then
		return
	end

	if vim.uv.fs_stat(file) then
		local ok, message = vim.uv.fs_unlink(file)
		if not ok then
			vim.notify("bloknot: " .. message, vim.log.levels.ERROR)
			return
		end
	end
	pins.move(path, nil)
	-- Deleting a buffer closes its windows, so they get another buffer first.
	for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
		vim.api.nvim_win_call(window, function()
			local previous = vim.fn.bufnr("#")
			if previous ~= buffer and previous > 0 and vim.bo[previous].buflisted then
				vim.api.nvim_win_set_buf(window, previous)
			else
				vim.cmd.enew({ bang = true })
			end
		end)
	end
	vim.api.nvim_buf_delete(buffer, { force = true })
	schedule_sync()
	vim.notify("bloknot: deleted " .. path)
end

function M.pin()
	local file = notes.current()
	if not file then
		return
	end
	local path = relative_to_root(file)
	vim.notify("bloknot: " .. (pins.toggle(path) and "pinned " or "unpinned ") .. path)
	schedule_sync()
end

return M
