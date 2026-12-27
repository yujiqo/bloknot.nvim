# bloknot.nvim

markdown notes inside Neovim: rendering, links, tables, images and sync through your own git repo. notes are plain markdown files, so you can also read them on GitHub or in other apps.

## requirements

- Neovim 0.12+
- git, for sync and note dates
- optional: [fzf-lua](https://github.com/ibhagwan/fzf-lua) with ripgrep for better lists and search. without it the plugin uses Neovim's built-in menus.
- optional, for images: [kitty](https://sw.kovidgoyal.net/kitty/) or [Ghostty](https://ghostty.org), ImageMagick 7, and `wl-paste` or `xclip` for pasting. images from the web also need curl.

it's developed and tested on Linux with kitty and tmux.

## getting started

1. install the plugin and set it up:

   ```lua
   vim.pack.add({ "https://github.com/yujiqo/bloknot.nvim" })
   require("bloknot").setup({ root = "~/Notes" })
   ```

2. create an empty private repo on GitHub or any other git host.

3. clone it to the folder you specified in the step 1:

   ```sh
   git clone git@github.com:you/notes.git ~/Notes
   ```

   if you already have a folder with notes, connect it instead:

   ```sh
   cd ~/Notes
   git init -b main
   git remote add origin git@github.com:you/notes.git
   ```

4. restart Neovim and run `:checkhealth bloknot`. it says what's missing and how to fix it.

5. press `<leader>nn`, type a title and write your first note. it syncs 30 seconds after you save it.

sync uploads everything in the notes folder, except files in your `.gitignore`. git must work without asking for a password, for example with an ssh key added in github.

on another machine, repeat steps 1, 3 and 4 with the same repo.

you can also use the plugin without sync. then any folder works, and it doesn't have to be a git repo.

## notes

every `.md` file in the notes folder is a note, in any subfolder, so your existing notes work without moving them. hidden folders are skipped.

| key          | command                 | what                                                   |
| ------------ | ----------------------- | ------------------------------------------------------ |
| `<leader>nn` | `:Bloknot new [title]`  | new note, asks for a title if it's empty               |
| `<leader>nl` | `:Bloknot list`         | notes by last edit, pinned notes first                 |
| `<leader>nc` | `:Bloknot list created` | notes by creation date                                 |
| `<leader>nv` | `:Bloknot list visited` | notes you visited, last one first                      |
| `<leader>ns` | `:Bloknot search`       | search text in all notes                               |
| `<leader>nt` | `:Bloknot today`        | today's note, `daily/YYYY-MM-DD.md`                    |
| `<leader>ny` | `:Bloknot yesterday`    | yesterday's note                                       |
| `<leader>nr` | `:Bloknot random`       | random note                                            |
| `<leader>no` | `:Bloknot toggle`       | switch between the rendered view and the markdown code |
| -            | `:Bloknot sync`         | sync now                                               |
| -            | `:Bloknot status`       | last sync, waiting changes, conflict copies, repo size |

these work inside a note:

| key          | command                   | what                                                                      |
| ------------ | ------------------------- | ------------------------------------------------------------------------- |
| `<leader>nk` | `:Bloknot link`           | link to another note. in visual mode it created a link on selected texted |
| `<CR>`       | `:Bloknot follow`         | open the link under the cursor                                            |
| `<BS>`       | `:Bloknot back`           | go back to where you followed the link                                    |
| `<leader>nb` | `:Bloknot backlinks`      | notes that link to the current opened one                                 |
| `<leader>nm` | `:Bloknot rename [title]` | rename the note and update all links to it                                |
| `<leader>nx` | `:Bloknot delete`         | delete the note, asks first                                               |
| `<leader>np` | `:Bloknot pin`            | pin or unpin the note                                                     |
| `<leader>mp` | `:Bloknot paste`          | paste an image from the clipboard                                         |
| `<leader>mk` | `:Bloknot asset`          | link an image or another file from the folder                             |

`[[wikilinks]]` can be followed too, but the plugin only creates normal markdown links.

edit and creation dates come from git, so they are the same on every machine. for files with changes that aren't synced yet, they come from the file. visits are stored only on your machine.

## editing

these keys work in all markdown files:

| key                               | what                                                                     |
| --------------------------------- | ------------------------------------------------------------------------ |
| `<leader>mb`                      | bold                                                                     |
| `<leader>mi`                      | italic                                                                   |
| `<leader>ms`                      | strikethrough                                                            |
| `<leader>mc`                      | inline code, or a code block if you select several lines                 |
| `<leader>mx`                      | check or uncheck a checkbox, or add one                                  |
| `<CR>` in insert mode             | next list item, quote line or table row. an empty one ends it            |
| `o`, `O`                          | new list item, quote line or table row                                   |
| `<leader>mt`                      | new table 2x2                                                            |
| `<Tab>`, `<S-Tab>` in insert mode | move to next or previous table cell. after the last cell comes a new row |
| `<leader>ma`                      | cycle the alignment of a table column (left, center, right)              |
| `<leader>mh`, `<leader>ml`        | add a table column to the left or right                                  |
| `<leader>md`                      | delete a table column                                                    |

the first five work on the word or line under the cursor, or on a selection. press the key again to undo it. the selection stays.

## images

images are shown below their line. pasted images are saved in `assets/` as WebP, at most 2000 px wide, and the same image is stored only once. git keeps every image forever, also after you delete it, so the plugin asks before it adds one bigger than 1 MB.

in tmux, images need `set -g allow-passthrough on`. images from the web are downloaded only for files in your notes folder.

## sync

if the notes folder is a git repo, the plugin commits all changes in it, pulls and pushes by itself. it uses the current branch and the remote named `origin`. to turn this off, set `auto_sync = false`. then only `:Bloknot sync` does it.

it syncs when you start Neovim in the notes folder or open the first note, 30 seconds after you save a file in the notes folder, and when you come back to a note or the notes folder after 5 minutes without a sync. in tmux, the last one needs `set -g focus-events on`. when you quit, it commits and pushes the changes that are still waiting.

if a note changed on two machines and git can't join the changes, your version stays in the note. the other version is saved next to it, like `idea.conflict-2026-01-31-120000.md`. copy what you need from it and delete it. if a note was deleted on one machine and edited on the other, it stays.

the plugin never force-pushes. it doesn't sync if the notes folder is only a part of a bigger repo.

## settings

these are the defaults, with only two of the keys:

```lua
require("bloknot").setup({
	root = "~/Notes", -- your notes folder
	auto_sync = true, -- false disables auto sync to git
	render = true, -- false opens notes as markdown code
	line_numbers = false, -- true keeps the line numbers from your Neovim settings
	folders = { -- where new files go. "" is the notes folder itself
		notes = "notes",
		daily = "daily",
		assets = "assets",
	},
	keymaps = {
		list = "<leader>nl",
		["list created"] = "<leader>nc",
	},
})
```

if you use several machines, set the same folders on each.

the name of a key is the command without `:Bloknot`. all names are in [init.lua](lua/bloknot/init.lua). set a key to `false` to turn it off, or set `keymaps = false` to turn all of them off.

to change the colors, set these highlight groups: `BloknotHeading`, `BloknotBullet`, `BloknotUnchecked`, `BloknotChecked`, `BloknotQuote`, `BloknotCode`, `BloknotLink` and `BloknotTable`.

## known limits

- in a table that's too wide for the window, the cursor follows the hidden markdown code. press `<leader>no` before you change its columns.
- images inside tables and images over SSH aren't shown. animated images show only the first frame.
- `![[image.png]]` isn't supported.
- deleting a note keeps its images. `<leader>mk` shows files that no note links to as "not used".

## my note taking philosophy (just some written yapping to be more precise)

i tried different note taking setups. at first i didn't really see the point in writing down my thoughts. i was just writing ideas to remember and also some concepts from what i learnt. for that i tried obsidian and notion, which are really feature rich apps. but people are lazy, and i'm an even lazier person among them so it was quite easy to be overwhelmed by the possibilities that i didn't actually need. because of that i was writing one note in like a month at most. only recently, i started writing more or less consistently using apple notes with just one folder. i started using pins for the most important notes i visit often. and yes, after i started writing my thoughts and feelings, i also started visiting my old notes instead of just keeping them in a dusty folder. this setup was working really good until i started choosing linux over macos. the web icloud version of apple notes is awful, so i decided to try a private github repo + neovim for text editing. i installed a bunch of markdown plugins and started using it. then i vibecoded some helpers for daily notes, pins/unpins and so on. and after using this setup for a while i decided to create my first neovim plugin that will carry my approach of note taking that worked for me.

finally here's the approach. really simple and minimal, but let's you actually write instead of drowning in a sea of unused features. your notes are at most in 2 folders. i split them on just `notes`, for everything (thoughts, feelings, experience, facts, concepts, lectures, task trackers), which you mostly manage by pinning the frequently visited notes. and `daily`, for daily notes which i don't really write nowadays, but you might want them to use as an everyday journal.

one funny, but convenient thing, i didn't plan to use this plugin for markdown files outside of my notes folder, but it's really good for editing markdown docs like README.md and others in my other projects. in fact, this README was written in neovim with this plugin and it went super smooth. so yeah, another use case is a neat markdown rendering and editing experience.

## development

`scripts/check.sh` runs stylua, selene and the tests. the first run downloads mini.test to `deps/`. `scripts/test-sync.sh` tests sync with real commits and pushes between temporary repos.

## credits

- [markdown-plus.nvim](https://github.com/YousefHadder/markdown-plus.nvim) inspired the markdown editing part
- [markview.nvim](https://github.com/OXY2DEV/markview.nvim) inspired the markdown rendering part
- [Claude Code](https://github.com/anthropics/claude-code) helped with the implementation
