local M = {}

M.config = {
	root = "~/Notes",
	auto_sync = true,
	render = true,
	line_numbers = false,
	-- Where new files go. "" is the notes folder itself.
	folders = {
		notes = "notes",
		daily = "daily",
		assets = "assets",
	},
	keymaps = {
		new = "<leader>nn",
		list = "<leader>nl",
		["list created"] = "<leader>nc",
		["list visited"] = "<leader>nv",
		search = "<leader>ns",
		today = "<leader>nt",
		yesterday = "<leader>ny",
		random = "<leader>nr",
		toggle = "<leader>no",
		link = "<leader>nk",
		backlinks = "<leader>nb",
		follow = "<CR>",
		back = "<BS>",
		rename = "<leader>nm",
		delete = "<leader>nx",
		pin = "<leader>np",
		paste = "<leader>mp",
		asset = "<leader>mk",
		bold = "<leader>mb",
		italic = "<leader>mi",
		strikethrough = "<leader>ms",
		code = "<leader>mc",
		checkbox = "<leader>mx",
		continue = "<CR>",
		open_below = "o",
		open_above = "O",
		table = "<leader>mt",
		align = "<leader>ma",
		column_left = "<leader>mh",
		column_right = "<leader>ml",
		delete_column = "<leader>md",
		next_cell = "<Tab>",
		previous_cell = "<S-Tab>",
	},
}

-- These keys only work in notes. "link" also works on selected text.
local note_keymaps = {
	link = { "n", "x" },
	backlinks = "n",
	follow = "n",
	back = "n",
	rename = "n",
	delete = "n",
	pin = "n",
	paste = "n",
	asset = "n",
}

-- These keys work in all markdown files. "continue" is Enter in insert mode.
local markdown_keymaps = {
	bold = { "n", "x" },
	italic = { "n", "x" },
	strikethrough = { "n", "x" },
	code = { "n", "x" },
	checkbox = { "n", "x" },
	continue = "i",
	open_below = "n",
	open_above = "n",
	table = "n",
	align = "n",
	column_left = "n",
	column_right = "n",
	delete_column = "n",
	next_cell = "i",
	previous_cell = "i",
}

local commands = {
	new = function(title)
		if title ~= "" then
			require("bloknot.notes").new(title)
			return
		end
		vim.ui.input({ prompt = "Note title: " }, function(input)
			if input and vim.trim(input) ~= "" then
				require("bloknot.notes").new(input)
			end
		end)
	end,
	list = function(order)
		require("bloknot.picker").list(order ~= "" and order or "edited")
	end,
	search = function()
		require("bloknot.picker").search()
	end,
	today = function()
		require("bloknot.notes").daily(0)
	end,
	yesterday = function()
		require("bloknot.notes").daily(-1)
	end,
	random = function()
		require("bloknot.notes").random()
	end,
	link = function()
		require("bloknot.links").insert()
	end,
	backlinks = function()
		require("bloknot.links").backlinks()
	end,
	follow = function()
		require("bloknot.links").follow()
	end,
	back = function()
		require("bloknot.links").back()
	end,
	rename = function(title)
		require("bloknot.actions").rename(title)
	end,
	delete = function()
		require("bloknot.actions").delete()
	end,
	pin = function()
		require("bloknot.actions").pin()
	end,
	paste = function()
		require("bloknot.images").paste()
	end,
	asset = function()
		require("bloknot.images").link()
	end,
	checkbox = function()
		require("bloknot.edit").checkbox()
	end,
	continue = function()
		require("bloknot.edit").continue()
	end,
	open_below = function()
		require("bloknot.edit").open("o")
	end,
	open_above = function()
		require("bloknot.edit").open("O")
	end,
	table = function()
		require("bloknot.tables").new()
	end,
	align = function()
		require("bloknot.tables").align()
	end,
	column_left = function()
		require("bloknot.tables").add_column(0)
	end,
	column_right = function()
		require("bloknot.tables").add_column(1)
	end,
	delete_column = function()
		require("bloknot.tables").delete_column()
	end,
	next_cell = function()
		require("bloknot.tables").move(1)
	end,
	previous_cell = function()
		require("bloknot.tables").move(-1)
	end,
	toggle = function()
		require("bloknot.render").toggle()
	end,
	sync = function()
		require("bloknot.sync").sync({ manual = true })
	end,
	status = function()
		require("bloknot.sync").status()
	end,
}

for _, style in ipairs({ "bold", "italic", "strikethrough", "code" }) do
	commands[style] = function()
		require("bloknot.edit").format(style)
	end
end

local function run(opts)
	local name, rest = opts.args:match("^(%S+)%s*(.-)%s*$")
	if not commands[name] then
		vim.notify("bloknot: unknown command: " .. name, vim.log.levels.ERROR)
		return
	end
	if vim.fn.isdirectory(M.config.root) == 0 then
		vim.notify("bloknot: notes folder not found: " .. M.config.root, vim.log.levels.ERROR)
		return
	end
	commands[name](rest)
end

local function complete(lead, line)
	local candidates = {}
	if line:match("^%s*%S+%s+%S*$") then
		candidates = vim.tbl_keys(commands)
	elseif line:match("^%s*%S+%s+list%s+%S*$") then
		candidates = { "edited", "created", "visited" }
	end
	table.sort(candidates)
	return vim.tbl_filter(function(candidate)
		return vim.startswith(candidate, lead)
	end, candidates)
end

local function map(command, buffer)
	local lhs = M.config.keymaps and M.config.keymaps[command]
	if lhs then
		local rhs = "<cmd>Bloknot " .. command .. "<cr>"
		local opts = { desc = "bloknot: " .. command, buffer = buffer }
		local mode = note_keymaps[command] or markdown_keymaps[command] or "n"
		vim.keymap.set(mode, lhs, rhs, opts)
	end
end

function M.setup(opts)
	M.config = vim.tbl_deep_extend("force", M.config, opts or {})
	local root = vim.fs.normalize(M.config.root)
	-- Buffer names have symlinks resolved, so the root must too.
	M.config.root = vim.uv.fs_realpath(root) or root

	vim.api.nvim_create_user_command("Bloknot", run, {
		nargs = "+",
		complete = complete,
		desc = "bloknot: note commands",
	})

	for command in pairs(M.config.keymaps or {}) do
		if not note_keymaps[command] and not markdown_keymaps[command] then
			map(command)
		end
	end

	local group = vim.api.nvim_create_augroup("bloknot", { clear = true })
	vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
		group = group,
		pattern = "*.md",
		callback = function(args)
			if vim.fs.relpath(M.config.root, vim.api.nvim_buf_get_name(args.buf)) then
				for command in pairs(note_keymaps) do
					map(command, args.buf)
				end
			end
		end,
	})
	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = "markdown",
		callback = function(args)
			if vim.bo[args.buf].buftype == "" then
				for command in pairs(markdown_keymaps) do
					map(command, args.buf)
				end
			end
		end,
	})
	vim.api.nvim_create_autocmd({ "BufWinEnter", "BufWritePost" }, {
		group = group,
		pattern = "*.md",
		callback = function(args)
			if vim.bo[args.buf].buftype == "" then
				require("bloknot.notes").record_visit(vim.api.nvim_buf_get_name(args.buf))
			end
		end,
	})

	require("bloknot.render").start()
	if M.config.auto_sync then
		require("bloknot.sync").start()
	end
end

return M
