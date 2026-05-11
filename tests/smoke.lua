vim.opt.runtimepath:prepend(vim.fn.getcwd())

local compmod = require("compmod")

assert(type(compmod.setup) == "function")
assert(type(compmod.run_command_async) == "function")
assert(type(compmod.prompt_and_run_command_async) == "function")
assert(type(compmod.grep_async) == "function")
assert(type(compmod.make_targets_async) == "function")
assert(type(compmod.stop) == "function")

compmod.setup({ commands = false, keymaps = false })
print("compmod.nvim smoke ok")
