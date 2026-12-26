vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/deps/mini.test")
vim.g.mapleader = " "
require("mini.test").setup({
	collect = {
		-- tests/sync/ is not included, scripts/test-sync.sh runs it.
		find_files = function()
			return vim.fn.globpath("tests", "test_*.lua", true, true)
		end,
	},
})
