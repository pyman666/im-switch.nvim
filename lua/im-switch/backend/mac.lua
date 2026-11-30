-- im-switch.backend.mac - 通过 im-select CLI 切换输入源
--
-- 原理：im-select 底层用 TIS API（TISSelectInputSource）直接选中输入源，
-- 非阻塞。切换走异步（vim.system 不等待），查询（get）走同步。
--
-- 为什么不模拟按键（Caps Lock / osascript CGEvent）：实测合成按键到不了
-- 简体拼音的内部中英文模式，且「切模式」慢且不稳；直接选中 ABC / 简体拼音
-- 两个输入源等价于按切换键，但不用按键、不依赖辅助功能权限。

local M = {}

--- 运行 im-select。
---@param args string[]
---@param sync boolean true=等待并返回输出；false=后台异步
---@return string|nil output 仅 sync=true 且成功时有值
local function run(args, sync)
  -- 原版用 expand(g:vim_im_switch_im_select)；这里补回 ~ / $HOME / 环境变量展开，
  -- 否则 executable("~/.local/bin/im-select") 永远返回 0。
  local bin = vim.fn.expand(args[1])
  args[1] = bin
  if vim.fn.executable(bin) ~= 1 then
    vim.notify(
      ("[im-switch] 找不到可执行文件: %s"):format(bin),
      vim.log.levels.ERROR
    )
    return nil
  end

  if sync then
    local out = vim.fn.system(args)
    if type(out) ~= "string" then
      return nil
    end
    -- im-select 输出可能带 NUL 结尾和尾随空白，清理掉
    return (out:gsub("%z", ""):gsub("%s+$", ""))
  end

  -- 异步：切输入源时用，Vim/Neovim 全程不等待
  vim.system(args, { detach = true })
  return nil
end

--- 切到指定 input source id（如 com.apple.keylayout.ABC）。
---@param id string
function M.switch(id)
  local im_select = require("im-switch.config").options.im_select
  run({ im_select, id }, false)
end

--- 返回当前 input source id，失败返回 nil。
---@return string|nil
function M.get()
  local im_select = require("im-switch.config").options.im_select
  return run({ im_select }, true)
end

--- 同步切到指定 input source id（退出 Neovim 时用，确保结束前生效）。
---@param id string
function M.switch_sync(id)
  local im_select = require("im-switch.config").options.im_select
  run({ im_select, id }, true)
end

return M
