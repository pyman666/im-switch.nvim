-- im-switch.config - 默认配置与校验
-- 所有项都可在 setup({ ... }) 里覆盖；未覆盖的用这里的默认值。

local M = {}

-- 平台探测：Neovim 下 os_name 更可靠，退回 vim.fn.has
local function detect_os()
  local uv = vim.uv or vim.loop
  local ok, name = false, nil
  if uv then
    ok, name = pcall(uv.os_uname)
  end
  if ok and name and name.sysname then
    local s = name.sysname:lower()
    if s:find("windows") or s:find("mingw") or s:find("cygwin") then
      return "windows"
    elseif s:find("darwin") then
      return "mac"
    elseif s:find("linux") then
      return "linux"
    end
  end
  -- 兜底（老版本 Neovim）
  if vim.fn.has("win32") == 1 or vim.fn.has("win64") == 1 then
    return "windows"
  elseif vim.fn.has("macunix") == 1 then
    return "mac"
  end
  return "linux"
end

M.os = detect_os()

-- 各平台默认输入法/输入源标识
-- Windows: locale id（1033 = US Keyboard, 2052 = 微软拼音）——存数字，供 FFI 直接传 uintptr_t
-- macOS:   TIS input source id（字符串，如 com.apple.keylayout.ABC）
-- Linux:   见 backend/linux.lua（fcitx5 / ibus），en/zh 这里给占位
local DEFAULT_IDS = {
  windows = { en = 1033, zh = 2052 },
  mac = {
    en = "com.apple.keylayout.ABC",
    zh = "com.apple.inputmethod.SCIM.ITABC",
  },
  linux = { en = "", zh = "" }, -- 需用户按自己输入法填写
}

--- 处理后的配置
---@class im-switch.Options
---@field os string
---@field en string
---@field zh string
---@field on_enter boolean
---@field on_leave boolean
---@field on_search boolean
---@field on_exit boolean
M.options = {
  os = M.os,
  en = DEFAULT_IDS[M.os].en,
  zh = DEFAULT_IDS[M.os].zh,
  on_enter = true,
  on_leave = true,
  on_search = true,
  on_exit = true,
}

--- 用用户配置覆盖默认值（只接受已知键，避免拼错静默失效）
---@param opts table|nil
---@return im-switch.Options
function M.setup(opts)
  opts = opts or {}
  for k, v in pairs(opts) do
    if k == "os" then
      -- os 决定默认 en/zh 的取值和后端选择，不允许 setup 覆盖，
      -- 否则会出现 os=mac 但 en/zh 还是 Windows 数字 locale id 的错位。
      vim.notify("[im-switch] os 由运行时探测，不能通过 setup 覆盖", vim.log.levels.WARN)
    elseif k == "im_select" then
      -- 1.1.0 起 macOS 改走内置 FFI，不再需要 im-select。
      -- 保留这一支只为让老配置不报「未知配置项」，值直接忽略。
      vim.notify(
        "[im-switch] im_select 已废弃（macOS 改用内置 FFI），该配置被忽略",
        vim.log.levels.WARN
      )
    elseif M.options[k] ~= nil then
      M.options[k] = v
    else
      vim.notify(
        ("[im-switch] 未知配置项: %s"):format(k),
        vim.log.levels.WARN
      )
    end
  end
  return M.options
end

--- en/zh 别名展开成实际输入法标识；其他值原样透传
--- Windows 返回数字 locale id（供 FFI uintptr_t 直接用），mac 返回字符串 input source id
---@param target string
---@return string|number
function M.resolve(target)
  local t = target:lower()
  local id
  if t == "en" then
    id = M.options.en
  elseif t == "zh" then
    id = M.options.zh
  else
    return target
  end
  -- Windows 的 locale id 必须是数字：用户可能写成字符串 "1033"（默认或 setup 覆盖），
  -- 而 windows 后端用 uintptr_t 参数，传字符串会被 FFI 立即报类型错。
  -- 这里统一 tonumber；mac 的 input source id 是非数字字符串，tonumber 返回 nil，原样保留。
  if M.options.os == "windows" then
    return tonumber(id) or id
  end
  return id
end

return M
