return {
  {
    "catgoose/nvim-colorizer.lua",
    event = { "BufReadPre", "BufNewFile" },
    opts = {
      filetypes = {
        "css",
        "html",
        "javascript",
        "javascriptreact",
        "lua",
        "scss",
        "typescript",
        "typescriptreact",
      },
      options = {
        parsers = { css = true },
      },
    },
  },
}
