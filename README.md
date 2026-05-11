# compmod.nvim

Small asynchronous compile/run helper for Neovim.

`compmod.nvim` opens command output in a compilation buffer, highlights
`file:line:column:` diagnostics, and lets you jump through them with `ç` and
`Ç`. It has no required dependencies.

## Requirements

- Neovim 0.10+

## Install

Using Neovim's built-in `vim.pack`:

```lua
vim.pack.add({
  { src = "https://github.com/JNSFilipe/compmod.nvim" },
})
```

For local development:

```lua
vim.pack.add({
  { src = "file://" .. vim.fn.expand("~/Documents/GitHub/compmod.nvim"), name = "compmod.nvim" },
})
```

Using lazy.nvim:

```lua
{
  "JNSFilipe/compmod.nvim",
  opts = {
    keymaps = true,
  },
}
```

Or from a local checkout:

```lua
{
  "JNSFilipe/compmod.nvim",
  dir = vim.fn.expand("~/Documents/GitHub/compmod.nvim"),
}
```

## Configure

```lua
require("compmod").setup({
  split = "botright new",
  prompt_before_kill = true,
  highlight_errors = true,
  commands = true,
  keymaps = {
    make = "<leader>m",
    compile = "<leader>M",
    grep = "<leader>r",
    stop = "<leader>k",
  },
})
```

`keymaps = true` installs the default mappings:

| Key | Action |
| --- | --- |
| `<leader>m` | Pick a Makefile target and run `make -k {target}` |
| `<leader>M` | Prompt for a shell command |
| `<leader>r` | Prompt for an `rg --vimgrep --smart-case` search |

Add `stop = "<leader>k"` in the mapping table if you want a global stop
mapping.

## Commands

| Command | Action |
| --- | --- |
| `:CompmodRun {cmd}` | Run `{cmd}` asynchronously |
| `:CompmodCompile` | Prompt for a command |
| `:CompmodGrep` | Prompt for a grep pattern |
| `:CompmodMake` | Pick a Makefile target |
| `:CompmodStop` | Stop the active process |

## Compilation Buffer Keys

| Key | Action |
| --- | --- |
| `ç` | Next diagnostic |
| `Ç` | Previous diagnostic |
| `<CR>` | Open diagnostic under cursor |
| `<C-c>` | Stop the running process |
| `q` | Close the output window |

## API

```lua
local compmod = require("compmod")

compmod.run_command_async("make -k test")
compmod.prompt_and_run_command_async()
compmod.grep_async()
compmod.make_targets_async()
compmod.stop()
```

For custom target pickers, pass a picker callback:

```lua
require("compmod").setup({
  picker = function(items, opts, on_select)
    vim.ui.select(items, { prompt = opts.prompt }, on_select)
  end,
})
```
