-- plugin/im-switch.lua - 插件入口
-- 定义 :IMSwitch 命令；仅 Windows / macOS 注册（其他平台提示后忽略）。

local os_name ---@type string
local ok, uname = pcall(vim.uv.os_uname)
if ok and uname and uname.sysname then
  local s = uname.sysname:lower()
  if s:find("windows") or s:find("mingw") or s:find("cygwin") then
    os_name = "windows"
  elseif s:find("darwin") then
    os_name = "mac"
  else
    os_name = "linux"
  end
else
  os_name = "unknown"
end

if os_name == "windows" or os_name == "mac" then
  vim.api.nvim_create_user_command("IMSwitch", function(opts)
    require("im-switch").command(opts.args)
  end, {
    nargs = 1,
    complete = function()
      return require("im-switch").complete()
    end,
    desc = "切换输入法 (en/zh/get 或平台输入法标识)",
  })
end
