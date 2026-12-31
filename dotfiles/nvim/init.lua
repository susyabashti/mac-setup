-- Basic options
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
vim.opt.mouse = "a"
vim.opt.clipboard = "unnamedplus"

-- Colorscheme fallback
vim.cmd.colorscheme("habamax")

-- Load Lazy.nvim bootstrap
require("config.lazy")

