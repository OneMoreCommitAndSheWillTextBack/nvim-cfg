# cinder-workspace

Aggregate several project directories under one workspace directory using
symlinks. Workspaces are persistent, named directories under one base
directory; that base *is* the list of workspaces, so there is nothing to save,
register, export or import.

```lua
local workspace = require("cinder_workspace")

workspace.new("rtl-sim")
workspace.attach("~/project/rtl", { name = "rtl" })
workspace.attach("~/project/simulator")
workspace.close()

workspace.open("rtl-sim")   -- by name, any time later
workspace.delete("rtl-sim") -- removes the links and the directory, never the targets
```

`:CinderWorkspace list` opens the manager (requires `cinder-ui`): browse
workspaces and their links, `<CR>` open, `n` new, `a` attach, `x` detach,
`D` delete. The other subcommands are `new`, `open`, `delete`, `attach`,
`detach`, `close` and `current`; `open` and `delete` complete workspace names.

The base is `$CINDER_WORKSPACE` when set (must already exist), otherwise
`setup({ default_base = ... })`, otherwise `stdpath("state")/cinder-workspace`.

When a workspace is selected, `<leader>e` and `<leader>E` open the Snacks
explorer at its root. Without a selected workspace they retain the project-root
and cwd behaviors from LazyVim.

See [`doc/des.md`](doc/des.md) for the behavior contract and
`:help cinder-workspace` for the reference.

```sh
nvim --headless -u NONE -i NONE -l tests/run.lua
```
