local bloknot = require("bloknot")
local links = require("bloknot.links")
local notes = require("bloknot.notes")
local picker = require("bloknot.picker")

local M = {}

local namespace = vim.api.nvim_create_namespace("bloknot_images")

-- Images are drawn with the kitty graphics protocol. The terminal gets each image once
-- with an id. Then it shows the image in place of special characters: their color is the
-- id, and two marks on each character are its row and column in the image.
-- https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders
local PLACEHOLDER = vim.fn.nr2char(0x10EEEE)
local MARKS = {}
for code in
	([[
		0305 030D 030E 0310 0312 033D 033E 033F 0346 034A 034B 034C 0350 0351 0352 0357 035B 0363
		0364 0365 0366 0367 0368 0369 036A 036B 036C 036D 036E 036F 0483 0484 0485 0486 0487 0592
		0593 0594 0595 0597 0598 0599 059C 059D 059E 059F 05A0 05A1 05A8 05A9 05AB 05AC 05AF 05C4
		0610 0611 0612 0613 0614 0615 0616 0617 0657 0658 0659 065A 065B 065D 065E 06D6 06D7 06D8
		06D9 06DA 06DB 06DC 06DF 06E0 06E1 06E2 06E4 06E7 06E8 06EB 06EC 0730 0732 0733 0735 0736
		073A 073D 073F 0740 0741 0743 0745 0747 0749 074A 07EB 07EC 07ED 07EE 07EF 07F0 07F1 07F3
		0816 0817 0818 0819 081B 081C 081D 081E 081F 0820 0821 0822 0823 0825 0826 0827 0829 082A
		082B 082C 082D 0951 0953 0954 0F82 0F83 0F86 0F87 135D 135E 135F 17DD 193A 1A17 1A75 1A76
		1A77 1A78 1A79 1A7A 1A7B 1A7C 1B6B 1B6D 1B6E 1B6F 1B70 1B71 1B72 1B73 1CD0 1CD1 1CD2 1CDA
		1CDB 1CE0 1DC0 1DC1 1DC3 1DC4 1DC5 1DC6 1DC7 1DC8 1DC9 1DCB 1DCC 1DD1 1DD2 1DD3 1DD4 1DD5
		1DD6 1DD7 1DD8 1DD9 1DDA 1DDB 1DDC 1DDD 1DDE 1DDF 1DE0 1DE1 1DE2 1DE3 1DE4 1DE5 1DE6 1DFE
		20D0 20D1 20D4 20D5 20D6 20D7 20DB 20DC 20E1 20E7 20E9 20F0 2CEF 2CF0 2CF1 2DE0 2DE1 2DE2
		2DE3 2DE4 2DE5 2DE6 2DE7 2DE8 2DE9 2DEA 2DEB 2DEC 2DED 2DEE 2DEF 2DF0 2DF1 2DF2 2DF3 2DF4
		2DF5 2DF6 2DF7 2DF8 2DF9 2DFA 2DFB 2DFC 2DFD 2DFE 2DFF A66F A67C A67D A6F0 A6F1 A8E0 A8E1
		A8E2 A8E3 A8E4 A8E5 A8E6 A8E7 A8E8 A8E9 A8EA A8EB A8EC A8ED A8EE A8EF A8F0 A8F1 AAB0 AAB2
		AAB3 AAB7 AAB8 AABE AABF AAC1 FE20 FE21 FE22 FE23 FE24 FE25 FE26 10A0F 10A38 1D185 1D186
		1D187 1D188 1D189 1D1AA 1D1AB 1D1AC 1D1AD 1D242 1D243 1D244
	]]):gmatch("%x+")
do
	table.insert(MARKS, vim.fn.nr2char(tonumber(code, 16)))
end

local function warn(message)
	vim.notify_once("bloknot: " .. message, vim.log.levels.WARN)
end

local tmux_problem

-- Why the terminal can't show images, or nil if it can.
function M.get_terminal_problem()
	if vim.env.SSH_CONNECTION then
		return "over SSH the terminal can't read the files"
	elseif not vim.o.termguicolors then
		return "'termguicolors' is off"
	end
	local other_terminal = "the terminal must be kitty or Ghostty"
	if not vim.env.TMUX then
		local name = (vim.env.TERM or "") .. (vim.env.TERM_PROGRAM or "")
		return not name:find("kitty") and not name:find("ghostty") and other_terminal or nil
	end
	if tmux_problem == nil then
		local command = { "tmux", "display", "-p", "#{client_termname} #{allow-passthrough}" }
		local output = vim.system(command, { text = true }):wait(1000).stdout or ""
		tmux_problem = false
		if not output:find("kitty") and not output:find("ghostty") then
			tmux_problem = other_terminal
		elseif output:find(" off") then
			tmux_problem = "tmux needs `set -g allow-passthrough on`"
			warn("images can't be shown: " .. tmux_problem)
		end
	end
	return tmux_problem or nil
end

local function send(control, data)
	local sequence = "\27_G" .. control .. ",q=2;" .. (data or "") .. "\27\\"
	if vim.env.TMUX then
		sequence = "\27Ptmux;" .. sequence:gsub("\27", "\27\27") .. "\27\\"
	end
	vim.api.nvim_ui_send(sequence)
end

-- The size of a character in pixels.
local function get_cell_size()
	local ffi = require("ffi")
	pcall(
		ffi.cdef,
		[[
		typedef struct { unsigned short row, col, xpixel, ypixel; } bloknot_winsize;
		int ioctl(int, unsigned long, ...);
		]]
	)
	local size = ffi.new("bloknot_winsize")
	local request = vim.fn.has("linux") == 1 and 0x5413 or 0x40087468
	if ffi.C.ioctl(2, request, size) == 0 and size.xpixel > 0 and size.ypixel > 0 then
		return size.xpixel / size.col, size.ypixel / size.row
	end
	return 10, 20
end

-- Commands that wait until less than 4 others are running.
local queue, running = {}, 0

local function run(command, opts, on_exit)
	table.insert(queue, { command, opts, on_exit })
	while running < 4 and #queue > 0 do
		local next_command, next_opts, next_on_exit = unpack(table.remove(queue, 1))
		running = running + 1
		vim.system(
			next_command,
			next_opts,
			vim.schedule_wrap(function(result)
				running = running - 1
				next_on_exit(result.code == 0)
				if #queue > 0 then
					run(unpack(table.remove(queue, 1)))
				end
			end)
		)
	end
end

local function get_cache_path(name)
	local folder = vim.fn.stdpath("cache") .. "/bloknot"
	vim.fn.mkdir(folder, "p")
	return folder .. "/" .. vim.fn.sha256(name)
end

-- The format from the first bytes, because the end of a file name can be wrong.
local function read_format(data)
	if vim.startswith(data, "\137PNG") then
		return "png"
	elseif vim.startswith(data, "\255\216\255") then
		return "jpeg"
	elseif vim.startswith(data, "GIF8") then
		return "gif"
	elseif data:match("^RIFF....WEBP") then
		return "webp"
	elseif data:match("^....ftypavi") then
		return "avif"
	elseif data:match("^....ftyp[hm]") then
		return "heic"
	elseif vim.startswith(data, "BM") then
		return "bmp"
	elseif vim.startswith(data, "II*\0") or vim.startswith(data, "MM\0*") then
		return "tiff"
	elseif data:sub(1, 1000):find("<svg") then
		return "svg"
	end
end

local function read_png(path)
	local file = io.open(path, "rb")
	local header = file and file:read(24) or ""
	if file then
		file:close()
	end
	if #header < 24 or read_format(header) ~= "png" then
		return { problem = "can't show this image" }
	end
	local function number(first)
		local a, b, c, d = header:byte(first, first + 3)
		return ((a * 256 + b) * 256 + c) * 256 + d
	end
	return { path = path, width = number(17), height = number(21) }
end

-- Images by path and time of change, and downloads by address. Each one is { loading },
-- { problem } or { path, width, height } of a PNG file.
local loaded = {}

local function load_file(path, on_ready)
	local stat = vim.uv.fs_stat(path)
	if not stat or stat.type ~= "file" then
		return { problem = "image not found" }
	end
	local key = ("%s:%d:%d:%d"):format(path, stat.size, stat.mtime.sec, stat.mtime.nsec)
	if loaded[key] then
		return loaded[key]
	end

	local file = io.open(path, "rb")
	local data = file and file:read("*a") or ""
	if file then
		file:close()
	end
	local format = read_format(data)
	local png = get_cache_path(key) .. ".png"
	if format == "png" then
		loaded[key] = read_png(path)
	elseif vim.uv.fs_stat(png) then
		loaded[key] = read_png(png)
	elseif not format then
		loaded[key] = { problem = "can't show this image" }
	elseif vim.fn.executable("magick") == 0 then
		warn("showing " .. format .. " images needs ImageMagick")
		loaded[key] = { problem = "can't show this image" }
	else
		loaded[key] = { loading = true }
		local temporary = png .. "." .. vim.uv.os_getpid()
		local command = { "magick", "-background", "none", format .. ":-[0]", "-auto-orient" }
		vim.list_extend(command, { "-resize", "2000x2000>", "png:" .. temporary })
		run(command, { stdin = data, timeout = 30000 }, function(ok)
			if ok then
				vim.uv.fs_rename(temporary, png)
			end
			loaded[key] = read_png(png)
			on_ready()
		end)
	end
	return loaded[key]
end

local function load_url(url, on_ready)
	local path = get_cache_path(url)
	if vim.uv.fs_stat(path) then
		return load_file(path, on_ready)
	end
	if vim.fn.executable("curl") == 0 then
		warn("showing web images needs curl")
		return { problem = "can't download this image" }
	end
	if not loaded[url] then
		loaded[url] = { loading = true }
		local temporary = path .. "." .. vim.uv.os_getpid()
		local command = { "curl", "-sfL", "--proto", "=http,https", "--max-time", "20" }
		vim.list_extend(command, { "--max-filesize", "20M", "-o", temporary, "--", url })
		run(command, {}, function(ok)
			if ok then
				vim.uv.fs_rename(temporary, path)
			else
				vim.uv.fs_unlink(temporary)
			end
			loaded[url] = { problem = "can't download this image" }
			on_ready()
		end)
	end
	return loaded[url]
end

local function load(target, from, on_ready)
	local place = links.resolve({ target = target }, from)
	if place.path then
		return load_file(place.path, on_ready)
	elseif not place.url:match("^https?://") then
		return { problem = "can't show this image" }
	elseif vim.fs.relpath(bloknot.config.root, from) then
		return load_url(place.url, on_ready)
	end
	return { problem = "web images are only shown in notes" }
end

-- Images that the terminal has, by path and size, and the ones that each buffer uses.
local sent = {}
local used = {}
local last_id

local function set_highlight(id)
	vim.api.nvim_set_hl(0, "BloknotImage" .. id, { fg = id })
end

local function send_image(image, columns, rows)
	local key = ("%s:%dx%d"):format(image.path, columns, rows)
	if not sent[key] then
		-- Other programs in the same terminal also use ids, so they start at a random one.
		last_id = (last_id or 0x10000 + vim.uv.hrtime() % 0xE00000) + 1
		sent[key] = last_id
		set_highlight(last_id)
		local control = ("a=T,U=1,f=100,t=f,i=%d,c=%d,r=%d"):format(last_id, columns, rows)
		send(control, vim.base64.encode(image.path))
	end
	return key, sent[key]
end

local function delete_unused()
	local needed = {}
	for buffer, keys in pairs(used) do
		if vim.api.nvim_buf_is_loaded(buffer) then
			needed = vim.tbl_extend("force", needed, keys)
		else
			used[buffer] = nil
		end
	end
	for key, id in pairs(sent) do
		if not needed[key] then
			send("a=d,d=I,i=" .. id)
			sent[key] = nil
		end
	end
end

-- The size in characters, so that the image fits.
local function get_size(image, max_columns, max_rows)
	local cell_width, cell_height = get_cell_size()
	local ratio = image.width / cell_width / (image.height / cell_height)
	max_rows = math.min(math.max(max_rows, 1), #MARKS)
	max_columns = math.min(max_columns, #MARKS)
	local columns = math.min(math.ceil(image.width / cell_width), max_columns)
	local rows = math.max(math.ceil(columns / ratio), 1)
	if rows > max_rows then
		rows = max_rows
		columns = math.min(math.max(math.ceil(rows * ratio), 1), max_columns)
	end
	return columns, rows
end

-- Shows images below their lines. Page is { from, width, height, images }: the file with
-- the links, the space for an image, and the images as { row, indent, target, label }.
-- Calls on_ready when an image that wasn't ready can be drawn.
function M.draw(buffer, page, on_ready)
	if #vim.fn.win_findbuf(buffer) == 0 then
		return
	end
	vim.api.nvim_buf_clear_namespace(buffer, namespace, 0, -1)
	used[buffer] = {}
	local supported = #page.images > 0 and page.from ~= "" and not M.get_terminal_problem()
	for _, image in ipairs(page.images) do
		local result = supported and load(image.target, page.from, on_ready) or {}
		if result.path and page.width - image.indent > 0 then
			local columns, rows = get_size(result, page.width - image.indent, page.height)
			local key, id = send_image(result, columns, rows)
			used[buffer][key] = true
			local lines = {}
			for row = 1, rows do
				local cells = {}
				for column = 1, columns do
					cells[column] = PLACEHOLDER .. MARKS[row] .. MARKS[column]
				end
				lines[row] = {
					{ (" "):rep(image.indent) },
					{ table.concat(cells), "BloknotImage" .. id },
				}
			end
			vim.api.nvim_buf_set_extmark(buffer, namespace, image.row, 0, { virt_lines = lines })
		else
			local text = {}
			if image.label == "" then
				table.insert(text, { vim.fs.basename(image.target) .. " ", "BloknotLink" })
			end
			if result.problem then
				table.insert(text, { "(" .. result.problem .. ")", "Comment" })
			end
			vim.api.nvim_buf_set_extmark(buffer, namespace, image.row, 0, { virt_text = text })
		end
	end
	delete_unused()
end

local function is_image(path)
	local extension = vim.fn.fnamemodify(path, ":e"):lower()
	local known =
		{ "png", "jpg", "jpeg", "webp", "gif", "avif", "heic", "bmp", "tif", "tiff", "svg" }
	return vim.list_contains(known, extension)
end

-- Adds a link after the cursor. The cursor goes to "[" of an image, so "a" adds a label.
local function insert_link(from, path)
	require("bloknot.render").refresh()
	local target = "](" .. links.relative(from, path) .. ")"
	if not is_image(path) then
		local name = links.escape_label(vim.fs.basename(path))
		vim.api.nvim_put({ "[" .. name .. target }, "c", true, true)
		return
	end
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	local line = vim.api.nvim_get_current_line()
	if col < #line then
		col = col + vim.str_utf_end(line, col + 1) + 1
	end
	vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, { "![" .. target })
	vim.api.nvim_win_set_cursor(0, { row, col + 1 })
end

-- The first label of each file that notes link to, and the title of that note.
local function read_uses()
	local uses = {}
	for _, path in ipairs(notes.paths()) do
		local file = notes.full_path(path)
		local text = notes.read(file) or ""
		if text:find("](", 1, true) then
			for _, link in ipairs(links.parse(text)) do
				local target = not link.wiki and links.resolve(link, file).path
				if target and target ~= file and not uses[target] then
					local label = link.label and link.label ~= "" and link.label .. ", " or ""
					uses[target] = label .. "in " .. notes.title(path)
				end
			end
		end
	end
	return uses
end

local function preview(buffer, window, path)
	if not vim.api.nvim_buf_is_valid(buffer) or not vim.api.nvim_win_is_valid(window) then
		return
	end
	vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { path })
	local from = notes.full_path("preview.md")
	local target = links.relative(from, notes.full_path(path))
	M.draw(buffer, {
		from = from,
		width = vim.api.nvim_win_get_width(window),
		height = vim.api.nvim_win_get_height(window) - 1,
		images = is_image(path) and { { row = 0, indent = 0, target = target, label = path } }
			or {},
	}, function()
		preview(buffer, window, path)
	end)
end

-- Asks for a file in the notes folder that isn't a note, and adds a link to it.
function M.link()
	local from = notes.current()
	if not from then
		return
	end
	local uses = read_uses()
	local items = {}
	for _, path in ipairs(notes.assets()) do
		local file = notes.full_path(path)
		local stat = vim.uv.fs_stat(file)
		if stat then
			local date = os.date("%Y-%m-%d", stat.mtime.sec)
			local label = date .. "  " .. (uses[file] or "not used")
			table.insert(items, { path = path, time = stat.mtime.sec, label = label })
		end
	end
	table.sort(items, function(a, b)
		if a.time ~= b.time then
			return a.time > b.time
		end
		return a.path < b.path
	end)

	local window = vim.api.nvim_get_current_win()
	picker.pick_asset(items, preview, function(path)
		vim.api.nvim_set_current_win(window)
		insert_link(from, notes.full_path(path))
	end)
end

function M.get_clipboard_program()
	return vim.env.WAYLAND_DISPLAY and "wl-paste" or "xclip"
end

-- The image in the clipboard, or nil and the reason.
local function read_clipboard()
	local list, read
	if M.get_clipboard_program() == "wl-paste" then
		list = { "wl-paste", "--list-types" }
		read = { "wl-paste", "--no-newline", "--type" }
	else
		list = { "xclip", "-selection", "clipboard", "-o", "-t", "TARGETS" }
		read = { "xclip", "-selection", "clipboard", "-o", "-t" }
	end
	if vim.fn.executable(list[1]) == 0 then
		return nil, "pasting images needs " .. list[1]
	end
	local types = vim.system(list, { text = true }):wait(5000).stdout or ""
	-- Programs often offer the same image in several formats.
	local wanted = types:match("image/png") or types:match("image/[%w.+-]+")
	if not wanted then
		return nil, "there's no image in the clipboard"
	end
	table.insert(read, wanted)
	return vim.system(read):wait(10000).stdout or ""
end

local function notify(message)
	vim.notify("bloknot: " .. message, vim.log.levels.WARN)
end

-- Saves the image from the clipboard in the assets folder and adds it after the cursor.
function M.paste()
	local from = notes.current()
	if not from then
		return
	end
	local data, problem = read_clipboard()
	if not data then
		notify(problem)
		return
	end
	local format = read_format(data)
	if not format then
		notify("can't read the image in the clipboard")
		return
	elseif vim.fn.executable("magick") == 0 then
		notify("pasting images needs ImageMagick")
		return
	end

	-- "-strip" removes data like the place where a photo was taken.
	local command = { "magick", "-background", "none", format .. ":-[0]", "-auto-orient" }
	vim.list_extend(command, { "-resize", "2000x>", "-strip", "-quality", "85", "webp:-" })
	local result = vim.system(command, { stdin = data }):wait(30000)
	if result.code ~= 0 then
		notify("can't convert the image: " .. vim.trim(result.stderr or ""))
		return
	end
	local image = result.stdout
	local megabytes = #image / 1024 / 1024
	if megabytes > 1 then
		local question = ("The image has %.1f MB, and git keeps it forever. Add it?"):format(
			megabytes
		)
		if vim.fn.confirm(question, "&Add\n&Cancel", 2) ~= 1 then
			return
		end
	end

	-- The name comes from the content, so the same image is stored once.
	local name = vim.fn.sha256(image):sub(1, 16) .. ".webp"
	local path = notes.full_path(notes.new_path("assets", name))
	if not vim.uv.fs_stat(path) then
		vim.fn.mkdir(vim.fs.dirname(path), "p")
		local file, message = io.open(path, "wb")
		if not file then
			notify("can't save the image: " .. message)
			return
		end
		file:write(image)
		file:close()
	end

	insert_link(from, path)
end

function M.set_highlights()
	for _, id in pairs(sent) do
		set_highlight(id)
	end
end

function M.delete_all()
	used = {}
	delete_unused()
end

return M
