local bloknot = require("bloknot")
local git = require("bloknot.git")

local M = {}

local health = vim.health

local function is_installed(program)
	return vim.fn.executable(program) == 1
end

local function check_notes()
	health.start("bloknot: notes")
	if vim.fn.has("nvim-0.12") == 0 then
		health.error("Neovim 0.12 or newer is needed")
	end
	if vim.fn.exists(":Bloknot") ~= 2 then
		health.error(
			"the plugin isn't set up",
			{ 'add `require("bloknot").setup()` to your config' }
		)
		return false
	end
	local root = bloknot.config.root
	if vim.fn.isdirectory(root) == 0 then
		local advice = { "create it or clone your notes repo, or change `root` in setup()" }
		health.error("the notes folder doesn't exist: " .. root, advice)
		return false
	end
	health.ok(("%s has %d notes"):format(root, #require("bloknot.notes").paths()))

	if not pcall(require, "fzf-lua") then
		health.info("fzf-lua is not installed, so lists use Neovim's own menu")
	elseif is_installed("rg") then
		health.ok("fzf-lua and ripgrep are installed")
	else
		health.warn("ripgrep is not installed, so searching text with fzf-lua doesn't work")
	end
	return true
end

local function check_sync()
	health.start("bloknot: sync")
	if not is_installed("git") then
		health.warn("git is not installed, so notes don't sync and dates come from the files")
		return
	end
	local root = bloknot.config.root
	local function output(...)
		return vim.trim(git.output(root, { ... }))
	end

	local top = output("rev-parse", "--show-toplevel")
	if top == "" then
		health.warn("the notes folder is not a git repo, so notes don't sync", {
			"run `git init` in " .. root .. " and add a remote named origin",
		})
		return
	elseif top ~= root then
		health.warn("the notes folder is inside a bigger git repo, so notes don't sync: " .. top)
		return
	end

	if output("config", "user.name") == "" or output("config", "user.email") == "" then
		health.error("git doesn't know your name or email, so it can't save changes", {
			'run `git config --global user.name "Your Name"`',
			'run `git config --global user.email "you@example.com"`',
		})
	end
	if output("symbolic-ref", "--quiet", "HEAD") == "" then
		health.error("the notes repo is not on a branch")
	end
	if output("remote", "get-url", "origin") == "" then
		health.warn("the notes repo has no remote named origin, so changes stay on this machine", {
			"run `git remote add origin <address>` in " .. root,
		})
	else
		local result = git.wait(root, { "ls-remote", "--quiet", "origin" }, 15000)
		if result and result.code == 0 then
			health.ok("git can reach origin without asking for a password")
		else
			local message = result and vim.trim(result.stderr) or ""
			health.error("git can't reach origin: " .. (message ~= "" and message or "no answer"), {
				"check your internet connection",
				"git must work without asking for a password, for example with an ssh key in your agent",
			})
		end
	end
	if bloknot.config.auto_sync then
		health.ok("automatic sync is on")
	else
		health.info("automatic sync is off, `:Bloknot sync` syncs by hand")
	end
	if vim.env.TMUX then
		local value = vim.system({ "tmux", "show", "-gv", "focus-events" }, { text = true })
			:wait(1000)
		if vim.trim(value.stdout or "") ~= "on" then
			health.warn(
				"tmux doesn't tell Neovim about focus, so coming back doesn't start a sync",
				{
					"add `set -g focus-events on` to your tmux config",
				}
			)
		end
	end
end

local function check_images()
	health.start("bloknot: images")
	local problem = require("bloknot.images").get_terminal_problem()
	if problem then
		health.warn("images can't be shown: " .. problem)
	else
		health.ok("the terminal can show images")
	end
	if is_installed("magick") then
		health.ok("ImageMagick is installed")
	else
		health.warn(
			"ImageMagick 7 is not installed, so only PNG images are shown and pasting is off"
		)
	end
	local clipboard = require("bloknot.images").get_clipboard_program()
	if is_installed(clipboard) then
		health.ok(clipboard .. " is installed, it's needed to paste images")
	else
		health.warn(clipboard .. " is not installed, so images can't be pasted")
	end
	if not is_installed("curl") then
		health.warn("curl is not installed, so images from the web aren't shown")
	end
end

function M.check()
	if check_notes() then
		check_sync()
		check_images()
	end
end

return M
