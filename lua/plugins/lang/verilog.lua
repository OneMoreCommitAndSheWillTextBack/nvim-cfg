-- SystemVerilog / Verilog RTL workflow:
--   * `slang_server` (when installed) for semantic definitions, references, hover & inlay hints
--   * `verible` for style diagnostics and formatting (`<leader>cf`)
--   * `<leader>cL` runs project-wide `make lint` (Verilator) asynchronously and populates
--     Quickfix / Trouble so `[q` / `]q` and `<leader>xx` jump straight to RTL source lines.
--   * `<leader>cV` opens `make lint` interactively in a terminal pane.

local env = require("config.env")

if not env.langs.verilog then
  return {}
end

local VERILATOR_EFM = table.concat({
  "%%%tError-%*[^:]: %f:%l:%c: %m",
  "%%%tError: %f:%l:%c: %m",
  "%%%tError-%*[^:]: %f:%l: %m",
  "%%%tError: %f:%l: %m",
  "%%%tWarning-%*[^:]: %f:%l:%c: %m",
  "%%%tWarning: %f:%l:%c: %m",
  "%%%tWarning-%*[^:]: %f:%l: %m",
  "%%%tWarning: %f:%l: %m",
  "%f:%l:%c: %trror: %m",
  "%f:%l:%c: %tarning: %m",
}, ",")

local function lint_dirs(dir)
  local found = {}
  for _, pat in ipairs({ "", "*/", "*/*/", "*/*/*/" }) do
    for _, makefile in ipairs(vim.fn.glob(dir .. "/" .. pat .. "Makefile", false, true)) do
      local ok, lines = pcall(vim.fn.readfile, makefile)
      if ok then
        for _, line in ipairs(lines) do
          if line:match("^lint:") then
            found[#found + 1] = vim.fn.fnamemodify(makefile, ":h")
            break
          end
        end
      end
    end
  end
  return found
end

local function pick_lint_dir(cb)
  local file = vim.api.nvim_buf_get_name(0)
  local dir = file ~= "" and vim.fn.fnamemodify(file, ":h") or vim.fn.getcwd()
  local levels = { dir }
  local guard = 0
  while guard < 6 do
    local parent = vim.fn.fnamemodify(levels[#levels], ":h")
    if parent == levels[#levels] or parent == vim.fn.expand("~") then
      break
    end
    levels[#levels + 1] = parent
    guard = guard + 1
  end

  local candidates = {}
  for _, ancestor in ipairs(levels) do
    candidates = lint_dirs(ancestor)
    if #candidates > 0 then
      break
    end
  end

  if #candidates == 0 then
    LazyVim.warn("No Makefile with a `lint` target found")
    return
  end
  if #candidates == 1 then
    cb(candidates[1])
  else
    vim.ui.select(candidates, { prompt = "make lint in:" }, function(choice)
      if choice then
        cb(choice)
      end
    end)
  end
end

local function run_verilator_quickfix(cwd)
  vim.notify("Running `make lint` in " .. vim.fn.fnamemodify(cwd, ":~") .. "...", vim.log.levels.INFO)
  vim.system(
    { "make", "lint" },
    { cwd = cwd, text = true },
    vim.schedule_wrap(function(res)
      local combined = ((res.stdout or "") .. "\n" .. (res.stderr or "")):gsub("%s+$", "")
      local lines = combined ~= "" and vim.split(combined, "\n", { plain = true }) or {}

      -- Resolve relative paths in Verilator diagnostics against `cwd`.
      local prev_lcd = vim.fn.getcwd()
      pcall(vim.cmd, "lcd " .. vim.fn.fnameescape(cwd))
      vim.fn.setqflist({}, " ", {
        title = "make lint (" .. cwd .. ")",
        lines = lines,
        efm = VERILATOR_EFM,
      })
      pcall(vim.cmd, "lcd " .. vim.fn.fnameescape(prev_lcd))

      local qf = vim.fn.getqflist()
      local issue_count = 0
      for _, item in ipairs(qf) do
        if item.valid == 1 then
          issue_count = issue_count + 1
        end
      end

      if res.code == 0 and issue_count == 0 then
        vim.notify("Verilator `make lint` passed cleanly!", vim.log.levels.INFO)
        return
      end

      local ok_trouble, trouble = pcall(require, "trouble")
      if ok_trouble and issue_count > 0 then
        trouble.open("qflist")
      else
        vim.cmd("botright copen")
      end
      vim.notify(
        string.format("make lint finished (exit %d, %d parsed diagnostics)", res.code, issue_count),
        res.code == 0 and vim.log.levels.WARN or vim.log.levels.ERROR
      )
    end)
  )
end

local has_slang = vim.fn.executable("slang-server") == 1
  or (vim.uv or vim.loop).fs_stat(vim.fn.stdpath("data") .. "/mason/bin/slang-server") ~= nil

return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        svlangserver = { enabled = false },
        slang_server = { enabled = has_slang },
        verible = {
          cmd = {
            "verible-verilog-ls",
            "--rules=-parameter-name-style,-explicit-parameter-storage-type,"
              .. "-always-comb,-macro-name-style,-line-length",
          },
        },
      },
    },
  },
  {
    "stevearc/conform.nvim",
    optional = true,
    opts = {
      formatters_by_ft = {
        systemverilog = { "verible" },
        verilog = { "verible" },
      },
    },
  },
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      local ok, parsers = pcall(require, "nvim-treesitter.parsers")
      local known = type(parsers) == "table" and (parsers.get_parser_configs and parsers.get_parser_configs() or parsers)
        or nil
      opts.ensure_installed = opts.ensure_installed or {}
      for _, lang in ipairs({ "systemverilog", "verilog" }) do
        if not known or known[lang] ~= nil then
          if not vim.tbl_contains(opts.ensure_installed, lang) then
            table.insert(opts.ensure_installed, lang)
          end
          break
        end
      end
    end,
  },
  {
    "LazyVim/LazyVim",
    init = function()
      vim.api.nvim_create_autocmd("FileType", {
        pattern = { "verilog", "systemverilog" },
        callback = function()
          vim.b.autoformat = false
        end,
      })

      vim.keymap.set("n", "<leader>cL", function()
        pick_lint_dir(run_verilator_quickfix)
      end, { desc = "Verilator Lint -> Trouble/Quickfix" })

      vim.keymap.set("n", "<leader>cV", function()
        pick_lint_dir(function(choice)
          Snacks.terminal.open({ "make", "lint" }, { cwd = choice })
        end)
      end, { desc = "Verilator Lint (Terminal)" })
    end,
  },
}
