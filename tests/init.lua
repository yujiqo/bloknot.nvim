vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/deps/mini.test")
vim.g.mapleader = " "
require("mini.test").setup()
