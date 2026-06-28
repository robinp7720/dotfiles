vim.filetype.add({
  pattern = {
    [".*rtorrent%.rc.*"] = "rtorrent",
  },
})

local group = vim.api.nvim_create_augroup("dotfiles_config", { clear = true })

local function set_spell_highlights()
  vim.api.nvim_set_hl(0, "SpellCap", { undercurl = true })
  vim.api.nvim_set_hl(0, "SpellBad", { undercurl = true, sp = "Red" })
  vim.api.nvim_set_hl(0, "SpellRare", { bold = true })
end

vim.api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = set_spell_highlights,
})

set_spell_highlights()
