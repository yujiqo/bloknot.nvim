local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality
local bloknot = require("bloknot")
local render = require("bloknot.render")

local folder
local sent = {}
local real_send = vim.api.nvim_ui_send
local real_env = {}
local real_wayland = vim.env.WAYLAND_DISPLAY
local real_path = vim.env.PATH
local ENV = { TERM = "xterm-kitty", TMUX = false, SSH_CONNECTION = false }

-- Only the start of a PNG file is needed, because the terminal reads the rest.
local function write_png(name, width, height)
	local function bytes(number)
		return string.char(0, 0, math.floor(number / 256), number % 256)
	end
	local file = assert(io.open(folder .. "/" .. name, "wb"))
	file:write("\137PNG\r\n\26\n\0\0\0\13IHDR" .. bytes(width) .. bytes(height))
	file:close()
end

local function wait(condition)
	vim.wait(condition and 5000 or 50, condition or function()
		return false
	end)
	vim.cmd.redraw()
end

local function open(text)
	vim.fn.writefile(vim.split(text, "\n"), folder .. "/a.md")
	vim.cmd.edit(folder .. "/a.md")
	wait()
end

-- The images and texts on the screen, as { row, columns, rows } or { row, text }.
local function drawn()
	local namespace = vim.api.nvim_get_namespaces().bloknot_images
	return vim.tbl_map(function(mark)
		local lines = mark[4].virt_lines
		if not lines then
			local texts = vim.tbl_map(function(chunk)
				return chunk[1]
			end, mark[4].virt_text or {})
			return { mark[2], table.concat(texts) }
		end
		local chunk = lines[1][#lines[1]]
		return { mark[2], vim.fn.strdisplaywidth(chunk[1]), #lines }
	end, vim.api.nvim_buf_get_extmarks(0, namespace, 0, -1, { details = true }))
end

local T = MiniTest.new_set({
	hooks = {
		pre_case = function()
			for name, value in pairs(ENV) do
				real_env[name] = vim.env[name] or false
				vim.env[name] = value or nil
			end
			vim.o.termguicolors = true
			vim.o.lines = 40
			folder = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")) .. "/images"
			vim.fn.mkdir(folder, "p")
			sent = {}
			vim.api.nvim_ui_send = function(text)
				table.insert(sent, text)
			end
			bloknot.setup({ root = folder, auto_sync = false })
		end,
		post_case = function()
			vim.cmd("stopinsert")
			vim.cmd("silent! %bwipeout!")
			require("bloknot.images").delete_all()
			vim.api.nvim_ui_send = real_send
			for name, value in pairs(real_env) do
				vim.env[name] = value or nil
			end
			vim.env.PATH = real_path
			vim.env.WAYLAND_DISPLAY = real_wayland
			vim.fn.delete(folder, "rf")
			vim.o.lines = 24
		end,
	},
})

-- A character is 10x20 pixels in tests.
T["shows an image below its line"] = function()
	write_png("my pic.png", 200, 100)
	open("text\n\n![label](my%20pic.png)\n\nend")
	eq(drawn(), { { 2, 20, 5 } })
	eq(#sent, 1)
	local id, path = sent[1]:match("^\27_Ga=T,U=1,f=100,t=f,i=(%d+),c=20,r=5,q=2;(.*)\27\\$")
	eq(vim.base64.decode(path), folder .. "/my pic.png")
	eq(vim.api.nvim_get_hl(0, { name = "BloknotImage" .. id }).fg, tonumber(id))
	-- The second row and third column of the image.
	eq(vim.fn.screenstring(5, 3), vim.fn.list2str({ 0x10EEEE, 0x30D, 0x30E }))
end

T["big images are made smaller"] = function()
	write_png("wide.png", 4000, 1000)
	write_png("tall.png", 1000, 4000)
	open("![](wide.png)\n\n  ![](tall.png)")
	eq(drawn(), { { 0, 80, 10 }, { 2, 12, 24 } })
end

T["the terminal gets an image once"] = function()
	write_png("a.png", 100, 100)
	open("![](a.png)\n\n![](a.png)")
	vim.api.nvim_feedkeys("Onew" .. vim.keycode("<Esc>"), "tx", false)
	vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
	eq(drawn(), { { 1, 10, 5 }, { 3, 10, 5 } })
	eq(#sent, 1)
end

T["unused images are deleted from the terminal"] = function()
	write_png("a.png", 100, 100)
	open("![](a.png)")
	local id = sent[1]:match("i=(%d+)")
	render.toggle()
	eq(drawn(), {})
	eq(sent[2], "\27_Ga=d,d=I,i=" .. id .. ",q=2;\27\\")
	render.toggle()
	eq(#sent, 3)
	eq(drawn(), { { 0, 10, 5 } })
end

T["a changed file is shown again"] = function()
	write_png("a.png", 100, 100)
	open("![](a.png)")
	write_png("a.png", 200, 100)
	vim.uv.fs_utime(folder .. "/a.png", 1000, 1000)
	vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
	eq(drawn(), { { 0, 20, 5 } })
end

T["says why an image isn't shown"] = function()
	vim.fn.writefile({ "text" }, folder .. "/text.png")
	open("![one](no.png)\n\n![](no.png)\n\n![](text.png)\n\n![x](data:image/png;base64,AAAA)")
	eq(drawn(), {
		{ 0, "(image not found)" },
		{ 2, "no.png (image not found)" },
		{ 4, "text.png (can't show this image)" },
		{ 6, "(can't show this image)" },
	})
	eq(sent, {})
end

T["web images are not downloaded outside the notes folder"] = function()
	bloknot.config.root = folder .. "/other"
	open("![x](https://example.com/a.png)")
	eq(drawn(), { { 0, "(web images are only shown in notes)" } })
end

T["images in tables are not drawn"] = function()
	write_png("a.png", 100, 100)
	open("| a |\n| - |\n| ![x](a.png) |")
	eq(drawn(), {})
end

T["other terminals only show the text"] = function()
	vim.env.TERM = "xterm-256color"
	vim.env.TERM_PROGRAM = nil
	write_png("a.png", 100, 100)
	open("![x](a.png)\n\n![](a.png)")
	eq(drawn(), { { 0, "" }, { 2, "a.png " } })
	eq(sent, {})
end

-- Puts programs into PATH that offer a file as the clipboard.
local function fake_clipboard(types, file)
	local bin = folder .. "/bin"
	vim.fn.mkdir(bin, "p")
	local script = { "#!/bin/sh" }
	table.insert(script, 'case "$*" in')
	table.insert(script, "--list-types) printf '" .. types .. "' ;;")
	table.insert(script, "*) cat '" .. file .. "' ;;")
	table.insert(script, "esac")
	vim.fn.writefile(script, bin .. "/wl-paste")
	vim.fn.setfperm(bin .. "/wl-paste", "rwxr-xr-x")
	vim.env.WAYLAND_DISPLAY = "test"
	vim.env.PATH = bin .. ":" .. real_path
end

local function assets()
	return vim.fn.readdir(folder .. "/assets")
end

T["pastes an image from the clipboard"] = function()
	if vim.fn.executable("magick") == 0 then
		MiniTest.skip("no ImageMagick")
	end
	local source = folder .. "/source"
	vim.system({ "magick", "-size", "3000x300", "gradient:red-blue", "png:" .. source }):wait()
	fake_clipboard("text/html\\nimage/png\\n", source)
	vim.fn.mkdir(folder .. "/notes")
	vim.fn.writefile({ "", "end" }, folder .. "/notes/b.md")
	vim.cmd.edit(folder .. "/notes/b.md")
	wait()
	vim.cmd("Bloknot paste")
	local files = assets()
	eq(#files, 1)
	eq(files[1]:match("^%x+%.webp$") ~= nil, true)
	eq(vim.api.nvim_get_current_line(), "![](../assets/" .. files[1] .. ")")
	eq(vim.api.nvim_win_get_cursor(0), { 1, 1 })
	local size = { "magick", "identify", "-format", "%m %wx%h", folder .. "/assets/" .. files[1] }
	eq(vim.system(size, { text = true }):wait().stdout, "WEBP 2000x200")

	-- The same image again.
	vim.cmd("2 | normal! $")
	vim.cmd("Bloknot paste")
	eq(vim.api.nvim_get_current_line(), "end![](../assets/" .. files[1] .. ")")
	eq(assets(), files)
end

T["a linked image is drawn without a TextChanged event"] = function()
	write_png("a.png", 100, 100)
	open("")
	local real_select = vim.ui.select
	vim.ui.select = function(items, _, on_choice)
		on_choice(items[1])
	end
	vim.o.eventignore = "TextChanged"
	vim.cmd("Bloknot asset")
	wait()
	vim.o.eventignore = ""
	vim.ui.select = real_select
	eq(drawn(), { { 0, 10, 5 } })
end

T["asks before it adds a big image"] = function()
	if vim.fn.executable("magick") == 0 then
		MiniTest.skip("no ImageMagick")
	end
	local source = folder .. "/source"
	-- Random pixels are hard to make small.
	local noise = { "-size", "2000x1500", "xc:gray", "+noise", "Random", "png:" .. source }
	vim.system(vim.list_extend({ "magick" }, noise)):wait()
	fake_clipboard("image/png\\n", source)
	open("")
	local question
	local real_confirm = vim.fn.confirm
	vim.fn.confirm = function(text)
		question = text
		return 2
	end
	vim.cmd("Bloknot paste")
	vim.fn.confirm = real_confirm
	eq(question:match("The image has [%d.]+ MB") ~= nil, true)
	eq(vim.fn.isdirectory(folder .. "/assets"), 0)
	eq(vim.api.nvim_get_current_line(), "")
end

T["paste changes nothing without an image"] = function()
	vim.fn.writefile({ "text" }, folder .. "/source")
	open("text")
	for _, types in ipairs({ "text/plain\\n", "image/png\\n" }) do
		fake_clipboard(types, folder .. "/source")
		vim.cmd("Bloknot paste")
		eq(vim.api.nvim_get_current_line(), "text")
		eq(vim.fn.isdirectory(folder .. "/assets"), 0)
	end
end

T["links a file that is already in the notes folder"] = function()
	write_png("used [1].png", 100, 100)
	write_png("new.png", 100, 100)
	vim.fn.writefile({ "x" }, folder .. "/my file.pdf")
	for index, name in ipairs({ "my file.pdf", "used [1].png", "new.png" }) do
		vim.uv.fs_utime(folder .. "/" .. name, index * 86400, index * 86400)
	end
	vim.fn.writefile({ "# Trip", "", "![a photo](used%20[1].png)" }, folder .. "/trip.md")

	local labels, answer
	local real_select = vim.ui.select
	vim.ui.select = function(items, opts, on_choice)
		labels = vim.tbl_map(opts.format_item, items)
		on_choice(items[answer])
	end
	local function link(number)
		answer = number
		vim.cmd("silent! %bwipeout!")
		open("")
		vim.cmd("Bloknot asset")
		return vim.api.nvim_get_current_line()
	end
	local results = { link(1), link(2), link(3) }
	local _, col = unpack(vim.api.nvim_win_get_cursor(0))
	vim.ui.select = real_select

	eq(
		vim.tbl_map(function(label)
			return (label:gsub("^%d+%-%d+%-%d+  ", ""))
		end, labels),
		{
			"not used  new.png",
			"a photo, in Trip  used [1].png",
			"not used  my file.pdf",
		}
	)
	eq(results, { "![](new.png)", "![](used%20[1].png)", "[my file.pdf](my%20file.pdf)" })
	eq(col, #results[3] - 1)
end

T["converts other formats to PNG"] = function()
	if vim.fn.executable("magick") == 0 then
		MiniTest.skip("no ImageMagick")
	end
	for _, format in ipairs({ "jpeg", "webp", "gif", "svg" }) do
		-- The name has special characters of ImageMagick.
		local file = folder .. "/a[1]%d." .. format
		if format == "svg" then
			local size = 'width="100" height="100"'
			vim.fn.writefile(
				{ '<svg xmlns="http://www.w3.org/2000/svg" ' .. size .. "></svg>" },
				file
			)
		else
			local result = vim.system(
				{ "magick", "-size", "100x100", "xc:red", format .. ":-" },
				{ text = false }
			):wait()
			local handle = assert(io.open(file, "wb"))
			handle:write(result.stdout)
			handle:close()
		end
		open("![](a%5B1%5D%25d." .. format .. ")")
		wait(function()
			return drawn()[1][3] ~= nil
		end)
		eq({ format, drawn()[1] }, { format, { 0, 10, 5 } })
	end
end

return T
