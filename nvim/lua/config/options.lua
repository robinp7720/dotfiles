if vim.fn.has("nvim-0.12") == 0 then
  error("This configuration requires Neovim 0.12 or newer")
end

vim.g.python3_host_prog = "/usr/bin/python3"
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0

local opt = vim.opt

opt.ignorecase = true
opt.smartcase = true
opt.number = true
opt.mouse = "a"
opt.completeopt = { "menu", "menuone", "noselect" }
opt.inccommand = "nosplit"
opt.termguicolors = true
opt.wrap = false
opt.colorcolumn = "80"
opt.textwidth = 79
opt.autoindent = true
opt.smartindent = true
opt.tabstop = 4
opt.shiftwidth = 4
opt.expandtab = true
opt.signcolumn = "yes"
opt.splitbelow = true
opt.splitright = true
opt.updatetime = 250
opt.undofile = true
opt.spell = true
opt.spelllang = { "en_us", "de_de" }
