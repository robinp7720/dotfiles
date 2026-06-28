local root = vim.fn.getcwd()

vim.opt.runtimepath:prepend(root)
package.path = table.concat({
  root .. "/lua/?.lua",
  root .. "/lua/?/init.lua",
  package.path,
}, ";")

local specs = require("plugins.lsp")
local lsp = require("config.lsp")
local sources = {}
local blink_version

local function inspect_specs(items)
  for _, spec in ipairs(items) do
    if type(spec) == "string" then
      sources[spec] = true
    elseif type(spec) == "table" then
      if type(spec[1]) == "string" then
        sources[spec[1]] = true
        if spec[1] == "saghen/blink.cmp" then
          blink_version = spec.version
        end
      end
      if type(spec.dependencies) == "table" then
        inspect_specs(spec.dependencies)
      end
    end
  end
end

inspect_specs(specs)

for _, source in ipairs({
  "mason-org/mason.nvim",
  "mason-org/mason-lspconfig.nvim",
  "neovim/nvim-lspconfig",
  "saghen/blink.cmp",
}) do
  assert(sources[source], source .. " should be configured")
end

assert(blink_version == "1.*", "blink.cmp should stay on its stable v1 API")

for _, server in ipairs({
  "clangd",
  "copilot",
  "emmet_language_server",
  "eslint",
  "gopls",
  "hls",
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
}) do
  assert(vim.list_contains(lsp.servers, server), server .. " should be managed")
end

assert(type(lsp.on_attach) == "function", "LSP mappings should be buffer-local")
assert(type(lsp.setup) == "function", "LSP setup should use native vim.lsp configuration")
assert(type(lsp.mason_servers) == "table", "Mason servers should be tracked separately")
assert(type(lsp.system_servers) == "table", "system LSP exceptions should be explicit")
assert(not vim.list_contains(lsp.mason_servers, "hls"), "HLS should not be installed through Mason")
assert(vim.list_contains(lsp.system_servers, "hls"), "the existing system HLS should remain enabled")

for _, server in ipairs(lsp.servers) do
  if server ~= "hls" then
    assert(vim.list_contains(lsp.mason_servers, server), server .. " should remain Mason-managed")
  end
end

print("lsp_spec: ok")
