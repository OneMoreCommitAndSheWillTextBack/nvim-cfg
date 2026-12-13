-- Headless tests for cinder-workspace.
-- Run: nvim --headless -u NONE -i NONE -l local/cinder-workspace/tests/run.lua

local source = debug.getinfo(1, "S").source:sub(2)
local plugin_root = vim.fn.fnamemodify(source, ":p:h:h")
local ui_root = vim.fn.fnamemodify(plugin_root, ":h") .. "/cinder-ui"
vim.opt.rtp:prepend(ui_root)
vim.opt.rtp:prepend(plugin_root)

local uv = vim.uv
local workspace = require("cinder_workspace")
local view = require("cinder_workspace.view")

local original_cinder_workspace = vim.env.CINDER_WORKSPACE
local original_home = vim.env.HOME
local passed = 0
local failed = 0

local function mkdir(path)
  assert(vim.fn.mkdir(path, "p") == 1 or uv.fs_stat(path), "无法创建目录：" .. path)
  return path
end

local function write(path, content)
  mkdir(vim.fs.dirname(path))
  local fd, err = uv.fs_open(path, "w", 420)
  assert(fd, tostring(err))
  assert(uv.fs_write(fd, content, 0) == #content)
  assert(uv.fs_close(fd))
end

local function remove(path)
  if uv.fs_lstat(path) then
    assert(vim.fn.delete(path, "rf") == 0, "无法清理测试目录：" .. path)
  end
end

local function expect_failure(value, err)
  assert(value == nil, "操作本应失败")
  assert(type(err) == "string" and err ~= "", "失败必须返回错误字符串")
end

local function names(items)
  return vim.tbl_map(function(item)
    return item.name
  end, items)
end

local function with_temp_workspace(callback)
  local root = vim.fn.tempname()
  local sources = mkdir(root .. "/sources")
  local paths = {
    root = root,
    base = mkdir(root .. "/base"),
    home = mkdir(root .. "/home"),
    sources = sources,
    alpha = mkdir(sources .. "/alpha"),
    beta = mkdir(sources .. "/beta"),
  }

  workspace.close()
  vim.env.CINDER_WORKSPACE = paths.base
  vim.env.HOME = paths.home
  local ok, err = xpcall(function()
    callback(paths)
  end, debug.traceback)
  workspace.close()
  view.set_default_base(nil)
  vim.env.CINDER_WORKSPACE = original_cinder_workspace
  vim.env.HOME = original_home
  remove(root)
  if not ok then
    error(err)
  end
end

local function run_case(name, callback)
  local ok, err = xpcall(callback, debug.traceback)
  if ok then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. "\n" .. err)
  end
end

run_case("new selects the workspace and open takes a name", function()
  with_temp_workspace(function(paths)
    local root, err = workspace.new("demo")
    assert(root, err)
    assert(root == paths.base .. "/demo")
    local snapshot, read_err = workspace.current()
    assert(snapshot, read_err)
    assert(snapshot.name == "demo" and snapshot.root == root and #snapshot.folders == 0)

    workspace.close()
    assert(workspace.current() == nil)
    local opened, open_err = workspace.open("demo")
    assert(opened == root, open_err)
    assert(workspace.current().root == root)

    -- 路径不是名称；失败的 open 保留原来的选择。
    expect_failure(workspace.open(root))
    expect_failure(workspace.open("missing"))
    assert(workspace.current().root == root)
  end)
end)

run_case("the base directory is the list", function()
  with_temp_workspace(function(paths)
    assert(#assert(workspace.list()) == 0)
    assert(workspace.new("zeta"))
    assert(workspace.new("alpha"))
    assert(workspace.attach(paths.alpha, { name = "rtl" }))

    -- base 里的陌生目录和普通文件不是工作区。
    mkdir(paths.base .. "/plain-dir")
    write(paths.base .. "/workspace-list.txt", "{}\n")

    local listed = assert(workspace.list())
    assert(vim.deep_equal(names(listed), { "alpha", "zeta" }), vim.inspect(names(listed)))
    assert(listed[1].root == paths.base .. "/alpha")
    assert(#listed[1].folders == 1 and listed[1].folders[1].name == "rtl")
    expect_failure(workspace.open("plain-dir"))
    expect_failure(workspace.open("workspace-list.txt"))

    -- 在插件之外删除目录后，它立即从清单消失。
    remove(paths.base .. "/zeta")
    assert(vim.deep_equal(names(assert(workspace.list())), { "alpha" }))
  end)
end)

run_case("new never overwrites existing objects", function()
  with_temp_workspace(function(paths)
    assert(workspace.new("taken"))
    assert(workspace.attach(paths.alpha))
    expect_failure(workspace.new("taken"))
    assert(uv.fs_readlink(paths.base .. "/taken/alpha"))

    mkdir(paths.base .. "/plain-dir")
    write(paths.base .. "/plain-dir/keep.txt", "keep")
    expect_failure(workspace.new("plain-dir"))
    assert(uv.fs_stat(paths.base .. "/plain-dir/keep.txt"))
    assert(not uv.fs_lstat(paths.base .. "/plain-dir/.cinder-workspace"))

    write(paths.base .. "/plain-file", "keep")
    expect_failure(workspace.new("plain-file"))
    assert(uv.fs_stat(paths.base .. "/plain-file").type == "file")

    expect_failure(workspace.new("a/b"))
    expect_failure(workspace.new(".."))
    assert(workspace.current().name == "taken")
  end)
end)

run_case("attach/detach conflicts and source protection", function()
  with_temp_workspace(function(paths)
    local root, err = workspace.new("links")
    assert(root, err)
    local folder, attach_err = workspace.attach(paths.alpha, { name = "rtl" })
    assert(folder, attach_err)
    local duplicate, duplicate_err = workspace.attach(paths.alpha, { name = "other" })
    assert(duplicate, duplicate_err)
    assert(duplicate.name == "rtl")
    assert(not uv.fs_lstat(root .. "/other"))

    expect_failure(workspace.attach(paths.beta, { name = "rtl" }))
    write(root .. "/occupied", "keep")
    expect_failure(workspace.attach(paths.beta, { name = "occupied" }))
    expect_failure(workspace.attach(paths.beta, { alias = "typo" }))

    assert(workspace.detach("missing"))
    expect_failure(workspace.detach("occupied"))
    assert(workspace.detach("rtl"))
    assert(not uv.fs_lstat(root .. "/rtl"))
    assert(uv.fs_stat(paths.alpha))
    assert(uv.fs_stat(root .. "/occupied"))
  end)
end)

run_case("attach file targets and cwd default", function()
  with_temp_workspace(function(paths)
    local root, err = workspace.new("files")
    assert(root, err)
    local file = paths.sources .. "/notes.md"
    write(file, "hello\n")
    local real_file = uv.fs_realpath(file)

    local entry, attach_err = workspace.attach(file)
    assert(entry, attach_err)
    assert(entry.name == "notes.md")
    assert(entry.type == "file")
    assert(uv.fs_readlink(root .. "/notes.md") == real_file)

    local original_cwd = vim.fn.getcwd()
    vim.cmd("cd " .. vim.fn.fnameescape(paths.beta))
    local default, default_err = workspace.attach()
    vim.cmd("cd " .. vim.fn.fnameescape(original_cwd))
    assert(default, default_err)
    assert(default.name == "beta")
    assert(uv.fs_readlink(root .. "/beta") == uv.fs_realpath(paths.beta))

    assert(vim.deep_equal(names(workspace.current().folders), { "beta", "notes.md" }))
  end)
end)

run_case("opts.workspace targets another workspace without selecting it", function()
  with_temp_workspace(function(paths)
    local other = assert(workspace.new("other"))
    local current = assert(workspace.new("current"))

    local folder, err = workspace.attach(paths.alpha, { workspace = "other", name = "rtl" })
    assert(folder, err)
    assert(uv.fs_readlink(other .. "/rtl") == uv.fs_realpath(paths.alpha))
    assert(not uv.fs_lstat(current .. "/rtl"))
    assert(workspace.current().root == current)

    assert(workspace.detach("rtl", { workspace = "other" }))
    assert(not uv.fs_lstat(other .. "/rtl"))
    expect_failure(workspace.attach(paths.alpha, { workspace = "missing" }))

    -- 没有当前工作区时，不带 opts.workspace 的 attach/detach 失败。
    workspace.close()
    expect_failure(workspace.attach(paths.alpha))
    expect_failure(workspace.detach("rtl"))
    assert(workspace.attach(paths.alpha, { workspace = "other" }))
  end)
end)

run_case("invalid links remain readable and detachable", function()
  with_temp_workspace(function(paths)
    local root, err = workspace.new("broken")
    assert(root, err)
    assert(workspace.attach(paths.alpha, { name = "alpha" }))
    assert(uv.fs_rmdir(paths.alpha))
    local snapshot, read_err = workspace.current()
    assert(snapshot, read_err)
    assert(#snapshot.folders == 1)
    assert(snapshot.folders[1].name == "alpha")
    assert(workspace.detach("alpha"))
    assert(not uv.fs_lstat(root .. "/alpha"))
  end)
end)

run_case("delete removes links and the directory, never the targets", function()
  with_temp_workspace(function(paths)
    local root = assert(workspace.new("doomed"))
    write(paths.alpha .. "/data.txt", "payload")
    assert(workspace.attach(paths.alpha))
    assert(workspace.attach(paths.beta))
    assert(uv.fs_rmdir(paths.beta)) -- 失效链接不妨碍删除

    local deleted, err = workspace.delete("doomed")
    assert(deleted == true, err)
    assert(not uv.fs_lstat(root))
    assert(uv.fs_stat(paths.alpha .. "/data.txt"))
    assert(workspace.current() == nil, "删除当前工作区后应清空当前选择")
    assert(#assert(workspace.list()) == 0)
    expect_failure(workspace.delete("doomed"))
  end)
end)

run_case("delete refuses foreign content and non-workspaces untouched", function()
  with_temp_workspace(function(paths)
    local keep = assert(workspace.new("keep"))
    local root = assert(workspace.new("mixed"))
    assert(workspace.attach(paths.alpha))
    write(root .. "/notes.txt", "mine")
    mkdir(root .. "/real-dir")

    local deleted, err = workspace.delete("mixed")
    expect_failure(deleted, err)
    assert(err:find("notes.txt", 1, true) and err:find("real-dir", 1, true), err)
    assert(uv.fs_readlink(root .. "/alpha"), "拒绝删除时不能已经动过链接")
    assert(uv.fs_stat(root .. "/.cinder-workspace"))
    assert(workspace.current().root == root)

    mkdir(paths.base .. "/plain-dir")
    write(paths.base .. "/plain-dir/keep.txt", "keep")
    expect_failure(workspace.delete("plain-dir"))
    assert(uv.fs_stat(paths.base .. "/plain-dir/keep.txt"))
    expect_failure(workspace.delete(paths.base .. "/keep"))
    expect_failure(workspace.delete("../sources"))
    assert(uv.fs_stat(paths.alpha))

    -- 删除非当前工作区不影响当前选择。
    assert(workspace.delete("keep"))
    assert(not uv.fs_lstat(keep))
    assert(workspace.current().root == root)
  end)
end)

run_case("invalid CINDER_WORKSPACE does not fall back", function()
  with_temp_workspace(function(paths)
    workspace.setup({ default_base = paths.root .. "/fallback" })
    vim.env.CINDER_WORKSPACE = paths.root .. "/missing"
    expect_failure(workspace.new("should-fail"))
    expect_failure(workspace.list())
    expect_failure(workspace.base())
    assert(not uv.fs_lstat(paths.root .. "/missing"))
    assert(not uv.fs_lstat(paths.root .. "/fallback"))
  end)
end)

run_case("default base is created by new only", function()
  with_temp_workspace(function(paths)
    local base = paths.root .. "/state/nested/cinder-workspace"
    vim.env.CINDER_WORKSPACE = nil
    workspace.setup({ default_base = base })

    assert(workspace.base() == base)
    assert(#assert(workspace.list()) == 0)
    expect_failure(workspace.open("nothing"))
    expect_failure(workspace.delete("nothing"))
    assert(not uv.fs_lstat(base), "只读操作不应创建 base")

    local root, err = workspace.new("first")
    assert(root == base .. "/first", tostring(err))
    assert(uv.fs_stat(root .. "/.cinder-workspace"))
    assert(vim.deep_equal(names(assert(workspace.list())), { "first" }))

    -- 非空的 CINDER_WORKSPACE 优先于 setup 传入的 base。
    vim.env.CINDER_WORKSPACE = paths.base
    assert(workspace.base() == paths.base)
    assert(#assert(workspace.list()) == 0)
  end)
end)

run_case("commands dispatch by name and complete workspace names", function()
  with_temp_workspace(function(paths)
    workspace.setup()
    workspace.setup()
    assert(vim.fn.exists(":CinderWorkspace") == 2)

    vim.cmd("CinderWorkspace new rtl-sim")
    vim.cmd("CinderWorkspace new rtl-fpga")
    vim.cmd("CinderWorkspace new docs")
    vim.cmd("CinderWorkspace attach " .. vim.fn.fnameescape(paths.alpha) .. " rtl")
    assert(uv.fs_readlink(paths.base .. "/docs/rtl"))

    vim.cmd("CinderWorkspace open rtl-sim")
    assert(workspace.current().name == "rtl-sim")

    local function completions(line)
      local found = vim.fn.getcompletion(line, "cmdline")
      table.sort(found)
      return found
    end
    assert(vim.deep_equal(completions("CinderWorkspace open "), { "docs", "rtl-fpga", "rtl-sim" }))
    assert(vim.deep_equal(completions("CinderWorkspace delete rtl-"), { "rtl-fpga", "rtl-sim" }))
    assert(vim.deep_equal(completions("CinderWorkspace open docs "), {}))
    assert(vim.deep_equal(completions("CinderWorkspace de"), { "delete", "detach" }))

    vim.cmd("CinderWorkspace open docs")
    assert(vim.deep_equal(completions("CinderWorkspace detach "), { "rtl" }))
    vim.cmd("CinderWorkspace detach rtl")
    assert(not uv.fs_lstat(paths.base .. "/docs/rtl"))

    vim.cmd("CinderWorkspace delete docs")
    assert(not uv.fs_lstat(paths.base .. "/docs"))
    assert(workspace.current() == nil)
    vim.cmd("CinderWorkspace close")
  end)
end)

run_case("manager controller drives the cursor workspace", function()
  with_temp_workspace(function(paths)
    local ui = require("cinder_ui")
    local manager = require("cinder_workspace.ui")
    assert(workspace.new("alpha-ws"))
    assert(workspace.attach(paths.alpha, { name = "rtl" }))
    local current = assert(workspace.new("beta-ws"))

    local ctrl = manager.create_controller(workspace)
    assert(ui.validate(ctrl.root) == nil)
    assert(ctrl.selected_workspace().name == "beta-ws", "光标应落在当前工作区")

    -- a/x 作用于光标所在工作区，而不是当前工作区。
    ctrl.move(-1)
    assert(ctrl.selected_workspace().name == "alpha-ws")
    local folder, attach_err = ctrl.attach(paths.beta)
    assert(folder, attach_err)
    assert(uv.fs_readlink(paths.base .. "/alpha-ws/beta"))
    assert(not uv.fs_lstat(current .. "/beta"))
    assert(workspace.current().root == current)
    assert(ctrl.selected_link().name == "beta", "光标应移到新链接")

    -- x 只在 Links 聚焦时生效。
    expect_failure(ctrl.detach_selected())
    assert(uv.fs_readlink(paths.base .. "/alpha-ws/beta"))
    ctrl.focus("links")
    assert(ctrl.detach_selected())
    assert(not uv.fs_lstat(paths.base .. "/alpha-ws/beta"))
    assert(ctrl.selected_link().name == "rtl")

    -- 失效链接在两个列表里都被标出。
    assert(uv.fs_rmdir(paths.alpha))
    ctrl.reload()
    local rendered = ui.render_string(ctrl.root, { width = 120, height = 30, focused_id = "links" })
    assert(rendered:find("1 broken", 1, true), rendered)
    assert(rendered:find("! rtl", 1, true), rendered)
    assert(rendered:find("● beta-ws", 1, true), rendered)

    -- n 之后光标落在新工作区；失败原样进入状态区且不改动清单。
    ctrl.focus("workspaces")
    assert(ctrl.create("gamma-ws"))
    assert(ctrl.selected_workspace().name == "gamma-ws")
    expect_failure(ctrl.create("gamma-ws"))
    assert(#ctrl.state.items == 3)
    rendered = ui.render_string(ctrl.root, { width = 120, height = 30, focused_id = "workspaces" })
    assert(rendered:find("工作区已存在", 1, true), rendered)

    -- <CR> 打开光标所在工作区。
    ctrl.move(0, "top")
    assert(ctrl.open_selected() == "alpha-ws")
    assert(workspace.current().name == "alpha-ws")

    -- D 删除光标所在工作区，光标留在清单范围内。
    ctrl.move(0, "bottom")
    assert(ctrl.delete_selected())
    assert(not uv.fs_lstat(paths.base .. "/gamma-ws"))
    assert(ctrl.selected_workspace().name == "beta-ws")
    assert(workspace.current().name == "alpha-ws")

    ctrl.close_current()
    assert(workspace.current() == nil)
  end)
end)

run_case("manager window is a singleton and closes on open", function()
  with_temp_workspace(function()
    local manager = require("cinder_workspace.ui")
    workspace.setup()
    assert(workspace.new("solo"))
    workspace.close()

    vim.cmd("CinderWorkspace list")
    assert(manager.is_open())
    local window = vim.api.nvim_get_current_win()
    vim.cmd("CinderWorkspace list")
    assert(vim.api.nvim_get_current_win() == window, "再次 list 应复用现有窗口")

    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "x", false)
    assert(not manager.is_open(), "<CR> 打开成功后应关闭管理器")
    assert(workspace.current().name == "solo")

    vim.cmd("CinderWorkspace list")
    assert(manager.is_open())
    manager.close()
    assert(not manager.is_open())
  end)
end)

run_case("manager list scrolls to keep the cursor visible", function()
  with_temp_workspace(function()
    workspace.setup()
    for index = 0, 40 do
      assert(workspace.new(("ws-%02d"):format(index)))
    end
    vim.cmd("CinderWorkspace list")
    local window = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_win_get_height(window) < 41, "清单必须比窗口长，否则本用例不成立")

    -- 清单比窗口长：光标所在行必须仍在可见范围内。
    vim.api.nvim_feedkeys("gg", "x", false)
    vim.api.nvim_feedkeys("G", "x", false)
    local shown = vim.wait(1000, function()
      return vim.api.nvim_get_current_line():find("ws-40", 1, true) ~= nil
    end)
    assert(shown, "G 之后光标行应显示最后一个工作区：" .. vim.api.nvim_get_current_line())
    require("cinder_workspace.ui").close()
  end)
end)

vim.env.CINDER_WORKSPACE = original_cinder_workspace
vim.env.HOME = original_home
print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then
  vim.cmd("cquit 1")
end
