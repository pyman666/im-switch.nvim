-- plugin/im-switch.lua - 插件入口
-- 默认安装 autocmd 并定义 :IMSwitch 命令；仅 Windows / macOS 启用。
-- 用户之后调用 require("im-switch").setup{...} 只会合并配置并 clear 重建
-- autocmd（见 setup_autocmds 的 clear=true），所以重复调用是幂等的。

-- 0.8/0.9 下 vim.uv 是 nil，pcall(vim.uv.os_uname) 会在 pcall 外就报错；
-- 这里先挡一道，给出可读提示而不是启动时的 E5113。
if vim.fn.has("nvim-0.10") ~= 1 then
  vim.notify("[im-switch] 需要 Neovim 0.10+（vim.system / vim.uv）", vim.log.levels.ERROR)
  return
end

local im_switch = require("im-switch")
local os_name = require("im-switch.config").options.os

if os_name == "windows" or os_name == "mac" then
  -- 和 Vim 版一致：加载即生效，不必显式 setup；setup 仅用于覆盖默认配置。
  im_switch.setup()

  vim.api.nvim_create_user_command("IMSwitch", function(opts)
    im_switch.command(opts.args)
  end, {
    nargs = 1,
    complete = function()
      return im_switch.complete()
    end,
    desc = "切换输入法 (en/zh/get 或平台输入法标识)",
  })
end
