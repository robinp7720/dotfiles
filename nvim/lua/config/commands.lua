local M = {}

function M.compile_command(filetype, source, output, extra_args)
  local compiler = filetype == "cpp" and "g++" or "gcc"
  local command = { compiler, "-O3", source, "-o", output }
  vim.list_extend(command, extra_args)
  return command
end

local function report_compile_failure(result)
  local output = result.stderr ~= "" and result.stderr or result.stdout
  local lines = vim.split(output, "\n", { plain = true, trimempty = true })

  vim.fn.setqflist({}, "r", {
    title = "Runc compiler output",
    lines = lines,
    efm = vim.o.errorformat,
  })
  vim.cmd.copen()
end

local function run_current_file(opts)
  local filetype = vim.bo.filetype
  if filetype ~= "c" and filetype ~= "cpp" then
    vim.notify(":Runc is only available for C and C++ buffers", vim.log.levels.ERROR)
    return
  end

  local source = vim.api.nvim_buf_get_name(0)
  if source == "" then
    vim.notify("Save the buffer before running it", vim.log.levels.ERROR)
    return
  end

  local output = vim.fn.tempname()
  local extra_args = opts.args == "" and {} or vim.fn.split(opts.args)
  local command = M.compile_command(filetype, source, output, extra_args)

  vim.system(command, { text = true }, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        report_compile_failure(result)
        return
      end

      vim.cmd("botright new")
      vim.bo.bufhidden = "wipe"
      vim.fn.jobstart({ output }, {
        term = true,
        on_exit = function()
          vim.uv.fs_unlink(output)
        end,
      })
      vim.cmd.startinsert()
    end)
  end)
end

vim.api.nvim_create_user_command("Runc", run_current_file, {
  nargs = "*",
  complete = "file",
  desc = "Compile and run the current C or C++ file",
})

return M
