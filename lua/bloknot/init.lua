local M = {}

M.config = {
	root = "~/Notes",
	auto_sync = true,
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
		vim.keymap.set(note_keymaps[command] or "n", lhs, rhs, opts)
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
		if not note_keymaps[command] then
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
