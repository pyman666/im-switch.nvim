-- im-switch.init - 核心调度逻辑
--
-- Windows: Lua FFI 直接 PostMessageW 切输入法（免 Python）
-- macOS:   Lua FFI 直接 TISSelectInputSource 切输入源（免 im-select）
-- 两条路径都在进程内、非阻塞，Neovim 全程不等待。
--
-- 设计底线（同原版两条，不可妥协）：
--   1. 按 Esc 之后必须是英文输入法——normal 模式键位不能被中文候选词吃掉
--   2. Neovim 全程不卡顿——切换只能走非阻塞路径，不能同步等 IME 响应

local M = {}

M._VERSION = "1.1.0"

local config = require("im-switch.config")

local backend ---@type table

--- 按平台加载对应后端
local function load_backend()
  if config.options.os == "windows" then
    return require("im-switch.backend.windows")
  elseif config.options.os == "mac" then
    return require("im-switch.backend.mac")
  end
  return nil
end

--- 切换输入法。target 可以是 en/zh 别名或平台原始标识。
--- 两个平台都在进程内 FFI 瞬发。
---@param target string
---@return boolean 成功投递/选中返回 true
local function switch(target)
  if not backend then
    return false
  end
  local id = config.resolve(target)
  return backend.switch(id)
end

--- 查询当前输入法（同步），返回可读字符串；失败返回 nil。
---@return string|nil
local function get_current()
  if not backend or not backend.get then
    return nil
  end
  return backend.get()
end

--- 同步切回（退出时用，确保 Neovim 结束前生效）。
--- 两个平台都是进程内 FFI 同步调用。
---@param target string
---@return boolean
local function switch_sync(target)
  if not backend then
    return false
  end
  local id = config.resolve(target)
  if backend.switch_sync then
    return backend.switch_sync(id)
  end
  return backend.switch(id)
end

--- 搜索命令行状态机。
--- 进入 / 或 ? 时切中文，离开时切回英文。用状态机而非依赖 v:event.cmdtype
--- 在 CmdlineLeave 时的值——离开时只看状态，保证回车或 Esc 都必定切回英文
---（normal 模式键位底线）。
local in_search = false

--- 安装 autocmd（等价原版的 augroup）
local function setup_autocmds()
  local group = vim.api.nvim_create_augroup("ImSwitch", { clear = true })

  vim.api.nvim_create_autocmd("InsertLeave", {
    group = group,
    callback = function()
      if config.options.on_leave then
        switch("en")
      end
    end,
  })

  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = function()
      if not config.options.on_enter then
        return
      end
      -- 普通编辑切中文。注意：Terminal Mode 不触发 InsertEnter（那是 t 模式，
      -- 走下面的 TermEnter/TermLeave），所以这里的 terminal 分支基本不命中，保留仅为兜底。
      if vim.bo.buftype == "terminal" then
        switch("en")
      else
        switch("zh")
      end
    end,
  })

  -- Terminal Mode：进出分别触发 TermEnter/TermLeave（t 模式不触发 InsertEnter/InsertLeave）。
  -- 关键区分两种终端：
  --   1. agent-buffer 的聊天框（vim.b.agent_buffer 有值）＝自然语言对话，常打中文 → 切「中文」。
  --   2. 普通终端 :terminal ＝ shell 命令 → 切「英文」。
  -- 出终端（Esc→Normal）：一律切英文（底线 #1，normal 键位不能被中文候选词吃掉）。
  vim.api.nvim_create_autocmd("TermEnter", {
    group = group,
    callback = function()
      if not config.options.on_enter then
        return
      end
      if vim.b.agent_buffer then
        switch("zh")  -- agent 聊天框＝自然语言对话
      else
        switch("en")  -- 普通终端＝shell 命令
      end
    end,
  })

  vim.api.nvim_create_autocmd("TermLeave", {
    group = group,
    callback = function()
      if config.options.on_leave then
        switch("en")
      end
    end,
  })

  vim.api.nvim_create_autocmd("CmdlineEnter", {
    group = group,
    callback = function(ev)
      if not config.options.on_search then
        return
      end
      -- 内置 CmdlineEnter 的 ev.data 是 nil，cmdtype 在 v:event 里；
      -- 用错字段会让 in_search 永远为 false，/ 和 ? 搜索切换完全失效。
      local cmdtype = vim.v.event.cmdtype or ""
      if cmdtype ~= "/" and cmdtype ~= "?" then
        return
      end
      in_search = true
      switch("zh")
    end,
  })

  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    callback = function()
      if not in_search then
        return
      end
      in_search = false
      switch("en")
    end,
  })

  -- 退出时切回中文。两个平台都是进程内 FFI 调用，天然同步、瞬发。
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if config.options.on_exit then
        switch_sync("zh")
      end
    end,
  })
end

--- 插件入口。重复调用安全（autocmd 用 clear=true 幂等）。
---@param opts table|nil
function M.setup(opts)
  -- 重建前先清干净旧状态：搜索态不能跨 setup 残留，unsupported OS 分支也会 return，
  -- 所以在这里统一清组，避免旧 autocmd 留下空转。
  in_search = false
  vim.api.nvim_create_augroup("ImSwitch", { clear = true })

  config.setup(opts)

  if config.options.os == "linux" then
    vim.notify(
      "[im-switch] 暂未内置 Linux 后端（可参考 lua/im-switch/backend/ 自行接 fcitx5/ibus）",
      vim.log.levels.WARN
    )
    backend = nil
    return
  end

  backend = load_backend()
  if not backend then
    vim.notify(
      ("[im-switch] 不支持的平台: %s"):format(config.options.os),
      vim.log.levels.ERROR
    )
    return
  end

  setup_autocmds()
end

--- :IMSwitch 命令实现。
--- version: 任何时候可查（不依赖 backend）。
--- get: 同步查询当前输入法。
--- 其他: 切换输入法。
---@param target string
function M.command(target)
  if target:lower() == "version" then
    vim.notify(
      ("[im-switch] im-switch.nvim v%s"):format(M._VERSION),
      vim.log.levels.INFO
    )
    return
  end

  if not backend then
    return
  end
  if target:lower() == "get" then
    local cur = get_current()
    vim.notify(
      ("[im-switch] 当前输入法: %s"):format(tostring(cur)),
      vim.log.levels.INFO
    )
    return
  end
  if not switch(target) then
    vim.notify(
      ("[im-switch] 切换失败：找不到输入法/输入源 %s（先用 :IMSwitch get 查当前标识）"):format(
        target
      ),
      vim.log.levels.WARN
    )
  end
end

--- 命令行补全
---@return string[]
function M.complete()
  return { "en", "zh", "get", "version" }
end

return M
