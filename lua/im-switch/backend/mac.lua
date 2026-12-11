-- im-switch.backend.mac - 通过 Carbon/HIToolbox 的 TIS API 直接切输入源（FFI，无外部依赖）
--
-- 原理：枚举「已启用」的输入源，按 kTISPropertyInputSourceID 匹配到目标后调用
-- TISSelectInputSource 选中它。全程在 Neovim 进程内完成，不再需要 im-select
-- 子进程（原方案每次切换都要 spawn 一个二进制再解析输出）。
--
-- 为什么不模拟按键（Caps Lock / osascript CGEvent）：实测合成按键到不了
-- 简体拼音的内部中英文模式，且「切模式」慢且不稳；直接选中 ABC / 简体拼音
-- 两个输入源等价于按切换键，但不用按键、不依赖辅助功能权限。
--
-- 这些全是同步 C 调用（微秒级，和 im-select 内部做的是同一件事），
-- 在进程内直接执行，不 spawn、不阻塞、不等 IME。

local ffi = require("ffi")

ffi.cdef([[
  typedef unsigned char Boolean;
  typedef long CFIndex;
  typedef unsigned int CFStringEncoding;
  typedef struct __CFString *CFStringRef;
  typedef struct __CFArray *CFArrayRef;
  typedef struct __CFDictionary *CFDictionaryRef;
  typedef struct __TISInputSource *TISInputSourceRef;

  void *dlopen(const char *path, int mode);
  void *dlsym(void *handle, const char *symbol);

  CFIndex CFArrayGetCount(CFArrayRef theArray);
  const void *CFArrayGetValueAtIndex(CFArrayRef theArray, CFIndex idx);
  Boolean CFStringGetCString(CFStringRef s, char *buffer, CFIndex bufferSize, CFStringEncoding encoding);
  Boolean CFBooleanGetValue(const void *b);
  void CFRelease(const void *cf);

  CFArrayRef TISCreateInputSourceList(CFDictionaryRef properties, Boolean includeAllInstalled);
  TISInputSourceRef TISCopyCurrentKeyboardInputSource(void);
  void *TISGetInputSourceProperty(TISInputSourceRef inputSource, CFStringRef propertyKey);
  int32_t TISSelectInputSource(TISInputSourceRef inputSource);
]])

local CF_UTF8 = 0x08000100 -- kCFStringEncodingUTF8
local RTLD_NOW = 2
local ID_BUF = 512 -- 输入源 id 很短，512 足够

local CF_PATH = "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"
local HITOOLBOX_PATH =
  "/System/Library/Frameworks/Carbon.framework/Versions/A/Frameworks/HIToolbox.framework/HIToolbox"

---@class im-switch.MacCtx
---@field CF table
---@field TIS table
---@field id_key CFStringRef
---@field sel_key CFStringRef

local ctx ---@type im-switch.MacCtx|nil
local failed = false

local M = {}

--- 取框架导出的全局变量（本质是 CFStringRef），解引用一次拿到 CFStringRef。
--- kTISProperty* 是数据符号不是函数，LuaJIT 的 ffi.C 不能可靠绑定 dlopen 出来的库变量，
--- 只能 dlopen + dlsym 手动取地址。
---@param handle table
---@param name string
---@return CFStringRef|nil
local function cf_global(handle, name)
  local sym = ffi.C.dlsym(handle, name)
  if sym == nil then
    return nil
  end
  return ffi.cast("CFStringRef*", sym)[0]
end

--- 懒初始化：第一次真正切/查输入法时才加载框架。
--- 失败只告警一次，之后静默降级（不影响 Neovim 正常编辑）。
---@return im-switch.MacCtx|nil
local function init()
  if ctx ~= nil or failed then
    return ctx
  end
  local ok, res = pcall(function()
    local CF = ffi.load(CF_PATH)
    local TIS = ffi.load(HITOOLBOX_PATH)
    local handle = ffi.C.dlopen(HITOOLBOX_PATH, RTLD_NOW)
    if handle == nil then
      error("dlopen HIToolbox 失败")
    end
    local id_key = cf_global(handle, "kTISPropertyInputSourceID")
    local sel_key = cf_global(handle, "kTISPropertyInputSourceIsSelected")
    if id_key == nil or sel_key == nil then
      error("找不到 kTISPropertyInputSource* 常量")
    end
    return { CF = CF, TIS = TIS, id_key = id_key, sel_key = sel_key }
  end)
  if not ok then
    failed = true
    vim.notify(
      ("[im-switch] macOS 后端初始化失败（Carbon/CoreFoundation FFI）: %s"):format(
        tostring(res)
      ),
      vim.log.levels.ERROR
    )
    return nil
  end
  ctx = res
  return ctx
end

--- 遍历「已启用」的输入源。fn(src, id) 返回 true 时提前结束。
--- id 为 nil 表示该源取不到可读 id。
--- 输入源的引用由数组持有，所以回调（含 TISSelectInputSource）必须在 CFRelease 之前调用。
---@param c im-switch.MacCtx
---@param fn fun(src: TISInputSourceRef, id: string|nil): boolean
---@return boolean hit
local function each_source(c, fn)
  local arr = c.TIS.TISCreateInputSourceList(nil, false)
  if arr == nil then
    return false
  end
  local buf = ffi.new("char[512]")
  local hit = false
  local n = tonumber(c.CF.CFArrayGetCount(arr)) or 0
  for i = 0, n - 1 do
    local src = ffi.cast("TISInputSourceRef", c.CF.CFArrayGetValueAtIndex(arr, i))
    if src ~= nil then
      local id
      local id_ref = ffi.cast(
        "CFStringRef",
        c.TIS.TISGetInputSourceProperty(src, c.id_key)
      )
      if id_ref ~= nil and c.CF.CFStringGetCString(id_ref, buf, ID_BUF, CF_UTF8) ~= 0 then
        id = ffi.string(buf)
      end
      if fn(src, id) then
        hit = true
        break
      end
    end
  end
  c.CF.CFRelease(arr)
  return hit
end

--- 切到指定 input source id（如 com.apple.keylayout.ABC）。
---@param id string
---@return boolean 找到并选中返回 true
function M.switch(id)
  local c = init()
  if c == nil then
    return false
  end
  return each_source(c, function(src, sid)
    if sid ~= id then
      return false
    end
    return c.TIS.TISSelectInputSource(src) == 0 -- 0 = noErr
  end)
end

-- 同步切：TISSelectInputSource 本身就是同步 C 调用（不依赖子进程），直接复用。
M.switch_sync = M.switch

--- 返回当前 input source id，失败返回 nil。
---@return string|nil
function M.get()
  local c = init()
  if c == nil then
    return nil
  end

  -- 优先看 kTISPropertyInputSourceIsSelected（与 im-select 的 get 行为一致）
  local current
  each_source(c, function(src, sid)
    local sel = c.TIS.TISGetInputSourceProperty(src, c.sel_key)
    if sel ~= nil and c.CF.CFBooleanGetValue(sel) ~= 0 then
      current = sid
      return true
    end
    return false
  end)
  if current ~= nil then
    return current
  end

  -- 兜底：当前键盘输入源
  local src = c.TIS.TISCopyCurrentKeyboardInputSource()
  if src == nil then
    return nil
  end
  local buf = ffi.new("char[512]")
  local id_ref = ffi.cast("CFStringRef", c.TIS.TISGetInputSourceProperty(src, c.id_key))
  local id
  if id_ref ~= nil and c.CF.CFStringGetCString(id_ref, buf, ID_BUF, CF_UTF8) ~= 0 then
    id = ffi.string(buf)
  end
  c.CF.CFRelease(src)
  return id
end

return M
