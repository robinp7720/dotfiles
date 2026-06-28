local root = vim.fn.getcwd()

vim.opt.runtimepath:prepend(root)
package.path = table.concat({
  root .. "/lua/?.lua",
  root .. "/lua/?/init.lua",
  package.path,
}, ";")

local function collect_sources(specs, result)
  result = result or {}
  for _, spec in ipairs(specs) do
    if type(spec) == "table" then
      if type(spec[1]) == "string" then
        result[spec[1]] = true
      end
      if type(spec.dependencies) == "table" then
        collect_sources(spec.dependencies, result)
      end
    end
  end
  return result
end

local sources = collect_sources(vim.list_extend(
  require("plugins.ui"),
  vim.list_extend(require("plugins.editing"), require("plugins.treesitter"))
))
local snacks_priority
for _, spec in ipairs(require("plugins.ui")) do
  if spec[1] == "folke/snacks.nvim" then
    snacks_priority = spec.priority
  end
end
assert(snacks_priority and snacks_priority >= 1000, "Snacks should load with priority 1000 or higher")

for _, source in ipairs({
  "folke/snacks.nvim",
  "folke/which-key.nvim",
  "nvim-lualine/lualine.nvim",
  "nvim-mini/mini.nvim",
  "nanotech/jellybeans.vim",
  "catgoose/nvim-colorizer.lua",
  "nvim-treesitter/nvim-treesitter",
}) do
  assert(sources[source], source .. " should be configured")
end

for _, source in ipairs({
  "mhinz/vim-startify",
  "scrooloose/nerdtree",
  "Shougo/denite.nvim",
  "junegunn/fzf.vim",
  "vim-airline/vim-airline",
  "sheerun/vim-polyglot",
  "norcalli/nvim-colorizer.lua",
}) do
  assert(not sources[source], source .. " should be replaced")
end

local treesitter = require("config.treesitter")
assert(not vim.list_contains(treesitter.parsers, "jsonc"), "JSONC should reuse the JSON parser")
assert(vim.list_contains(treesitter.filetypes, "jsonc"), "Treesitter should still start for JSONC buffers")
for _, parser in ipairs({
  "bash",
  "c",
  "cpp",
  "css",
  "csv",
  "go",
  "haskell",
  "html",
  "java",
  "javascript",
  "json",
  "latex",
  "lua",
  "markdown",
  "python",
  "rust",
  "tsx",
  "typescript",
  "typst",
  "vim",
  "yaml",
}) do
  assert(vim.list_contains(treesitter.parsers, parser), parser .. " parser should be installed")
end

print("plugins_spec: ok")
