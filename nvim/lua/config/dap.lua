local M = {}

M.adapters = { "codelldb", "python", "delve" }

function M.setup()
  local dap = require("dap")
  local dapui = require("dapui")

  require("mason-nvim-dap").setup({
    ensure_installed = M.adapters,
    automatic_installation = false,
    handlers = {},
  })

  dapui.setup()

  dap.listeners.after.event_initialized["dapui_config"] = dapui.open
  dap.listeners.before.event_terminated["dapui_config"] = dapui.close
  dap.listeners.before.event_exited["dapui_config"] = dapui.close
end

return M
