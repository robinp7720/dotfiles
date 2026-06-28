return {
  {
    "Civitasv/cmake-tools.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    cmd = {
      "CMakeBuild",
      "CMakeDebug",
      "CMakeGenerate",
      "CMakeRun",
      "CMakeSelectConfigurePreset",
    },
    keys = {
      { "<leader>mg", "<cmd>CMakeGenerate<cr>", desc = "CMake generate" },
      { "<leader>mb", "<cmd>CMakeBuild<cr>", desc = "CMake build" },
      { "<leader>mr", "<cmd>CMakeRun<cr>", desc = "CMake run" },
      { "<leader>md", "<cmd>CMakeDebug<cr>", desc = "CMake debug" },
      { "<leader>ms", "<cmd>CMakeSelectConfigurePreset<cr>", desc = "CMake select preset" },
    },
    opts = {
      cmake_compile_commands_options = { action = "none" },
      cmake_dap_configuration = {
        name = "CMake target",
        type = "codelldb",
        request = "launch",
        stopOnEntry = false,
        runInTerminal = true,
      },
    },
  },
  {
    "lervag/vimtex",
    lazy = false,
    init = function()
      vim.g.tex_flavor = "latex"
      vim.g.vimtex_compiler_progname = "nvr"
      vim.g.vimtex_complete_enabled = 0
      vim.g.vimtex_fold_enabled = 1
      vim.g.vimtex_syntax_conceal_disable = 0
      vim.g.vimtex_view_method = "mupdf"
      vim.g.vimtex_toc_config = {
        indent_levels = 1,
        mode = 2,
        show_help = 0,
      }
    end,
  },
  {
    "glacambre/firenvim",
    lazy = false,
    build = ":call firenvim#install(0)",
  },
  {
    "chrisbra/csv.vim",
    event = { "BufReadPre", "BufNewFile" },
  },
  {
    "fladson/vim-kitty",
    event = { "BufReadPre", "BufNewFile" },
  },
  {
    "kovetskiy/sxhkd-vim",
    event = { "BufReadPre", "BufNewFile" },
  },
}
