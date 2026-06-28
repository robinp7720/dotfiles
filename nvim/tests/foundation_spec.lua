local root = vim.fn.getcwd()

vim.opt.runtimepath:prepend(root)
package.path = table.concat({
  root .. "/lua/?.lua",
  root .. "/lua/?/init.lua",
  package.path,
}, ";")

local function assert_file(path)
  assert(vim.fn.filereadable(root .. "/" .. path) == 1, path .. " should exist")
end

local function assert_missing(path)
  assert(vim.fn.filereadable(root .. "/" .. path) == 0, path .. " should be removed")
end

assert_file("init.lua")
assert_missing("init.vim")
assert_missing("init.vim.ncm")
assert_missing("coc-settings.json")

vim.g.mapleader = " "
vim.g.maplocalleader = ","

require("config.options")
require("config.autocmds")
local commands = require("config.commands")

assert(vim.o.number, "line numbers should remain enabled")
assert(vim.o.spell, "spell checking should remain enabled")
assert(vim.o.spelllang == "en_us,de_de", "English and German spelling should remain enabled")
assert(vim.o.colorcolumn == "80", "the 80-column guide should remain enabled")
assert(vim.o.textwidth == 79, "text width should remain 79")
assert(vim.filetype.match({ filename = "/tmp/rtorrent.rc" }) == "rtorrent")

assert(vim.deep_equal(commands.compile_command("c", "/tmp/main.c", "/tmp/main", {}), {
  "gcc",
  "-O3",
  "/tmp/main.c",
  "-o",
  "/tmp/main",
}))
assert(vim.deep_equal(commands.compile_command("cpp", "/tmp/main.cpp", "/tmp/main", { "-Wall" }), {
  "g++",
  "-O3",
  "/tmp/main.cpp",
  "-o",
  "/tmp/main",
  "-Wall",
}))
assert(vim.fn.exists(":Runc") == 2, ":Runc should remain available")

print("foundation_spec: ok")
