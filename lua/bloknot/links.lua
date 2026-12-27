local bloknot = require("bloknot")
local notes = require("bloknot.notes")
local picker = require("bloknot.picker")

local M = {}

local function each_node(text, on_node)
	local parser = vim.treesitter.get_string_parser(text, "markdown")
	parser:parse(true)
	local function walk(node)
		on_node(node, vim.treesitter.get_node_text(node, text))
		for child in node:iter_children() do
			walk(child)
		end
	end
	parser:for_each_tree(function(tree, language_tree)
		if vim.startswith(language_tree:lang(), "markdown") then
			walk(tree:root())
		end
	end)
end

-- Text of a child node, and its first and last byte counted like in string.sub.
local function child_text(node, type, text)
	for child in node:iter_children() do
		if child:type() == type then
			local _, _, first, _, _, last = child:range(true)
			return vim.treesitter.get_node_text(child, text), { first + 1, last }
		end
	end
end

-- All links in the text, without links inside code. Each one has:
--   target and target_bytes: the address, and where it is in the text
--   label and label_bytes: the shown text, only for [label](target)
--   wiki: true for [[target]]
--   range: { row, col, end_row, end_col }
function M.parse(text)
	local links, references, definitions = {}, {}, {}
	local lines = vim.split(text, "\n")

	each_node(text, function(node, node_text)
		local type = node:type()
		local range = { node:range() }
		if type == "inline_link" or type == "image" then
			local target, target_bytes = child_text(node, "link_destination", text)
			local label_type = type == "image" and "image_description" or "link_text"
			local label, label_bytes = child_text(node, label_type, text)
			if target then
				table.insert(links, {
					target = target:match("^<(.*)>$") or target,
					target_bytes = target_bytes,
					label = label,
					label_bytes = label_bytes,
					range = range,
				})
			end
		elseif type == "uri_autolink" then
			table.insert(links, { target = node_text:sub(2, -2), range = range })
		elseif type == "link_reference_definition" then
			local label = child_text(node, "link_label", text)
			local target, target_bytes = child_text(node, "link_destination", text)
			if label and target then
				target = target:match("^<(.*)>$") or target
				definitions[label:lower()] = { target = target, target_bytes = target_bytes }
			end
		elseif type == "full_reference_link" then
			local label = child_text(node, "link_label", text)
			table.insert(references, { label = label:lower(), range = range })
		elseif type == "shortcut_link" or type == "collapsed_reference_link" then
			local row, col, end_row, end_col = unpack(range)
			local is_wiki = lines[row + 1]:sub(col, col) == "["
				and lines[end_row + 1]:sub(end_col + 1, end_col + 1) == "]"
			local label, label_bytes = child_text(node, "link_text", text)
			label = label or ""
			if type == "shortcut_link" and is_wiki then
				range = { row, col - 1, end_row, end_col + 1 }
				table.insert(
					links,
					{ target = label, target_bytes = label_bytes, wiki = true, range = range }
				)
			else
				table.insert(references, { label = "[" .. label:lower() .. "]", range = range })
			end
		end
	end)

	for _, reference in ipairs(references) do
		local definition = definitions[reference.label]
		if definition then
			table.insert(links, vim.tbl_extend("error", { range = reference.range }, definition))
		end
	end
	return links
end

local function find_wiki(name, paths)
	name = vim.fn.tolower(name):gsub("%.md$", "")
	local found
	for _, path in ipairs(paths) do
		local candidate = vim.fn.tolower(path):gsub("%.md$", "")
		if candidate == name then
			return path
		elseif vim.endswith(candidate, "/" .. name) and (not found or #path < #found) then
			found = path
		end
	end
	return found
end

-- Returns { url } or { path, heading }. Path is absolute, and it's missing if a
-- wikilink matches no note.
function M.resolve(link, from, paths)
	if link.wiki then
		local name, heading = link.target:match("^([^#|]*)#?([^|]*)")
		if name == "" then
			return { path = from, heading = heading }
		end
		local path = find_wiki(vim.trim(name), paths)
		return { path = path and notes.full_path(path), heading = heading }
	end
	if link.target:match("^%a[%w+.-]*:") then
		return { url = link.target }
	end

	local path, heading = link.target:match("^([^#]*)#?(.*)$")
	path = vim.uri_decode((path:gsub("\\(%p)", "%1")))
	heading = vim.uri_decode(heading)
	if path == "" then
		return { path = from, heading = heading }
	end
	local base = vim.startswith(path, "/") and bloknot.config.root or vim.fs.dirname(from)
	local full = vim.fs.normalize(vim.fs.joinpath(base, path), { expand_env = false })
	if not vim.uv.fs_stat(full) and vim.uv.fs_stat(full .. ".md") then
		full = full .. ".md"
	end
	return { path = full, heading = heading }
end

local function buffer_text()
	return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

local function link_at_cursor()
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	row = row - 1
	local found
	for _, link in ipairs(M.parse(buffer_text())) do
		local start_row, start_col, end_row, end_col = unpack(link.range)
		local after_start = row > start_row or (row == start_row and col >= start_col)
		local before_end = row < end_row or (row == end_row and col < end_col)
		-- The last match is the inner one, like an image inside a link.
		if after_start and before_end then
			found = link
		end
	end
	if found then
		return found
	end

	local line = vim.api.nvim_get_current_line()
	for start, url in line:gmatch("()(https?://[^%s<>]+)") do
		url = url:gsub("[.,;:!?)'\"]+$", "")
		if col + 1 >= start and col + 1 < start + #url then
			return { target = url }
		end
	end
end

local function jump_to_heading(heading)
	-- GitHub and Obsidian write headings in links differently, so only letters
	-- and numbers are compared.
	local function key(text)
		return (notes.slug(text):gsub("%-", ""))
	end
	local wanted, line = key(heading), nil
	each_node(buffer_text(), function(node, node_text)
		local type = node:type()
		if not line and (type == "atx_heading" or type == "setext_heading") then
			if key(node_text:match("^[^\n]*")) == wanted then
				line = node:range() + 1
			end
		end
	end)
	if line then
		vim.api.nvim_win_set_cursor(0, { line, 0 })
	else
		vim.notify("bloknot: heading not found: " .. heading, vim.log.levels.WARN)
	end
end

local function open_outside(target)
	local _, message = vim.ui.open(target)
	if message then
		vim.notify("bloknot: " .. message, vim.log.levels.ERROR)
	end
end

function M.follow()
	local link = link_at_cursor()
	if not link then
		vim.cmd("normal! \r")
		return
	end
	local from = vim.api.nvim_buf_get_name(0)
	local target = M.resolve(link, from, link.wiki and notes.paths())
	if target.url then
		open_outside(target.url)
		return
	end
	if target.path ~= from then
		if not target.path or not vim.uv.fs_stat(target.path) then
			vim.notify("bloknot: not found: " .. link.target, vim.log.levels.WARN)
			return
		elseif not target.path:match("%.md$") then
			open_outside(target.path)
			return
		end
	end

	local position = vim.fn.getpos(".")
	position[1] = vim.api.nvim_get_current_buf()
	local entry = { tagname = link.target, from = position }
	vim.cmd("normal! m'")
	if target.path ~= from then
		notes.edit(target.path)
	end
	vim.fn.settagstack(vim.api.nvim_get_current_win(), { items = { entry } }, "t")
	if target.heading ~= "" then
		jump_to_heading(target.heading)
	end
end

function M.back()
	if not pcall(vim.cmd.pop) then
		vim.notify("bloknot: no link to go back from", vim.log.levels.WARN)
	end
end

-- Notes with links to a file, as { path, file, text, links }.
function M.links_to(target)
	local sources = {}
	local paths = notes.paths()
	for _, path in ipairs(paths) do
		local file = notes.full_path(path)
		local text = notes.read(file) or ""
		-- Parsing is slow, so notes that can't have links are skipped.
		if text:find("](", 1, true) or text:find("[[", 1, true) or text:find("]:", 1, true) then
			local found = vim.tbl_filter(function(link)
				return M.resolve(link, file, paths).path == target
			end, M.parse(text))
			if #found > 0 then
				table.insert(sources, { path = path, file = file, text = text, links = found })
			end
		end
	end
	return sources
end

function M.backlinks()
	local target = notes.current()
	if not target then
		return
	end
	local found = {}
	for _, source in ipairs(M.links_to(target)) do
		if source.file ~= target then
			local lines = vim.split(source.text, "\r?\n")
			local seen = {}
			for _, link in ipairs(source.links) do
				local row, col = unpack(link.range)
				if not seen[row] then
					seen[row] = true
					local text = lines[row + 1]
					table.insert(
						found,
						{ path = source.path, line = row + 1, col = col + 1, text = text }
					)
				end
			end
		end
	end
	if #found == 0 then
		vim.notify("bloknot: no notes link here")
		return
	end
	picker.matches(found, "Backlinks")
end

-- Path to a note as written in a link, relative to the folder of another note.
function M.relative(from, to)
	local base = vim.split(vim.fs.dirname(from), "/")
	local parts = vim.split(to, "/")
	while #base > 0 and #parts > 1 and base[1] == parts[1] do
		table.remove(base, 1)
		table.remove(parts, 1)
	end
	local path = ("../"):rep(#base) .. table.concat(parts, "/")
	return (
		path:gsub("[%s()<>%%#?\\]", function(char)
			return ("%%%02X"):format(char:byte())
		end)
	)
end

function M.escape_label(title)
	return (title:gsub("[%[%]\\]", "\\%0"))
end

local function wiki_name(link, file)
	local new_path = vim.fs.relpath(bloknot.config.root, file)
	local name = vim.fs.basename(file):gsub("%.md$", "")
	local same_name = vim.iter(notes.paths()):any(function(path)
		local other = vim.fs.basename(path):gsub("%.md$", "")
		return path ~= new_path and vim.fn.tolower(other) == vim.fn.tolower(name)
	end)
	if same_name or link.target:match("^[^#|]*/") then
		return (new_path:gsub("%.md$", ""))
	end
	return name
end

-- Edits that point a link to a note's new file and title. Call it before the file
-- is renamed.
function M.retarget(link, from, new_file, old_title, new_title)
	if link.target:match("^#") then
		return {}
	end
	local first, last = unpack(link.target_bytes)
	if link.wiki then
		local rest = link.target:match("[#|].*$") or ""
		return { { first, last, wiki_name(link, new_file) .. rest } }
	end
	local rest = link.target:match("#.*$") or ""
	local edits = { { first, last, M.relative(from, new_file) .. rest } }
	if link.label == old_title or link.label == M.escape_label(old_title) then
		table.insert(edits, { link.label_bytes[1], link.label_bytes[2], M.escape_label(new_title) })
	end
	return edits
end

-- Asks for a note and adds a link to it after the cursor. In visual mode the
-- selected text becomes the link text.
function M.insert()
	local from = notes.current()
	if not from then
		return
	end
	local mode = vim.fn.mode()
	local selection
	if mode:match("[vV\22]") then
		local region = vim.fn.getregionpos(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
		local first, last = unpack(region[1])
		vim.cmd("normal! \27")
		if #region > 1 or first[3] == 0 then
			vim.notify("bloknot: select text on one line", vim.log.levels.WARN)
			return
		end
		selection = { row = first[2] - 1, col = first[3] - 1, end_col = last[3] }
	end

	local window = vim.api.nvim_get_current_win()
	picker.pick(vim.fs.relpath(bloknot.config.root, from), function(path)
		vim.api.nvim_set_current_win(window)
		require("bloknot.render").refresh()
		local target = "](" .. M.relative(from, notes.full_path(path)) .. ")"
		if not selection then
			local title = M.escape_label(notes.title(path))
			vim.api.nvim_put({ "[" .. title .. target }, "c", true, true)
			return
		end
		local row, col, end_col = selection.row, selection.col, selection.end_col
		local text = vim.api.nvim_buf_get_text(0, row, col, row, end_col, {})[1]
		local link = "[" .. text .. target
		vim.api.nvim_buf_set_text(0, row, col, row, end_col, { link })
		vim.api.nvim_win_set_cursor(0, { row + 1, col + #link - 1 })
	end)
end

return M
