assert(vim.fn.has("nvim-0.13") == 1, "Neovim 0.13 or later is required")

local root = vim.fn.tempname()
local packages = root .. "/pack/test/opt"
vim.fn.mkdir(packages, "p")
assert(vim.uv.fs_symlink(vim.fn.getcwd(), packages .. "/lsp-interactive.nvim", { dir = true }))

vim.opt.runtimepath = { assert(vim.env.VIMRUNTIME, "Neovim runtime path is missing") }
vim.opt.packpath = { root }
vim.cmd.packadd("lsp-interactive.nvim")

assert(type(require("lsp-interactive")) == "table", "The plugin must return a module table")
