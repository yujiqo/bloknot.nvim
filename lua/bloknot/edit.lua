local M = {}

local STYLES = {
	bold = { node = "strong_emphasis", mark = "**" },
	italic = { node = "emphasis", mark = "_" },
	strikethrough = { node = "strikethrough", mark = "~~" },
	code = { node = "code_span", mark = "`" },
}

local function get_line(row)
	return vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
end

local function replace(row, col, end_col, text)
	vim.api.nvim_buf_set_text(0, row, col, row, end_col, { text })
end

-- Splits "> - [ ] text" into the prefix "> ", the marker "- ", the box "[ ] " and
-- the text. Parts that are missing are "".
function M.read_item(line)
	local prefix = line:match("^[%s>]*")
	local rest = line:sub(#prefix + 1)
	local marker = rest:match("^[-*+]%s+") or rest:match("^%d+[.)]%s+") or ""
	rest = rest:sub(#marker + 1)
	local box = marker ~= "" and (rest:match("^%[[ xX]%]%s+") or rest:match("^%[[ xX]%]$")) or ""
	return { prefix = prefix, marker = marker, box = box, text = rest:sub(#box + 1) }
end

-- Marks that follow the selected text while it's edited.
local namespace = vim.api.nvim_create_namespace("bloknot_edit")

-- The selected part of each line as { row, col, end_col }, or nil outside visual
-- mode. Leaves visual mode. Also returns a function that selects the text again.
local function take_selection()
	local mode = vim.fn.mode()
	if not mode:match("^[vV\22]") then
		return
	end
	local regions = {}
	local region = vim.fn.getregionpos(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
	for _, range in ipairs(region) do
		local first, last = unpack(range)
		table.insert(regions, {
			row = first[2] - 1,
			col = math.max(first[3] - 1, 0),
			end_col = last[3],
		})
	end
	local is_backwards = vim.fn.getpos(".")[2] < vim.fn.getpos("v")[2]
		or (vim.fn.line(".") == vim.fn.line("v") and vim.fn.col(".") < vim.fn.col("v"))
	vim.cmd("normal! \27")

	local first, last = regions[1], regions[#regions]
	local start_mark = vim.api.nvim_buf_set_extmark(0, namespace, first.row, first.col, {})
	local end_mark = vim.api.nvim_buf_set_extmark(0, namespace, last.row, last.end_col, {
		right_gravity = false,
	})
	local function select_again()
		local start = vim.api.nvim_buf_get_extmark_by_id(0, namespace, start_mark, {})
		local stop = vim.api.nvim_buf_get_extmark_by_id(0, namespace, end_mark, {})
		vim.api.nvim_buf_clear_namespace(0, namespace, 0, -1)
		if stop[2] > 0 then
			-- The mark is after the last character, the cursor has to be on it.
			local line = get_line(stop[1])
			stop[2] = stop[2] - 1 + vim.str_utf_start(line, stop[2])
		end
		if is_backwards then
			start, stop = stop, start
		end
		vim.api.nvim_win_set_cursor(0, { start[1] + 1, start[2] })
		vim.cmd("normal! " .. mode)
		vim.api.nvim_win_set_cursor(0, { stop[1] + 1, stop[2] })
	end
	return regions, select_again
end

local function find_block(row, col, pattern)
	local parser = vim.treesitter.get_parser(0, "markdown")
	parser:parse()
	local node = parser:trees()[1]:root():named_descendant_for_range(row, col, row, col)
	while node and not node:type():match(pattern) do
		node = node:parent()
	end
	return node
end

function M.is_in_code(row, col)
	return find_block(row, col, "code_block$") ~= nil or find_block(row, col, "metadata$") ~= nil
end

-- Leaves out list markers, heading signs and spaces around the text.
local function trim(region)
	local line = get_line(region.row)
	local item = M.read_item(line)
	local text_start = #item.prefix + #item.marker + #item.box + #item.text:match("^#*%s*")
	local col = math.max(region.col, text_start)
	local text = line:sub(col + 1, region.end_col)
	region.col = col + #text:match("^%s*")
	region.end_col = col + #text:gsub("%s+$", "")
	return region.col < region.end_col
end

local function word_at_cursor()
	local row, cursor = unpack(vim.api.nvim_win_get_cursor(0))
	local line, start = get_line(row - 1), 0
	while true do
		local _, first, last = unpack(vim.fn.matchstrpos(line, "\\k\\+", start))
		if first == -1 or first > cursor then
			return
		elseif cursor < last then
			return { row = row - 1, col = first, end_col = last }
		end
		start = last
	end
end

-- Text that already has a style, as { row, col, end_row, end_col, size }. Size is
-- the length of the marks on each side.
local function find_styled(style)
	local found = {}
	local parser = vim.treesitter.get_parser(0, "markdown")
	local query = vim.treesitter.query.parse("markdown_inline", "(" .. style.node .. ") @node")
	parser:parse(true)
	parser:for_each_tree(function(tree, language_tree)
		if language_tree:lang() ~= "markdown_inline" then
			return
		end
		for _, node in query:iter_captures(tree:root(), 0) do
			local row, col, end_row, end_col = node:range()
			local text = vim.treesitter.get_node_text(node, 0)
			local size = #style.mark
			if style.node == "strikethrough" then
				size = math.min(#text:match("^~*"), 2)
			elseif style.node == "code_span" then
				size = #text:match("^`*")
				-- `` a`b `` has spaces that belong to the marks.
				if
					text:sub(size + 1, size + 1) == " "
					and text:sub(-size - 1, -size - 1) == " "
				then
					size = size + 1
				end
			end
			table.insert(found, {
				row = row,
				col = col,
				end_row = end_row,
				end_col = end_col,
				size = size,
			})
		end
	end)
	return found
end

local function is_before(row, col, other_row, other_col)
	return row < other_row or (row == other_row and col <= other_col)
end

local function find_around(styled, region)
	for _, node in ipairs(styled) do
		if
			is_before(node.row, node.col, region.row, region.col)
			and is_before(region.row, region.end_col, node.end_row, node.end_col)
		then
			return node
		end
	end
end

local function remove_marks(node)
	replace(node.end_row, node.end_col - node.size, node.end_col, "")
	replace(node.row, node.col, node.col + node.size, "")
end

-- Returns the length of the mark before the text.
local function add_marks(style, region)
	local line = get_line(region.row)
	local text = line:sub(region.col + 1, region.end_col)
	local open, close = style.mark, style.mark
	if style.node == "code_span" and text:find("`", 1, true) then
		open, close = "`` ", " ``"
	elseif style.node == "emphasis" then
		-- "_" doesn't work inside a word.
		local around = line:sub(region.col, region.col)
			.. line:sub(region.end_col + 1, region.end_col + 1)
		if around:find("[%w\128-\255]") then
			open, close = "*", "*"
		end
	end
	replace(region.row, region.end_col, region.end_col, close)
	replace(region.row, region.col, region.col, open)
	return #open
end

-- Puts ``` lines around some lines, or removes them if the lines are in a code block.
local function toggle_code_block(first, last)
	local col = #M.read_item(get_line(first)).prefix
	local block = find_block(first, col, "^fenced_code_block$")
	if block then
		local open = block:start()
		local delimiter = block:named_child(block:named_child_count() - 1)
		local close = delimiter:start()
		local is_closed = close > open and delimiter:type() == "fenced_code_block_delimiter"
		if not is_closed or last <= close then
			if is_closed then
				local before, line = get_line(close - 1), get_line(close)
				vim.api.nvim_buf_set_text(0, close - 1, #before, close, #line, {})
			end
			vim.api.nvim_buf_set_lines(0, open, open + 1, false, {})
			return
		end
	end

	local prefix
	local fence = "```"
	for _, line in ipairs(vim.api.nvim_buf_get_lines(0, first, last + 1, false)) do
		if line:find("%S") then
			prefix = prefix or M.read_item(line).prefix
			while not vim.startswith(line, prefix) do
				prefix = prefix:sub(1, -2)
			end
		end
		for ticks in line:gmatch("`+") do
			fence = #ticks >= #fence and ticks .. "`" or fence
		end
	end
	if not prefix then
		return
	end
	-- Outside of lists and quotes, spaces at the start belong to the code.
	if not prefix:find(">", 1, true) and not find_block(first, col, "^list_item$") then
		prefix = ""
	end
	vim.api.nvim_buf_set_lines(0, last + 1, last + 1, false, { prefix .. fence })
	vim.api.nvim_buf_set_lines(0, first, first, false, { prefix .. fence })
end

local function format_selection(style, selection, styled)
	local regions = vim.tbl_filter(trim, selection)
	if #regions == 0 then
		return
	end
	if find_around(styled, regions[1]) then
		local removed = {}
		for index = #regions, 1, -1 do
			local around = find_around(styled, regions[index])
			if around and not removed[around] then
				removed[around] = true
				remove_marks(around)
			end
		end
		return
	end
	for index = #regions, 1, -1 do
		local region = regions[index]
		if not find_around(styled, region) then
			for number = #styled, 1, -1 do
				local node = styled[number]
				local inside = node.row == region.row
					and node.end_row == region.row
					and region.col <= node.col
					and node.end_col <= region.end_col
				if inside then
					remove_marks(node)
					region.end_col = region.end_col - 2 * node.size
				end
			end
			add_marks(style, region)
		end
	end
end

-- Adds a style to the selection or the word under the cursor, or removes it.
function M.format(name)
	local style = STYLES[name]
	local cursor = vim.api.nvim_win_get_cursor(0)
	local mode = vim.fn.mode()
	local selection, select_again = take_selection()
	if selection and name == "code" and #selection > 1 and mode ~= "\22" then
		toggle_code_block(selection[1].row, selection[#selection].row)
		select_again()
		return
	end

	local styled = find_styled(style)
	if not selection then
		local row, col = cursor[1] - 1, cursor[2]
		local around = find_around(styled, { row = row, col = col, end_col = col + 1 })
		if around then
			remove_marks(around)
			local first = around.row == row and around.col or 0
			local shift = around.row == row and around.size or 0
			vim.api.nvim_win_set_cursor(0, { row + 1, math.max(col - shift, first) })
			return
		end
		local word = word_at_cursor()
		if word then
			vim.api.nvim_win_set_cursor(0, { row + 1, col + add_marks(style, word) })
		end
		return
	end

	format_selection(style, selection, styled)
	select_again()
end

-- Checks or unchecks the current line or all selected lines. Lines without a
-- checkbox get one.
function M.checkbox()
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	local lines, has_box, has_open = {}, false, false
	local selection, select_again = take_selection()
	for _, region in ipairs(selection or { { row = row } }) do
		local item = M.read_item(get_line(region.row))
		if item.marker .. item.text ~= "" and not item.text:match("^#+%s") then
			table.insert(lines, { row = region.row, item = item })
			has_box = has_box or item.box ~= ""
			has_open = has_open or vim.startswith(item.box, "[ ]")
		end
	end
	for _, line in ipairs(lines) do
		local item = line.item
		local col = #item.prefix + #item.marker
		if item.box ~= "" then
			replace(line.row, col + 1, col + 2, has_open and "x" or " ")
		elseif not has_box then
			replace(line.row, col, col, item.marker == "" and "- [ ] " or "[ ] ")
		end
	end
	if select_again then
		select_again()
	end
end

-- Calls on_item for each item of the same numbered list below or above a row, until
-- it returns false.
local function each_numbered(row, step, prefix, on_item)
	row = row + step
	while row >= 0 do
		local line = get_line(row)
		if not line then
			return
		end
		local item = M.read_item(line)
		local number = item.marker:match("^%d+")
		if item.prefix == prefix and number then
			if on_item(row, number) == false then
				return
			end
		elseif line:find("%S") and #item.prefix <= #prefix then
			return
		end
		row = row + step
	end
end

-- The marker for a new item below or above a row. Updates the numbers of the items
-- after it.
local function new_marker(row, item, is_above)
	local number = item.marker:match("^%d+")
	if not number then
		return item.marker
	end
	-- In a list like "1. 1. 1." all items keep the same number.
	local all_same = false
	for _, step in ipairs({ -1, 1 }) do
		each_numbered(row, step, item.prefix, function(_, other)
			all_same = all_same or other == number
			return false
		end)
	end
	if all_same then
		return item.marker
	end
	local new_number = tonumber(number) + 1
	local expected = new_number
	each_numbered(row, 1, item.prefix, function(other_row, other)
		expected = expected + 1
		replace(other_row, #item.prefix, #item.prefix + #other, tostring(expected))
	end)
	if is_above then
		replace(row, #item.prefix, #item.prefix + #number, tostring(new_number))
		return item.marker
	end
	return tostring(new_number) .. item.marker:sub(#number + 1)
end

-- Enter in insert mode: starts the next item of a list or the next line of a quote.
-- On an empty item it ends the list. In a table it goes to the next row.
function M.continue()
	if vim.fn.pumvisible() == 0 and require("bloknot.tables").enter() then
		return
	end
	local position = vim.api.nvim_win_get_cursor(0)
	local row, col = position[1] - 1, position[2]
	local line = get_line(row)
	local item = M.read_item(line)
	local start = #item.prefix + #item.marker + #item.box
	local is_quote = item.prefix:find(">", 1, true) ~= nil
	if
		(item.marker == "" and not is_quote)
		or col < start
		or vim.fn.pumvisible() == 1
		or M.is_in_code(row, col)
	then
		vim.api.nvim_feedkeys(vim.keycode("<CR>"), "ni", false)
		return
	end

	if item.text == "" then
		local rest = item.marker ~= "" and is_quote and item.prefix or ""
		replace(row, 0, #line, rest)
		vim.api.nvim_win_set_cursor(0, { row + 1, #rest })
		return
	end
	local box = item.box ~= "" and "[ ] " or ""
	local beginning = item.prefix .. new_marker(row, item, false) .. box
	local after = line:sub(col + 1):gsub("^%s+", "")
	vim.api.nvim_buf_set_text(0, row, col, row, #line, { "", beginning .. after })
	vim.api.nvim_win_set_cursor(0, { row + 2, #beginning })
end

-- "o" and "O": open a line below or above. In a table it's a new row, in a list it's a new item, in a quote the
-- next line of the quote.
function M.open(key)
	if require("bloknot.tables").open(key == "O") then
		return
	end
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	local item = M.read_item(get_line(row))
	local is_quote = item.prefix:find(">", 1, true) ~= nil
	if (item.marker == "" and not is_quote) or M.is_in_code(row, #item.prefix) then
		vim.api.nvim_feedkeys(vim.v.count1 .. key, "ni", false)
		return
	end

	local is_above = key == "O"
	local box = item.box ~= "" and "[ ] " or ""
	local beginning = item.prefix .. new_marker(row, item, is_above) .. box
	local new_row = is_above and row or row + 1
	vim.api.nvim_buf_set_lines(0, new_row, new_row, false, { beginning })
	vim.api.nvim_win_set_cursor(0, { new_row + 1, 0 })
	vim.api.nvim_feedkeys("A", "ni", false)
end

return M
