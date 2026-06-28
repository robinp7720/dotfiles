local map = vim.keymap.set

map("n", "z=", function()
  local suggestions = vim.fn.spellsuggest(vim.fn.expand("<cword>"))
  vim.ui.select(suggestions, { prompt = "Spelling suggestions" }, function(choice)
    if choice then
      vim.cmd.normal({ args = { '"_ciw' .. choice }, bang = true })
    end
  end)
end, { desc = "Spelling suggestions" })

vim.cmd([[cnoreabbrev <expr> w!! getcmdtype() == ':' && getcmdline() ==# 'w!!' ? 'w !sudo tee > /dev/null %' : 'w!!']])
