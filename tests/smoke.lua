assert(vim.fn.has("nvim-0.13") == 1, "Neovim 0.13 or later is required")
vim.opt.runtimepath:prepend(".")
assert(type(require("lsp-interactive")) == "table", "The plugin must return a module table")
