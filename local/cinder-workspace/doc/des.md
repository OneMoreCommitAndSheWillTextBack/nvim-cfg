# cinder-workspace 设计

本文档是行为契约，粒度到公开 API、命令、管理器 UI 和模块间函数。
实现与本文档不一致时，以本文档为准修正实现或同步修订本文档。

## 1. 工作区是什么

工作区是 base 目录下一个有名称、长期保留的目录，其中的符号链接把几个项目
聚合成一棵目录树：

```text
<workspace-base>/
├── rtl-sim/
│   ├── .cinder-workspace
│   ├── rtl       -> <projects>/rtl
│   └── simulator -> <projects>/simulator
└── ircx-fs/
    ├── .cinder-workspace
    └── ...
```

**磁盘上只有这一种状态。** 工作区目录里的链接是工作区内容的唯一来源，
base 目录本身是工作区清单的唯一来源；内存只记录当前选中的工作区路径。

- `attach/detach` 成功后变更立即保留在磁盘上，没有 save 步骤。
- `new` 完成后工作区立即出现在清单里；目录被删除后立即从清单消失。没有登记步骤。
- 关闭工作区、切换工作区或退出 Neovim 都不删除工作区目录；删除只能显式 `delete`。
- 工作区里的其他普通文件、真实目录不属于 folder 列表，插件不自动处理它们。
- 插件的目录操作只管理链接，不复制、移动或删除源项目内容。

没有快照、registry 和 export/import。早期 base 放在 `/tmp`，目录会随重启丢失，
所以需要 JSON 快照保存、registry 记录、import 重建；base 改为持久目录后，目录本身
就是保存，这一整层被移除。相应地，`/tmp` 免费提供的清理改由显式 `delete` 承担。
第一版只支持 POSIX。

## 2. base 与当前工作区

所有工作区都位于 `<workspace-base>/<name>`，名称在 base 内唯一，是工作区的主键。
base 按以下顺序解析，每次操作时重新解析：

1. 非空的 `CINDER_WORKSPACE`。必须是绝对路径、已存在且可访问的目录；
   无效时直接报错，不回退。插件不创建它。
2. `setup({ default_base = ... })` 传入的目录。
3. `stdpath("state")/cinder-workspace`。

后两者必须是绝对路径；缺失时由 `new` 按 0755 逐级创建，存在但不是目录则报错。
只读操作（`list/open/delete`）不创建 base：base 尚不存在时清单为空。

工作区根目录必须是真实目录，包含有效的普通 marker 文件 `.cinder-workspace`：

```json
{ "plugin": "cinder-workspace", "version": 1 }
```

marker 只标识目录格式，不记录会话 token、folder 清单或进程信息。
base 下没有有效 marker 的目录、普通文件一律不是工作区：不出现在清单里，
也不能被 open 或 delete。

整个 Neovim 只有一个当前工作区，各 tab 共用这一选择。`new/open` 成功后替换
当前选择，失败保留旧选择。当前选择只存在于内存，重启后需要重新 open。

插件不自动执行 `cd/tcd/lcd`，不捕获、恢复 cwd，不绑定 tab，也不注册退出清理。

## 3. 公开 API

只提供模块函数，不提供 Workspace 类、实例方法或兼容别名：

```lua
local workspace = require("cinder_workspace")

workspace.new("rtl-sim")
workspace.attach("~/project/rtl", { name = "rtl" })
workspace.attach("~/project/simulator")
workspace.close()

workspace.open("rtl-sim")
workspace.delete("rtl-sim")
```

| API | 成功返回与行为 |
| --- | --- |
| `setup(opts?)` | 注册命令，可重复调用，不打开工作区；`opts.default_base` 设置第 2 节的第二级 base |
| `base()` | 当前解析出的 base 绝对路径；不创建目录 |
| `list()` | base 下全部有效工作区的 `{ name, root, folders }` 数组，按 name 排序；base 不存在时为 `{}` |
| `new(name)` | 创建空工作区并选中，返回绝对 root；任何同名对象已存在都报错 |
| `open(name)` | 验证 `<base>/<name>` 的目录和 marker 并选中，返回绝对 root；不创建或修复任何东西 |
| `current()` | 从已选 root 读取新的 `{ name, root, folders }` 快照；未选择时返回 nil |
| `attach(path?, opts?)` | 创建一个链接，返回 `{ name, path, type }`；path 为 nil 时取当前 cwd，`opts.name` 指定 alias，默认取输入路径 basename |
| `detach(name, opts?)` | 只删除指定链接，返回 true；链接不存在也成功，失效链接仍会被删除 |
| `close()` | 清空当前选择，返回 true；没有 current 时也成功 |
| `delete(name)` | 按第 6 节的规则删除工作区，返回 true；删的是当前工作区时同时清空当前选择 |

`attach/detach` 默认作用于当前工作区；`opts.workspace = name` 时作用于指定名称的
工作区，且不改变当前选择（管理器用它操作光标所在的工作区）。opts 出现未知键时报错。

`open/delete` 只接受名称，不接受路径；base 之外的目录不是工作区。

除 `setup` 外，操作失败统一返回 `nil, err`，err 为可操作的字符串；
`current()` 的“没有选择”返回 `nil`，当前 root 丢失或不可读则返回 `nil, err`。
核心 API 不调用 `vim.notify`，由命令或 UI 入口通知一次。

folders 是工作区目录直接子项中的符号链接，每项有 `name/path`，attach 的返回值
另带 `type`（`directory` 或 `file`）；path 是解析链接文本得到的绝对目标路径。
失效链接仍可列出、detach。

## 4. 命令

一个 `:CinderWorkspace {subcommand}` 命令分发全部操作：

| 子命令 | 行为 | 补全 |
| --- | --- | --- |
| `list` | 打开第 5 节的管理器 | — |
| `new {name}` | `new(name)` | — |
| `open {name}` | `open(name)` | 工作区名称 |
| `delete {name}` | `delete(name)`，成功后通知一次；不二次确认 | 工作区名称 |
| `attach [path] [alias]` | `attach(path, { name = alias })` | 文件路径（仅 path） |
| `detach {alias}` | `detach(alias)` | 当前工作区的 alias |
| `close` | `close()` | — |
| `current` | 通知显示当前工作区及其链接 | — |

命令行 `delete` 需要完整敲出名称，本身就是确认；单键触发的管理器删除才弹确认。
补全读取失败时返回空列表，不通知。

## 5. 管理器 UI

`:CinderWorkspace list` 打开一个基于 `cinder_ui` 的浮窗，居中，固定占编辑器宽高的
80%（下图只示意布局，不代表比例）：

```text
╭─ Cinder Workspace Manager ────────────────────────────────────────────────╮
│ Base ~/.local/state/nvim/cinder-workspace  ·  Current ircx-fs             │
│╭─[1]─Workspaces─────────╮╭─[2]─Links─────────────────────────────────────╮│
││● ircx-fs   4 links     ││  ecc-tools → ~/ecc-tools/                     ││
││  rtl-sim   2 links     ││  expr      → ~/expr/                          ││
││                        ││  ircx-fs   → /nfs/share/home/lark/ircx-fs/    ││
││                        ││! solver    → ~/project/solver  目标不存在     ││
│╰────────────────────────╯╰───────────────────────────────────────────────╯│
│ › 已挂载 solver → ~/project/solver                                        │
│                                                                           │
╰──── <CR> open · n new · a attach · x detach · D delete · c close · ? keys ╯
```

- **头部一行**：base 和当前工作区，即两次操作之间保持不变的事实。base 无效、
  清单读取失败或当前工作区读取失败时，错误显示在这里，不进状态区。
- **Workspaces**（左）：`list()` 的结果，`●` 标记当前工作区，行尾显示链接数与
  失效链接数。打开时光标落在当前工作区上。
- **Links**（右）：光标所在工作区的链接，`alias → target`。目标是目录时带 `/`
  后缀；目标不存在的行以 `!` 标出。
- **状态区**（底部两行）：最近一次操作的结果，失败原样显示核心 API 的 err，
  过长时折成两行。打开时为空。
- **footer**：常用操作的按键；完整按键表按 `?` 显示在状态区。

尺寸与内容无关：

- 宽、高各取编辑器的 80%，高度不计命令行；宽度不小于 footer 的宽度，也不超出屏幕。
- Workspaces 与 Links 按 2:3 分宽，Workspaces 卡片限制在 34–52 列。
- 放不下的行在行尾截断；放不下的列表滚动，光标所在行始终可见。
- 终端尺寸变化时按新的编辑器尺寸重新计算。

| 按键 | 行为 |
| --- | --- |
| `<Tab>` / `<S-Tab>` / `1` / `2` | 切换 Workspaces 与 Links |
| `j` `k` `<Down>` `<Up>` `gg` `G` | 在聚焦的列表里移动，`j/k` 接受计数 |
| `<CR>` | `open` 光标所在工作区；成功则关闭管理器并通知一次，失败留在管理器 |
| `n` | 输入名称，`new`；成功后留在管理器，光标移到新工作区 |
| `a` | 输入路径（默认 cwd），挂载到光标所在工作区，光标移到新链接 |
| `x` | 卸载光标所在链接；只在 Links 聚焦时生效 |
| `D` | 确认后 `delete` 光标所在工作区 |
| `c` | `close` 当前工作区 |
| `r` | 重新扫描 base |
| `?` | 在状态区显示完整按键表 |
| `q` / `<Esc>` | 关闭管理器 |

`a/x` 通过 `opts.workspace` 作用于光标所在的工作区，不要求它是当前工作区，
也不改变当前选择。输入用 `vim.ui.input`，删除确认用 `vim.fn.confirm`。

清单在打开、每次操作之后、按 `r` 和终端尺寸变化时重新读取并缓存；移动光标不访问磁盘。
管理器是单例：已打开时再次执行 `list` 只刷新并聚焦现有窗口。

## 6. 链接操作与保护边界

- name/alias 拒绝空字符串、完整的 `.`、`..`、路径分隔符和 NUL；alias 另保留
  `.cinder-workspace`。允许名称中正常的点，例如 `rtl.v2`。
- attach 的相对路径按调用时 cwd 解析，支持 `~`；path 为 nil 时取 cwd。目标必须是
  现有目录或普通文件，链接使用 `realpath` 得到的绝对路径；原输入若是符号链接，
  之后改向不会改变已绑定的目标。
- 先检查 alias：被其他目标或真实对象占用时失败。alias 无冲突但真实目标已经绑定时，
  返回已有 folder，不额外创建别名。
- 对已有工作区的读写都检查 root 和 marker。新增链接不覆盖已有对象；detach 先用
  `lstat` 确认对象是链接，再 unlink 链接本身，不要求链接目标仍存在。
- `new` 不覆盖：同名的工作区、非工作区目录或普通文件都使它失败且不被触碰。
  marker 写入失败时只撤销本次创建的 marker 和空 root，撤销不了就在错误里指出路径。

`delete` 是唯一会移除工作区目录的操作：

1. 只接受 base 下 marker 有效的目录。
2. 先扫描直接子项；除 marker 外只要有一个不是符号链接，就整体拒绝并列出它们，
   此时不改动任何东西。
3. 依次 unlink 每个链接、unlink marker、`rmdir` 根目录。先删链接再删 marker，
   因此中途失败时目录仍是有效工作区，可以重试。
4. 全程不递归、不跟随链接；链接目标永远不被触碰。

不使用 shell 拼接 `ln/mkdir/rm`。不提供强制覆盖、重命名、自动修复失效链接或扫描清理。
第一版不支持多个进程同时修改同一工作区，不增加锁、watcher 或后台协调服务。

## 7. Explorer 包装 API

配置侧的 `require("config.explorer")` 把当前工作区接到 Snacks：

| 函数 | 有当前工作区 | 没有当前工作区 |
| --- | --- | --- |
| `resolve_root("project")` | workspace root | `LazyVim.root()` |
| `resolve_root("cwd")` | workspace root | 当前 cwd |

`open(mode)`、`find_files(mode)`、`grep(mode)` 用上表选出的目录调用
`Snacks.explorer` / `Snacks.picker.files` / `Snacks.picker.grep`；目录来自工作区时
两个 picker 带 `follow = true`，以便穿过符号链接。

当前工作区读取失败时包装层通知一次错误，并按没有工作区处理。
包装层只选择 root：不修改 `LazyVim.root`，不管理 LSP、buffer 或 session。
`cinder_workspace` 本身不依赖 Snacks 或 LazyVim。

## 8. 模块与函数

```text
commands ──► api（init，经 setup 注入，不反向 require）
         ──► ui.open(api)
ui       ──► api、cinder_ui（函数内延迟 require）
init     ──► view
view     ✗ 不依赖任何上层，不读写当前选择
```

### 8.1 `view.lua`（目录与链接）

| 函数 | 成功返回 | 作用 |
| --- | --- | --- |
| `M.set_default_base(path)` | — | 记录 setup 传入的 base；nil 或空串清除 |
| `M.base()` | `string` | 按第 2 节解析 base，不创建 |
| `M.list()` | `Snapshot[]` | 扫描 base，对每个子项调用 `M.read`，忽略读取失败的条目，按 name 排序 |
| `M.locate(name)` | `string` root | 校验名称并确认 `<base>/<name>` 存在；不检查 marker |
| `M.find(name)` | `Snapshot` | `locate` + `read` |
| `M.create(name)` | `string` root | 解析并按需创建 base，拒绝同名对象，创建 root 和 marker |
| `M.read(root)` | `Snapshot` | 验证真实目录和 marker，读取直接子项中的链接 |
| `M.attach(root, path?, alias?)` | `Folder`（带 `type`） | 解析目标与 alias，查重后创建一个链接 |
| `M.detach(root, alias)` | `true` | 只 unlink 符号链接；不存在也成功 |
| `M.delete(name)` | `string` 已删除的 root | 第 6 节的删除流程 |

`Snapshot = { name, root, folders = Folder[] }`，`Folder = { name, path }`。

### 8.2 `init.lua`（公开 API 与当前选择）

只持有 `current_root`。第 3 节的函数逐一转发到 view；`attach/detach` 在这里校验
opts 的键并解析目标 root（`opts.workspace` → `view.locate`，否则当前 root）；
`delete` 在 view 成功后比较返回的 root，相同则清空当前选择。

### 8.3 `commands.lua`（命令层）

`M.setup(api)` 注册 `:CinderWorkspace` 及补全；`list` 分支内才 require `ui`。

### 8.4 `ui.lua`（管理器）

| 函数 | 返回 | 作用 |
| --- | --- | --- |
| `M.create_controller(api)` | controller | 构造卡片树 `root` 和状态，立即 `reload` 一次；不开窗、不注册按键，供 headless 测试 |
| `M.open(api)` | App；`cinder_ui` 不可用时 `nil, err` | 单例开窗并注册第 5 节的按键 |
| `M.close()` / `M.is_open()` | `true` / `boolean` | 关闭、查询单例窗口 |

controller 上的操作（`reload/move/focus/open_selected/create/attach/detach_selected/`
`delete_selected/close_current`）不弹任何输入或确认；交互提示只在 `M.open` 的按键
回调里。

## 9. 通知归属

| 来源 | 通知方 | 方式 |
| --- | --- | --- |
| 子命令失败 | commands | `vim.notify` ERROR 一次 |
| `delete {name}` 成功 | commands | `vim.notify` INFO 一次 |
| 管理器内操作的成功与失败 | ui | 状态区，不 notify |
| 管理器 `<CR>` 打开成功 | ui | 关窗后 `vim.notify` INFO 一次 |
| 管理器无法打开 | commands | `vim.notify` ERROR 一次 |
| explorer 包装读取 current 失败 | 配置侧包装 | `vim.notify` ERROR 一次 |

## 10. 不做的事

快照与 export/import、registry、base 之外的工作区、按路径 open、重启后自动恢复
上次的工作区、重命名、强制覆盖、失效链接自动修复、dirty 状态与自动保存、
退出拦截、cwd/tab/session 生命周期、LSP 多根配置、Windows 兼容层。
