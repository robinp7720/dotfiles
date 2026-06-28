local M = {}

M.mason_servers = {
  "clangd",
  "copilot",
  "emmet_language_server",
  "eslint",
  "gopls",
  "jdtls",
  "jsonls",
  "ltex_plus",
  "lua_ls",
  "pyright",
  "rust_analyzer",
  "texlab",
  "tinymist",
  "ts_ls",
  "vala_ls",
  "yamlls",
}
M.system_servers = { "hls" }
M.servers = vim.list_extend(vim.deepcopy(M.mason_servers), M.system_servers)

local function map(buffer, mode, lhs, rhs, desc)
  vim.keymap.set(mode, lhs, rhs, { buffer = buffer, desc = desc })
end

function M.on_attach(event)
  local buffer = event.buf
  local client = assert(vim.lsp.get_client_by_id(event.data.client_id))

  map(buffer, "n", "gd", function() Snacks.picker.lsp_definitions() end, "Go to definition")
  map(buffer, "n", "gD", vim.lsp.buf.declaration, "Go to declaration")
  map(buffer, "n", "gy", function() Snacks.picker.lsp_type_definitions() end, "Go to type definition")
  map(buffer, "n", "gi", function() Snacks.picker.lsp_implementations() end, "Go to implementation")
  map(buffer, "n", "gr", function() Snacks.picker.lsp_references() end, "References")
  map(buffer, "n", "K", vim.lsp.buf.hover, "Hover documentation")
  map(buffer, "n", "]d", function() vim.diagnostic.jump({ count = 1, float = true }) end, "Next diagnostic")
  map(buffer, "n", "[d", function() vim.diagnostic.jump({ count = -1, float = true }) end, "Previous diagnostic")
  map(buffer, { "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, "Code action")
  map(buffer, "n", "<leader>cr", vim.lsp.buf.rename, "Rename symbol")
  map(buffer, { "n", "x" }, "<leader>cf", function()
    vim.lsp.buf.format({ async = true })
  end, "Format")
  map(buffer, "n", "<leader>cd", vim.diagnostic.open_float, "Diagnostic details")
  map(buffer, "n", "<leader>co", function()
    vim.lsp.buf.code_action({
      apply = true,
      context = { only = { "source.organizeImports" } },
    })
  end, "Organize imports")

  if client:supports_method("textDocument/inlineCompletion", buffer) then
    vim.lsp.inline_completion.enable(true, { bufnr = buffer })
    map(buffer, "i", "<C-l>", function()
      return vim.lsp.inline_completion.get() and "" or "<C-l>"
    end, "Accept inline completion")
    map(buffer, "i", "<M-]>", function()
      vim.lsp.inline_completion.select({ count = 1 })
    end, "Next inline completion")
    map(buffer, "i", "<M-[>", function()
      vim.lsp.inline_completion.select({ count = -1 })
    end, "Previous inline completion")
  end
end

function M.setup()
  local capabilities = require("blink.cmp").get_lsp_capabilities()
  vim.lsp.config("*", { capabilities = capabilities })

  vim.lsp.config("hls", {
    settings = {
      haskell = {
        checkParents = "CheckOnSave",
        checkProject = true,
        maxCompletions = 40,
        formattingProvider = "ormolu",
        plugin = {
          stan = { globalOn = true },
        },
      },
    },
  })

  vim.lsp.config("lua_ls", {
    settings = {
      Lua = {
        diagnostics = { globals = { "Snacks", "MiniIcons" } },
        workspace = { checkThirdParty = false },
      },
    },
  })

  vim.lsp.enable(M.system_servers)

  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("dotfiles_lsp", { clear = true }),
    callback = M.on_attach,
  })
end

return M
