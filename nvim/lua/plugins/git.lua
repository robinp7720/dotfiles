return {
  {
    "lewis6991/gitsigns.nvim",
    event = { "BufReadPre", "BufNewFile" },
    opts = {
      current_line_blame = false,
      on_attach = function(buffer)
        local gitsigns = require("gitsigns")
        local function map(mode, lhs, rhs, desc)
          vim.keymap.set(mode, lhs, rhs, { buffer = buffer, desc = desc })
        end

        map("n", "]h", function() gitsigns.nav_hunk("next") end, "Next Git hunk")
        map("n", "[h", function() gitsigns.nav_hunk("prev") end, "Previous Git hunk")
        map("n", "<leader>gs", gitsigns.stage_hunk, "Stage hunk")
        map("n", "<leader>gr", gitsigns.reset_hunk, "Reset hunk")
        map("x", "<leader>gs", function()
          gitsigns.stage_hunk({ vim.fn.line("."), vim.fn.line("v") })
        end, "Stage hunk")
        map("x", "<leader>gr", function()
          gitsigns.reset_hunk({ vim.fn.line("."), vim.fn.line("v") })
        end, "Reset hunk")
        map("n", "<leader>gp", gitsigns.preview_hunk_inline, "Preview hunk")
        map("n", "<leader>gb", function() gitsigns.blame_line({ full = true }) end, "Blame line")
        map("n", "<leader>gB", gitsigns.toggle_current_line_blame, "Toggle line blame")
        map("n", "<leader>gd", gitsigns.diffthis, "Diff file")
      end,
    },
  },
}
