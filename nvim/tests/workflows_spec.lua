local root = vim.fn.getcwd()

vim.opt.runtimepath:prepend(root)
package.path = table.concat({
  root .. "/lua/?.lua",
  root .. "/lua/?/init.lua",
  package.path,
}, ";")

local modules = {
  require("plugins.git"),
  require("plugins.debug"),
  require("plugins.tools"),
}
local sources = {}

local function collect(items)
  for _, spec in ipairs(items) do
    if type(spec) == "string" then
      sources[spec] = true
    elseif type(spec) == "table" then
      if type(spec[1]) == "string" then
        sources[spec[1]] = true
      end
      if type(spec.dependencies) == "table" then
        collect(spec.dependencies)
      end
    end
  end
end

for _, specs in ipairs(modules) do
  collect(specs)
end

for _, source in ipairs({
  "Civitasv/cmake-tools.nvim",
  "chrisbra/csv.vim",
  "fladson/vim-kitty",
  "glacambre/firenvim",
  "jay-babu/mason-nvim-dap.nvim",
  "kovetskiy/sxhkd-vim",
  "lervag/vimtex",
  "lewis6991/gitsigns.nvim",
  "mfussenegger/nvim-dap",
  "nvim-lua/plenary.nvim",
  "nvim-neotest/nvim-nio",
  "rcarriga/nvim-dap-ui",
}) do
  assert(sources[source], source .. " should be configured")
end

for _, source in ipairs({
  "jreybert/vimagit",
  "tpope/vim-fugitive",
  "RobertAudi/git-blame.vim",
  "puremourning/vimspector",
  "cdelledonne/vim-cmake",
  "rhysd/vim-grammarous",
  "vigoux/LanguageTool.nvim",
  "jbyuki/instant.nvim",
}) do
  assert(not sources[source], source .. " should be replaced")
end

local dap = require("config.dap")
for _, adapter in ipairs({ "codelldb", "python", "delve" }) do
  assert(vim.list_contains(dap.adapters, adapter), adapter .. " should be managed by Mason")
end

assert(vim.fn.filereadable(root .. "/after/ftplugin/tex.lua") == 1, "TeX behavior should use a Lua ftplugin")
assert(vim.fn.filereadable(root .. "/ftplugin/tex.vim") == 0, "the legacy TeX ftplugin should be removed")
assert(vim.fn.filereadable(root .. "/ftplugin/c.vim") == 0, "the obsolete Vista C ftplugin should be removed")

print("workflows_spec: ok")
