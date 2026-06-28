local M = {}

M.parsers = {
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
  "markdown_inline",
  "python",
  "rust",
  "tsx",
  "typescript",
  "typst",
  "vim",
  "vimdoc",
  "yaml",
}

M.filetypes = vim.tbl_filter(function(parser)
  return parser ~= "latex" and parser ~= "markdown_inline" and parser ~= "vimdoc"
end, M.parsers)
table.insert(M.filetypes, "jsonc")

function M.setup()
  vim.treesitter.language.register("json", "jsonc")
  require("nvim-treesitter").setup()
  require("nvim-treesitter").install(M.parsers)

  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("dotfiles_treesitter", { clear = true }),
    pattern = M.filetypes,
    callback = function(event)
      pcall(vim.treesitter.start, event.buf)
    end,
  })
end

return M
