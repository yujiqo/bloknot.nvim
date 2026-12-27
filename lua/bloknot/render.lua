-- Neovim itself hides the marks of bold, italic, code and links when 'conceallevel'
-- is 2. This adds the rest. Insert and visual mode show the markdown code.
local bloknot = require("bloknot")
local images = require("bloknot.images")

local M = {}

local namespace = vim.api.nvim_create_namespace("bloknot_render")
local enabled = true

local HIGHLIGHTS = {
	BloknotHeading = { bold = true },
	BloknotBullet = { link = "Special" },
	BloknotUnchecked = { link = "Special" },
	BloknotChecked = { link = "Comment" },
	BloknotQuote = { link = "Comment" },
	BloknotCode = { link = "CursorLine" },
	BloknotLink = { underline = true },
	BloknotTable = { link = "Comment" },
}

local BLOCKS = vim.treesitter.query.parse(
	"markdown",
	[[
	(atx_heading [
		(atx_h1_marker) (atx_h2_marker) (atx_h3_marker)
		(atx_h4_marker) (atx_h5_marker) (atx_h6_marker)
	] @heading)
	[(list_marker_minus) (list_marker_plus) (list_marker_star)] @bullet
	(task_list_marker_unchecked) @unchecked
	(task_list_marker_checked) @checked
	[(block_quote_marker) (block_continuation)] @quote
	(fenced_code_block) @code
	(pipe_table) @table
	]]
)

local INLINES = vim.treesitter.query.parse(
	"markdown_inline",
	[[
	(inline_link (link_text) @link)
	(full_reference_link (link_text) @link)
	(collapsed_reference_link (link_text) @link)
	(image (image_description) @link)
	(image) @image
	(uri_autolink) @link
	(code_span) @code
	(shortcut_link) @shortcut
	(backslash_escape) @escape
	]]
)

-- Remembers the highlight of a part of a line, for text that is drawn as virtual text.
local function remember_style(page, row, col, end_col, highlight)
	page.styles[row] = page.styles[row] or {}
	table.insert(page.styles[row], { first = col, last = end_col, highlight = highlight })
end

local function mark(page, row, col, end_col, opts)
	opts.end_col = end_col
	if opts.hl_group and (opts.end_row or row) == row then
		remember_style(page, row, col, end_col, opts.hl_group)
	end
	vim.api.nvim_buf_set_extmark(page.buffer, namespace, row, col, opts)
end

-- Remembers what a concealed part of a line looks like, to measure text.
local function remember_conceal(page, row, col, end_col, text)
	local conceals = page.conceals[row] or {}
	page.conceals[row] = conceals
	for byte = col, end_col - 1 do
		conceals[byte] = byte == col and text or ""
	end
end

local function conceal(page, row, col, end_col, text, highlight)
	-- The priority is higher than that of Neovim's own conceals.
	mark(page, row, col, end_col, { conceal = text, hl_group = highlight, priority = 200 })
	remember_conceal(page, row, col, end_col, text)
end

local function add_text(page, row, col, text)
	mark(page, row, col, nil, {
		virt_text = { { text, "BloknotTable" } },
		virt_text_pos = "inline",
	})
end

local BLOCK_RENDERERS = {
	heading = function(page, node)
		local row, col, _, end_col = node:range()
		local line = page.lines[row + 1]
		local level = end_col - col
		conceal(page, row, col, end_col + #line:match("^%s*", end_col + 1), "")
		if level > 3 then
			return
		end
		mark(page, row, col, #line, { hl_group = "BloknotHeading" })
		if level < 3 then
			page.rules[row] = level
		end
	end,
	bullet = function(page, node)
		local row, col, _, end_col = node:range()
		local start = page.lines[row + 1]:find("[-+*]", col + 1)
		local next = node:next_named_sibling()
		if next and vim.startswith(next:type(), "task_list_marker") then
			conceal(page, row, start - 1, end_col, "")
		else
			conceal(page, row, start - 1, start, "•", "BloknotBullet")
		end
	end,
	unchecked = function(page, node)
		local row, col, _, end_col = node:range()
		conceal(page, row, col, end_col, "☐", "BloknotUnchecked")
	end,
	checked = function(page, node)
		local row, col, _, end_col = node:range()
		conceal(page, row, col, end_col, "☑", "BloknotChecked")
	end,
	quote = function(page, node)
		local row, col, _, end_col = node:range()
		local start = page.lines[row + 1]:sub(1, end_col):find(">", col + 1, true)
		if start then
			local quote = page.quotes[row] or { first = start, last = end_col }
			quote.first = math.min(quote.first, start)
			quote.last = math.max(quote.last, end_col)
			page.quotes[row] = quote
		end
	end,
	code = function(page, node)
		local first, _, last, last_col = node:range()
		if last_col == 0 then
			last = last - 1
		end
		-- The line with the closing ``` looks empty, so it gets no background.
		local final = node:child(node:child_count() - 1)
		if final:type() == "fenced_code_block_delimiter" and final:range() > first then
			last = last - 1
		end
		for row = first, last do
			mark(page, row, 0, nil, { line_hl_group = "BloknotCode" })
		end
	end,
	table = function(page, node)
		table.insert(page.tables, node)
	end,
}

local function render_shortcut(page, node)
	local row, col, end_row, end_col = node:range()
	if row ~= end_row then
		return
	end
	local line = page.lines[row + 1]
	local text = line:sub(col + 2, end_col - 1)
	if line:sub(col, col) == "[" and line:sub(end_col + 1, end_col + 1) == "]" then
		-- [[note|text]] shows only the text.
		local hidden = #(text:match("^[^|]*|") or "")
		conceal(page, row, col - 1, col + 1 + hidden, "")
		conceal(page, row, end_col - 1, end_col + 1, "")
		mark(page, row, col + 1 + hidden, end_col - 1, { hl_group = "BloknotLink" })
	elseif page.definitions[text:lower()] then
		mark(page, row, col + 1, end_col - 1, { hl_group = "BloknotLink" })
	else
		-- This is normal text, but Neovim hides its brackets like in a link.
		conceal(page, row, col, col + 1, "[", "Normal")
		conceal(page, row, end_col - 1, end_col, "]", "Normal")
	end
end

local function find_image(page, node)
	local target, label
	for child in node:iter_children() do
		if child:type() == "link_destination" then
			target = vim.treesitter.get_node_text(child, page.buffer)
		elseif child:type() == "image_description" then
			label = vim.treesitter.get_node_text(child, page.buffer)
		end
	end
	if target then
		local row = node:end_()
		table.insert(page.images, {
			row = row,
			indent = #page.lines[row + 1]:match("^%s*"),
			target = target:match("^<(.*)>$") or target,
			label = label or "",
		})
	end
end

local function render_inline(page, root)
	if #page.tables > 0 or next(page.rules) then
		local query = vim.treesitter.query.get("markdown_inline", "highlights")
		for id, node, metadata in query:iter_captures(root, page.buffer) do
			local text = metadata.conceal or (metadata[id] and metadata[id].conceal)
			local row, col, end_row, end_col = node:range()
			local name = query.captures[id]
			if row == end_row then
				if text then
					remember_conceal(page, row, col, end_col, text)
				elseif vim.startswith(name, "markup") then
					remember_style(page, row, col, end_col, "@" .. name .. ".markdown_inline")
				end
			end
		end
	end
	for id, node in INLINES:iter_captures(root, page.buffer) do
		local name = INLINES.captures[id]
		if name == "shortcut" then
			render_shortcut(page, node)
		elseif name == "image" then
			find_image(page, node)
		elseif name == "escape" then
			local row, col = node:range()
			conceal(page, row, col, col + 1, "")
		else
			local row, col, end_row, end_col = node:range()
			local highlight = name == "code" and "BloknotCode" or "BloknotLink"
			mark(page, row, col, end_col, { end_row = end_row, hl_group = highlight })
		end
	end
end

local function render_quotes(page)
	for row, quote in pairs(page.quotes) do
		local text = page.lines[row + 1]:sub(quote.first, quote.last):gsub(">", "▎")
		mark(page, row, quote.first - 1, nil, {
			virt_text = { { text, "BloknotQuote" } },
			virt_text_pos = "overlay",
			virt_text_repeat_linebreak = true,
		})
	end
end

local function visible_width(page, row, first, last)
	local line = page.lines[row + 1]
	local conceals = page.conceals[row] or {}
	local shown = {}
	for byte = first, last - 1 do
		table.insert(shown, conceals[byte] or line:sub(byte + 1, byte + 1))
	end
	return vim.fn.strdisplaywidth(table.concat(shown))
end

-- A line below the text, thick for level 1 and thin for level 2.
local function render_rules(page)
	for row, level in pairs(page.rules) do
		local width = visible_width(page, row, 0, #page.lines[row + 1])
		local rule = (level == 1 and "━" or "─"):rep(width)
		local highlight = "@markup.heading." .. level .. ".markdown"
		mark(page, row, 0, nil, { virt_lines = { { { rule, highlight } } } })
	end
end

-- Finds the cells of a table row. Columns are bytes counted from 0. Spaces around
-- the text of a cell are between first and text_first, and text_last and last.
local function read_row(page, node)
	local row, col = node:range()
	local line = page.lines[row + 1]:gsub("%s+$", "")
	local result = { row = row, first = col, last = #line, pipes = {}, cells = {} }

	local function add_cell(first, last)
		local text = line:sub(first + 1, last)
		local left = #text:match("^%s*")
		local right = left < #text and #text:match("%s*$") or 0
		table.insert(result.cells, {
			first = first,
			last = last,
			text_first = first + left,
			text_last = last - right,
			width = visible_width(page, row, first + left, last - right),
		})
	end

	local start = col
	for child in node:iter_children() do
		if child:type() == "|" then
			local _, pipe = child:range()
			table.insert(result.pipes, pipe)
			if pipe > col then
				add_cell(start, pipe)
			end
			start = pipe + 1
		end
	end
	result.open_start = result.pipes[1] ~= col
	result.open_end = start < #line
	if result.open_end then
		add_cell(start, #line)
	end
	return result
end

-- How many spaces go left and right of a cell's text.
local function padding(cell, width, align)
	local free = width - cell.width
	if cell.text_first == cell.text_last then
		return width + 2, 0
	elseif align == "right" then
		return free + 1, 1
	elseif align == "center" then
		return math.floor(free / 2) + 1, math.ceil(free / 2) + 1
	end
	return 1, free + 1
end

local function render_row(page, line, widths, aligns)
	local function set_spaces(first, last, wanted)
		local extra = last - first - wanted
		if extra > 0 then
			conceal(page, line.row, last - extra, last, "")
		elseif extra < 0 then
			add_text(page, line.row, last, (" "):rep(-extra))
		end
	end

	if line.open_start then
		add_text(page, line.row, line.first, "│")
	end
	for index, cell in ipairs(line.cells) do
		local left, right = padding(cell, widths[index], aligns[index])
		set_spaces(cell.first, cell.text_first, left)
		set_spaces(cell.text_last, cell.last, right)
	end
	for _, pipe in ipairs(line.pipes) do
		conceal(page, line.row, pipe, pipe + 1, "│", "BloknotTable")
	end
	local ending = line.open_end and "│" or ""
	for index = #line.cells + 1, #widths do
		ending = ending .. (" "):rep(widths[index] + 2) .. "│"
	end
	if ending ~= "" then
		add_text(page, line.row, line.last, ending)
	end
end

-- Neovim wraps a line by its full length, also counting concealed text.
local function fits(page, lines, widths, aligns)
	for _, line in ipairs(lines) do
		local needed = vim.fn.strdisplaywidth(page.lines[line.row + 1])
			+ (line.open_start and 1 or 0)
			+ (line.open_end and 1 or 0)
		for index, width in ipairs(widths) do
			local cell = line.cells[index]
			if cell then
				local left, right = padding(cell, width, aligns[index])
				needed = needed
					+ math.max(0, left - (cell.text_first - cell.first))
					+ math.max(0, right - (cell.last - cell.text_last))
			else
				needed = needed + width + 3
			end
		end
		if needed > page.width then
			return false
		end
	end
	return true
end

local function border(widths, left, middle, right)
	local parts = vim.tbl_map(function(width)
		return ("─"):rep(width + 2)
	end, widths)
	return left .. table.concat(parts, middle) .. right
end

-- Makes the widest columns narrower until all fit. Returns nil if there's no space.
local function shrink(widths, available)
	local result, open = {}, #widths
	while open > 0 do
		local share = math.floor(available / open)
		local found = false
		for index, width in ipairs(widths) do
			if not result[index] and width <= share then
				result[index] = width
				available = available - width
				open = open - 1
				found = true
			end
		end
		if not found then
			if share < 5 then
				return
			end
			for index in ipairs(widths) do
				if not result[index] then
					result[index] = math.floor(available / open)
					available = available - result[index]
					open = open - 1
				end
			end
		end
	end
	return result
end

-- The visible characters of a cell as { text, width, highlights }.
local function read_characters(page, row, cell)
	local line = page.lines[row + 1]
	local conceals = page.conceals[row] or {}
	local characters = {}
	local byte = cell.text_first
	while byte < cell.text_last do
		local size = 1
		local text = conceals[byte]
		if not text then
			size = vim.str_utf_end(line, byte + 1) + 1
			text = line:sub(byte + 1, byte + size)
		end
		if text ~= "" then
			local highlights = {}
			for _, style in ipairs(page.styles[row] or {}) do
				if style.first <= byte and byte < style.last then
					table.insert(highlights, style.highlight)
				end
			end
			local width = vim.fn.strdisplaywidth(text)
			table.insert(characters, { text = text, width = width, highlights = highlights })
		end
		byte = byte + size
	end
	return characters
end

-- Splits characters into lines, at spaces if possible.
local function wrap(characters, width)
	local lines, line, used, space = {}, {}, 0, nil
	for _, character in ipairs(characters) do
		if used + character.width > width then
			local rest = {}
			if character.text ~= " " and space then
				rest = vim.list_slice(line, space + 1)
				line = vim.list_slice(line, 1, space - 1)
			end
			table.insert(lines, line)
			line, used, space = rest, 0, nil
			for _, moved in ipairs(rest) do
				used = used + moved.width
			end
		end
		if character.text ~= " " or #line > 0 then
			table.insert(line, character)
			used = used + character.width
			if character.text == " " then
				space = #line
			end
		end
	end
	table.insert(lines, line)
	return lines
end

-- A row of a wide table as virtual lines. Each one is a list of { text, highlights }.
local function draw_row(page, line, widths, aligns, is_header)
	local cells, height = {}, 1
	for index, width in ipairs(widths) do
		local cell = line.cells[index]
		cells[index] = cell and wrap(read_characters(page, line.row, cell), width) or {}
		height = math.max(height, #cells[index])
	end

	local drawn = {}
	for number = 1, height do
		local chunks = { { "│", "BloknotTable" } }
		for index, width in ipairs(widths) do
			local characters = cells[index][number] or {}
			local free = width
			for _, character in ipairs(characters) do
				free = free - character.width
			end
			local left = aligns[index] == "right" and free
				or aligns[index] == "center" and math.floor(free / 2)
				or 0
			table.insert(chunks, { (" "):rep(left + 1) })
			for _, character in ipairs(characters) do
				local highlights = character.highlights
				if is_header then
					highlights = vim.list_extend({ "@markup.heading.markdown" }, highlights)
				end
				table.insert(chunks, { character.text, highlights })
			end
			table.insert(chunks, { (" "):rep(free - left + 1) })
			table.insert(chunks, { "│", "BloknotTable" })
		end
		table.insert(drawn, chunks)
	end
	return drawn
end

-- Bytes where the screen rows of a wrapped line start.
local function get_wrap_starts(window, row)
	local range = { start_row = row, end_row = row }
	local starts = { 0 }
	for height = 1, vim.api.nvim_win_text_height(window, range).all - 1 do
		range.max_height = height
		local column = vim.api.nvim_win_text_height(window, range).end_vcol + 1
		table.insert(starts, vim.fn.virtcol2col(window, row + 1, column) - 1)
	end
	return starts
end

-- Draws a table that doesn't fit into the window, with wrapped cells. Its lines are
-- hidden and drawn as virtual lines. Only the line with the cursor stays, with the
-- drawing over it, so the cursor is never on a hidden line.
local function render_wide_table(page, lines, delimiter, natural_widths, aligns)
	local indent = delimiter.first
	local widths = shrink(natural_widths, page.width - indent - 3 * #natural_widths - 1)
	if not widths or not page.window then
		return
	end

	local function text_line(text)
		return { { text, "BloknotTable" } }
	end
	local rows = {}
	for index, line in ipairs(lines) do
		local drawn = draw_row(page, line, widths, aligns, index == 1)
		table.insert(rows, { row = line.row, drawn = drawn })
	end
	local middle = text_line(border(widths, "├", "┼", "┤"))
	table.insert(rows, 2, { row = delimiter.row, drawn = { middle } })

	local first, last = rows[1].row, rows[#rows].row
	table.insert(page.wide_tables, { first = first, last = last })
	local cursor_line
	local above = { text_line(border(widths, "┌", "┬", "┐")) }
	local below = {}
	for _, row in ipairs(rows) do
		if row.row == page.cursor_row then
			cursor_line = row
		else
			vim.list_extend(cursor_line and below or above, row.drawn)
		end
	end
	table.insert(cursor_line and below or above, text_line(border(widths, "└", "┴", "┘")))

	if cursor_line then
		-- The markdown code can take more screen rows than the drawing, for example
		-- when a formatter fills all cells with spaces. Those rows show the next lines
		-- of the table.
		local drawn = vim.list_extend(vim.list_slice(cursor_line.drawn), below)
		local starts = get_wrap_starts(page.window, cursor_line.row)
		local used = 1
		for _, width in ipairs(widths) do
			used = used + width + 3
		end
		for number, start in ipairs(starts) do
			-- The spaces cover the rest of the markdown code.
			local chunks = vim.list_slice(drawn[number] or { { (" "):rep(used) } })
			table.insert(chunks, { (" "):rep(page.width - indent - used) })
			mark(page, cursor_line.row, number == 1 and indent or start, nil, {
				virt_text = chunks,
				virt_text_pos = "overlay",
				priority = 300,
			})
		end
		below = vim.list_slice(drawn, #starts + 1)
		if #starts > #drawn and page.lines[last + 2] == "" then
			-- One empty row is left below the table, so it replaces the empty line.
			mark(page, last + 1, 0, nil, { conceal_lines = "" })
		end
	end

	local function add_lines(row, virtual_lines, is_above)
		for index, line in ipairs(virtual_lines) do
			virtual_lines[index] = vim.list_extend({ { (" "):rep(indent) } }, line)
		end
		mark(page, row, 0, nil, { virt_lines = virtual_lines, virt_lines_above = is_above })
	end
	if cursor_line then
		add_lines(cursor_line.row, above, true)
		add_lines(cursor_line.row, below, false)
	elseif last + 1 < #page.lines then
		add_lines(last + 1, above, true)
	elseif first > 0 then
		add_lines(first - 1, above, false)
	else
		return
	end
	for row = first, last do
		if not cursor_line or row ~= cursor_line.row then
			mark(page, row, 0, nil, { conceal_lines = "" })
		end
	end
end

local function render_table(page, node)
	local lines, aligns, delimiter = {}, {}, nil
	for child in node:iter_children() do
		if child:type() == "pipe_table_delimiter_row" then
			delimiter = read_row(page, child)
			for _, cell in ipairs(delimiter.cells) do
				local text = page.lines[delimiter.row + 1]:sub(cell.text_first + 1, cell.text_last)
				local right = vim.endswith(text, ":")
				local center = right and vim.startswith(text, ":")
				table.insert(aligns, center and "center" or right and "right" or "left")
			end
		elseif child:type() == "pipe_table_header" or child:type() == "pipe_table_row" then
			table.insert(lines, read_row(page, child))
		end
	end

	local widths = {}
	for index in ipairs(aligns) do
		widths[index] = 1
	end
	for _, line in ipairs(lines) do
		if #line.cells > #widths then
			return
		end
		for index, cell in ipairs(line.cells) do
			widths[index] = math.max(widths[index], cell.width)
		end
	end

	if not fits(page, lines, widths, aligns) then
		render_wide_table(page, lines, delimiter, widths, aligns)
		return
	end

	local function border_line(text)
		return { { { (" "):rep(delimiter.first) .. text, "BloknotTable" } } }
	end

	for _, line in ipairs(lines) do
		render_row(page, line, widths, aligns)
	end
	local text = border(widths, "├", "┼", "┤")
	local end_col = delimiter.first + vim.fn.strdisplaywidth(text)
	mark(page, delimiter.row, delimiter.first, nil, {
		virt_text = { { text, "BloknotTable" } },
		virt_text_pos = "overlay",
	})
	if end_col < delimiter.last then
		conceal(page, delimiter.row, end_col, delimiter.last, "")
	end
	mark(page, lines[1].row, 0, nil, {
		virt_lines = border_line(border(widths, "┌", "┬", "┐")),
		virt_lines_above = true,
	})
	mark(page, math.max(lines[#lines].row, delimiter.row), 0, nil, {
		virt_lines = border_line(border(widths, "└", "┴", "┘")),
	})
end

local function is_rendered(buffer)
	local mode = vim.api.nvim_get_mode().mode
	-- Insert, replace, visual and select mode, and "niI" for Ctrl-o in insert mode.
	local shows_code = mode:match("^[iRvVsS\22\19]") or mode:match("^ni")
	return enabled and not (shows_code and vim.api.nvim_get_current_buf() == buffer)
end

-- The width for text in the windows of a buffer, and a window with that width.
local function get_text_width(buffer)
	local width, window = vim.o.columns, nil
	for _, candidate in ipairs(vim.fn.win_findbuf(buffer)) do
		local info = vim.fn.getwininfo(candidate)[1]
		if info.width - info.textoff <= width then
			width, window = info.width - info.textoff, candidate
		end
	end
	return width, window
end

-- Wide tables of each buffer, and the cursor row they were drawn for.
local wide_tables = {}

local function find_wide_table(buffer, row)
	for _, range in ipairs(wide_tables[buffer] or {}) do
		if range.first <= row and row <= range.last then
			return range
		end
	end
end

local function render(buffer)
	vim.api.nvim_buf_clear_namespace(buffer, namespace, 0, -1)
	wide_tables[buffer] = {}
	if not is_rendered(buffer) then
		-- Images also stay in insert mode, so the text doesn't jump.
		if not enabled then
			images.draw(buffer, { images = {} })
		end
		return
	end
	local width, window = get_text_width(buffer)
	local is_current = vim.api.nvim_get_current_buf() == buffer
	local page = {
		buffer = buffer,
		lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false),
		width = width,
		window = window,
		cursor_row = is_current and vim.api.nvim_win_get_cursor(0)[1] - 1 or nil,
		styles = {},
		wide_tables = {},
		conceals = {},
		definitions = {},
		quotes = {},
		rules = {},
		tables = {},
		images = {},
	}
	for _, line in ipairs(page.lines) do
		local label = line:match("^%s*%[([^%]]+)%]:")
		if label then
			page.definitions[label:lower()] = true
		end
	end

	local parser = vim.treesitter.get_parser(buffer, "markdown")
	parser:parse(true)
	parser:for_each_tree(function(tree, language_tree)
		if language_tree:lang() == "markdown" then
			for id, node in BLOCKS:iter_captures(tree:root(), buffer) do
				BLOCK_RENDERERS[BLOCKS.captures[id]](page, node)
			end
		elseif language_tree:lang() == "markdown_inline" then
			render_inline(page, tree:root())
		end
	end)
	render_quotes(page)
	render_rules(page)
	for _, node in ipairs(page.tables) do
		render_table(page, node)
	end
	wide_tables[buffer] = page.wide_tables
	wide_tables[buffer].cursor_row = page.cursor_row

	-- An image below a table row would split the table.
	local shown = vim.tbl_filter(function(image)
		return not vim.iter(page.tables):any(function(node)
			local first, _, last = node:range()
			return first <= image.row and image.row < last
		end)
	end, page.images)
	images.draw(buffer, {
		from = vim.api.nvim_buf_get_name(buffer),
		width = width,
		height = math.floor(vim.o.lines * 0.6),
		images = shown,
	}, function()
		if vim.api.nvim_buf_is_loaded(buffer) then
			render(buffer)
		end
	end)
end

local function set_window_options(window, rendered)
	local options = vim.wo[window][0]
	if not bloknot.config.line_numbers then
		options.number = false
		options.relativenumber = false
	end
	options.conceallevel = rendered and 2 or 0
	options.concealcursor = "nc"
	-- Wrapped lines of quotes and lists start below the text, not below the mark.
	options.breakindent = rendered or vim.go.breakindent
	options.breakindentopt = rendered and "list:-1" or vim.go.breakindentopt
end

local function is_markdown(buffer)
	return vim.api.nvim_buf_is_loaded(buffer)
		and vim.bo[buffer].filetype == "markdown"
		and vim.bo[buffer].buftype == ""
end

-- Neovim removes the lines with ``` from the screen, but the cursor can still be on
-- them. This keeps the lines and shows the language of the code.
local highlighters = {}
local function keep_code_borders(buffer)
	local active = vim.treesitter.highlighter.active[buffer]
	if active and active == highlighters[buffer] then
		return
	end
	local sources = {}
	for _, file in ipairs(vim.treesitter.query.get_files("markdown", "highlights")) do
		table.insert(sources, table.concat(vim.fn.readfile(file), "\n"))
	end
	local query = table
		.concat(sources, "\n")
		:gsub('%(#set! conceal_lines ""%)', "")
		:gsub('(%(language%) @label)%s*%(#set! conceal ""%)', "%1")
	vim.treesitter.stop(buffer)
	local parser = vim.treesitter.get_parser(buffer, "markdown")
	highlighters[buffer] =
		vim.treesitter.highlighter.new(parser, { queries = { markdown = query } })
end

local rendered_buffers = {}

local function update(buffer)
	if not is_markdown(buffer) then
		return
	end
	local rendered = is_rendered(buffer)
	rendered_buffers[buffer] = rendered
	vim.bo[buffer].formatlistpat = [[^\s*\(>\s\?\)*\(\([-*+]\|\d\+[.)]\)\s\+\)\?]]
	for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
		set_window_options(window, rendered)
	end
	keep_code_borders(buffer)
	render(buffer)
end

-- The rendered view has extra lines, so switching moves the text. This scrolls the
-- window so that the cursor stays in the same place on the screen.
local last_place = {}
local function update_in_place(buffer)
	local wanted = vim.fn.winline()
	local line = vim.fn.line(".")
	if not is_rendered(buffer) then
		last_place = { buffer = buffer, line = line, winline = wanted }
	elseif last_place.buffer == buffer and last_place.line == line then
		-- At the top of a file the code can't be scrolled into place, so going back
		-- uses the place from before.
		wanted = last_place.winline
	end
	update(buffer)
	local topline = vim.fn.winsaveview().topline
	local step = vim.fn.winline() < wanted and -1 or 1
	while (wanted - vim.fn.winline()) * step < 0 do
		topline = topline + step
		if topline < 1 or topline > vim.fn.line(".") then
			break
		end
		vim.fn.winrestview({ topline = topline })
	end
end

local function update_all()
	for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
		update(buffer)
	end
end

-- Draws the current buffer again soon. Neovim doesn't report changes that are made while
-- the window of a picker closes.
function M.refresh()
	local buffer = vim.api.nvim_get_current_buf()
	vim.schedule(function()
		update(buffer)
	end)
end

-- Switches all markdown files between the rendered view and the markdown code.
function M.toggle()
	enabled = not enabled
	update_all()
end

function M.start()
	enabled = bloknot.config.render
	local group = vim.api.nvim_create_augroup("bloknot_render", { clear = true })

	local function set_highlights()
		for name, value in pairs(HIGHLIGHTS) do
			vim.api.nvim_set_hl(0, name, vim.tbl_extend("force", { default = true }, value))
		end
	end
	set_highlights()
	vim.api.nvim_create_autocmd("ColorScheme", {
		group = group,
		callback = function()
			set_highlights()
			images.set_highlights()
		end,
	})
	vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = images.delete_all })

	vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
		group = group,
		callback = function(args)
			-- Scheduled, so it runs after other FileType autocommands that set the
			-- same options.
			vim.schedule(function()
				update(args.buf)
			end)
		end,
	})
	vim.api.nvim_create_autocmd("WinResized", { group = group, callback = update_all })
	vim.api.nvim_create_autocmd("TextChanged", {
		group = group,
		callback = function(args)
			if is_markdown(args.buf) then
				render(args.buf)
			end
		end,
	})
	vim.api.nvim_create_autocmd("CursorMoved", {
		group = group,
		callback = function(args)
			local previous = wide_tables[args.buf] and wide_tables[args.buf].cursor_row
			local row = vim.api.nvim_win_get_cursor(0)[1] - 1
			if not previous or row == previous then
				return
			end
			if find_wide_table(args.buf, row) or find_wide_table(args.buf, previous) then
				render(args.buf)
			else
				wide_tables[args.buf].cursor_row = row
			end
		end,
	})
	vim.api.nvim_create_autocmd("ModeChanged", {
		group = group,
		callback = function(args)
			local rendered = rendered_buffers[args.buf]
			if is_markdown(args.buf) and is_rendered(args.buf) ~= rendered then
				update_in_place(args.buf)
			end
		end,
	})
end

return M
