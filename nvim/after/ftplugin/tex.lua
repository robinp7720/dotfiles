vim.opt_local.conceallevel = 2

vim.keymap.set("n", "<localleader>lt", "<cmd>VimtexTocToggle<cr>", {
  buffer = true,
  desc = "VimTeX table of contents",
})
