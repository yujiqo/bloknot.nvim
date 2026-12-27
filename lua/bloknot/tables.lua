local edit = require("bloknot.edit")

local M = {}

local function get_line(row)
	return vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
end

local function warn(message)
	vim.notify("bloknot: " .. message, vim.log.levels.WARN)
end

-- Splits a table row into the text before it and its cells. Cells are
-- { first, text }, where first is the byte where the text starts.
local function read_row(row)
	local line = get_line(row)
	local item = edit.read_item(line)
	local start = #item.prefix + #item.marker
	local result = { prefix = line:sub(1, start), marker = item.marker, pipes = {}, cells = {} }

	local first = start
	local function add_cell(last)
		local text = line:sub(first + 1, last)
		local spaces = #text:match("^%s*")
		table.insert(result.cells, { first = first + spaces, text = vim.trim(text) })
	end
	local byte = start
	while byte < #line do
		local character = line:sub(byte + 1, byte + 1)
		if character == "\\" then
			byte = byte + 1
		elseif character == "|" then
			table.insert(result.pipes, byte)
			if byte > start then
				add_cell(byte)
			end
			first = byte + 1
		end
		byte = byte + 1
	end
	if line:sub(first + 1):find("%S") then
		add_cell(#line)
	end
	return result
end

-- The alignment of each column, or nil if it's not a delimiter row.
local function read_aligns(line)
	if #line.pipes == 0 or #line.cells == 0 then
		return
	end
	local aligns = {}
	for index, cell in ipairs(line.cells) do
		local left, right = cell.text:match("^(:?)%-+(:?)$")
		if not left then
			return
		end
		aligns[index] = left .. "-" .. right
	end
	return aligns
end

-- The table under the cursor as { first, last, lines, aligns, row, column, offset },
-- or nil. Lines has the cell texts of each row without the delimiter row. Row, column
-- and offset are the place of the cursor in lines.
local function find()
	local cursor_row, cursor_col = unpack(vim.api.nvim_win_get_cursor(0))
	cursor_row = cursor_row - 1
	if #read_row(cursor_row).pipes == 0 then
		return
	end

	local delimiter, aligns = cursor_row + 1, nil
	while delimiter > 0 do
		local text = get_line(delimiter)
		local line = text and read_row(delimiter)
		aligns = line and read_aligns(line)
		if aligns then
			break
		elseif line and #line.pipes == 0 and delimiter <= cursor_row then
			return
		end
		delimiter = delimiter - 1
	end
	if not aligns or edit.is_in_code(delimiter, #read_row(delimiter).prefix) then
		return
	end
	local header = read_row(delimiter - 1)
	if #header.pipes == 0 or #header.cells ~= #aligns then
		return
	end

	local rows, numbers = { header }, { [delimiter - 1] = 1, [delimiter] = 1 }
	local last = delimiter
	while get_line(last + 1) do
		local line = read_row(last + 1)
		if #line.pipes == 0 or line.marker ~= "" then
			break
		end
		last = last + 1
		table.insert(rows, line)
		numbers[last] = #rows
	end
	if not numbers[cursor_row] then
		return
	end

	local result = {
		first = delimiter - 1,
		last = last,
		header_prefix = header.prefix,
		prefix = read_row(delimiter).prefix,
		aligns = aligns,
		lines = {},
		row = numbers[cursor_row],
		is_delimiter = cursor_row == delimiter,
	}
	for index, line in ipairs(rows) do
		result.lines[index] = vim.tbl_map(function(cell)
			return cell.text
		end, line.cells)
		-- Text outside of the last column stays.
		while #line.cells > #aligns do
			table.insert(aligns, "-")
		end
	end
	for _, line in ipairs(result.lines) do
		while #line < #aligns do
			table.insert(line, "")
		end
	end

	local line = read_row(cursor_row)
	local column = 0
	for _, pipe in ipairs(line.pipes) do
		if pipe < cursor_col then
			column = column + 1
		end
	end
	if line.pipes[1] ~= #line.prefix then
		column = column + 1
	end
	result.column = math.min(math.max(column, 1), #aligns)
	local cell = line.cells[result.column]
	result.offset = cell and math.max(cursor_col - cell.first, 0) or 0
	return result
end

-- Writes a table in the style of prettier and puts the cursor into a cell.
local function write(tbl, row, column, offset)
	local widths = {}
	for index in ipairs(tbl.aligns) do
		widths[index] = 3
		for _, line in ipairs(tbl.lines) do
			widths[index] = math.max(widths[index], vim.fn.strdisplaywidth(line[index]))
		end
	end

	local delimiter = {}
	for index, align in ipairs(tbl.aligns) do
		delimiter[index] = align:gsub("%-", ("-"):rep(widths[index] - #align + 1))
	end
	local texts, cursor = {}, nil
	for number, line in ipairs(tbl.lines) do
		local text = number == 1 and tbl.header_prefix or tbl.prefix
		for index, cell in ipairs(line) do
			local free = widths[index] - vim.fn.strdisplaywidth(cell)
			local align = tbl.aligns[index]
			local left = align == "-:" and free or align == ":-:" and math.floor(free / 2) or 0
			text = text .. "| " .. (" "):rep(left)
			if number == row and index == column then
				cursor = #text + math.min(offset, #cell)
			end
			text = text .. cell .. (" "):rep(free - left) .. " "
		end
		table.insert(texts, text .. "|")
		if number == 1 then
			table.insert(texts, tbl.prefix .. "| " .. table.concat(delimiter, " | ") .. " |")
		end
	end
	vim.api.nvim_buf_set_lines(0, tbl.first, tbl.last + 1, false, texts)
	vim.api.nvim_win_set_cursor(0, { tbl.first + (row == 1 and 1 or row + 1), cursor })
end

local function add_row(tbl, row)
	table.insert(tbl.lines, row, vim.fn["repeat"]({ "" }, #tbl.aligns))
end

local function start_insert()
	vim.api.nvim_feedkeys("i", "ni", false)
end

-- Adds an empty table with two columns below the cursor, or on an empty line.
function M.new()
	if find() then
		warn("the cursor is already in a table")
		return
	end
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	local line = get_line(row)
	local prefix = edit.read_item(line).prefix
	local empty = vim.trim(prefix)
	local function is_blank(text)
		return not text or not text:find("[^%s>]")
	end

	local first = is_blank(line) and row or row + 1
	local before = first > 0 and get_line(first - 1) or nil
	local after = get_line(row + 1)
	local lines = { prefix }
	if not is_blank(before) then
		table.insert(lines, 1, empty)
	end
	if not is_blank(after) then
		table.insert(lines, empty)
	end
	vim.api.nvim_buf_set_lines(0, first, row + 1, false, lines)
	local table_row = is_blank(before) and first or first + 1
	write({
		first = table_row,
		last = table_row,
		header_prefix = prefix,
		prefix = prefix,
		aligns = { "-", "-" },
		lines = { { "", "" }, { "", "" } },
	}, 1, 1, 0)
	start_insert()
end

-- Tab and Shift-Tab in insert mode: go to the end of the text in the next or previous
-- cell. After the last cell comes a new row.
function M.move(step)
	local tbl = find()
	if not tbl then
		if vim.snippet.active({ direction = step }) then
			vim.snippet.jump(step)
		else
			local key = step == 1 and "<Tab>" or "<S-Tab>"
			vim.api.nvim_feedkeys(vim.keycode(key), "ni", false)
		end
		return
	end
	local row, column = tbl.row, tbl.column + step
	if column > #tbl.aligns then
		row, column = row + 1, 1
	elseif column < 1 and row > 1 then
		row, column = row - 1, #tbl.aligns
	end
	column = math.max(column, 1)
	if row > #tbl.lines then
		add_row(tbl, row)
	end
	write(tbl, row, column, math.huge)
end

-- Enter in a table: goes to the cell below. After the last row comes a new row, and an
-- empty last row ends the table. Returns false outside of tables.
function M.enter()
	local tbl = find()
	if not tbl then
		return false
	end
	local is_last = tbl.row == #tbl.lines
	if not is_last then
		write(tbl, tbl.row + 1, tbl.column, math.huge)
	elseif tbl.row > 1 and table.concat(tbl.lines[tbl.row]) == "" then
		table.remove(tbl.lines)
		write(tbl, 1, 1, 0)
		-- Without an empty line, the next text would be a row of the table.
		local row = tbl.last
		vim.api.nvim_buf_set_lines(0, row, row, false, { vim.trim(tbl.prefix), tbl.prefix })
		vim.api.nvim_win_set_cursor(0, { row + 2, #tbl.prefix })
	else
		add_row(tbl, tbl.row + 1)
		write(tbl, tbl.row + 1, 1, 0)
	end
	return true
end

-- "o" and "O" in a table: add a row. Returns false outside of tables and for a line
-- above the table.
function M.open(is_above)
	local tbl = find()
	if not tbl or (is_above and tbl.row == 1 and not tbl.is_delimiter) then
		return false
	end
	local row = (is_above and tbl.row > 1) and tbl.row or tbl.row + 1
	add_row(tbl, row)
	write(tbl, row, 1, 0)
	start_insert()
	return true
end

local function find_or_warn()
	local tbl = find()
	if not tbl then
		warn("the cursor is not in a table")
	end
	return tbl
end

-- Adds a column left (0) or right (1) of the cursor.
function M.add_column(side)
	local tbl = find_or_warn()
	if not tbl then
		return
	end
	local column = tbl.column + side
	table.insert(tbl.aligns, column, "-")
	for _, line in ipairs(tbl.lines) do
		table.insert(line, column, "")
	end
	write(tbl, 1, column, 0)
	start_insert()
end

function M.delete_column()
	local tbl = find_or_warn()
	if not tbl then
		return
	end
	if #tbl.aligns == 1 then
		warn("a table needs at least one column")
		return
	end
	table.remove(tbl.aligns, tbl.column)
	for _, line in ipairs(tbl.lines) do
		table.remove(line, tbl.column)
	end
	write(tbl, tbl.row, math.min(tbl.column, #tbl.aligns), 0)
end

-- Changes the alignment of a column: left, center, right and left again.
function M.align()
	local tbl = find_or_warn()
	if not tbl then
		return
	end
	local next_aligns = { ["-"] = ":-:", [":-"] = ":-:", [":-:"] = "-:", ["-:"] = "-" }
	tbl.aligns[tbl.column] = next_aligns[tbl.aligns[tbl.column]]
	write(tbl, tbl.row, tbl.column, tbl.offset)
end

return M
