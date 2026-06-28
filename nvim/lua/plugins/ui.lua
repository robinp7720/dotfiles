return {
  {
    "nanotech/jellybeans.vim",
    lazy = false,
    priority = 1100,
    config = function()
      vim.cmd.colorscheme("jellybeans")
    end,
  },
  {
    "nvim-mini/mini.nvim",
    lazy = false,
    priority = 1050,
    config = function()
      require("mini.icons").setup()
      MiniIcons.mock_nvim_web_devicons()

      require("mini.align").setup()
      require("mini.surround").setup({
        mappings = {
          add = "ys",
          delete = "ds",
          find = "",
          find_left = "",
          highlight = "",
          replace = "cs",
          suffix_last = "",
          suffix_next = "",
        },
        search_method = "cover_or_next",
      })
      vim.keymap.del("x", "ys")
      vim.keymap.set("x", "S", function() MiniSurround.add("visual") end, { desc = "Add surround" })
      vim.keymap.set("n", "yss", "ys_", { remap = true, desc = "Surround line" })
    end,
  },
  {
    "folke/snacks.nvim",
    lazy = false,
    priority = 1000,
    opts = {
      bigfile = { enabled = true },
      dashboard = { enabled = true },
      explorer = { enabled = true },
      gitbrowse = { enabled = true },
      input = { enabled = true },
      lazygit = { enabled = true },
      notifier = { enabled = true, timeout = 3000 },
      picker = { enabled = true },
      quickfile = { enabled = true },
      scope = { enabled = true },
      statuscolumn = { enabled = true },
      terminal = { enabled = true },
      words = { enabled = true },
      zen = { enabled = true },
    },
    keys = {
      { "<C-n>", function() Snacks.explorer() end, desc = "File explorer" },
      { "<leader>e", function() Snacks.explorer() end, desc = "File explorer" },
      { "<leader><space>", function() Snacks.picker.smart() end, desc = "Smart find files" },
      { "<leader>ff", function() Snacks.picker.files() end, desc = "Find files" },
      { "<leader>fg", function() Snacks.picker.grep() end, desc = "Find text" },
      { "<leader>fb", function() Snacks.picker.buffers() end, desc = "Find buffers" },
      { "<leader>fr", function() Snacks.picker.recent() end, desc = "Recent files" },
      { "<leader>sd", function() Snacks.picker.diagnostics() end, desc = "Diagnostics" },
      { "<leader>ss", function() Snacks.picker.lsp_symbols() end, desc = "Document symbols" },
      { "<leader>sS", function() Snacks.picker.lsp_workspace_symbols() end, desc = "Workspace symbols" },
      { "<leader>su", function() Snacks.picker.undo() end, desc = "Undo history" },
      { "<leader>sr", function() Snacks.picker.registers() end, desc = "Registers" },
      { "<leader>sk", function() Snacks.picker.keymaps() end, desc = "Keymaps" },
      { "<leader>gg", function() Snacks.lazygit() end, desc = "Lazygit" },
      { "<leader>go", function() Snacks.gitbrowse() end, mode = { "n", "x" }, desc = "Open Git remote" },
      { "<leader>z", function() Snacks.zen() end, desc = "Zen mode" },
      { "<C-/>", function() Snacks.terminal() end, desc = "Terminal" },
      { "<C-_>", function() Snacks.terminal() end, desc = "Terminal" },
    },
  },
  {
    "nvim-lualine/lualine.nvim",
    event = "VeryLazy",
    opts = {
      options = {
        globalstatus = true,
        theme = "auto",
      },
      tabline = {
        lualine_a = {
          { "buffers", mode = 2 },
        },
      },
      extensions = { "lazy", "mason", "quickfix" },
    },
  },
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    opts = {
      preset = "modern",
      spec = {
        { "<leader>c", group = "Code" },
        { "<leader>d", group = "Debug" },
        { "<leader>f", group = "Find" },
        { "<leader>g", group = "Git" },
        { "<leader>m", group = "CMake" },
        { "<leader>s", group = "Search" },
      },
    },
  },
}
