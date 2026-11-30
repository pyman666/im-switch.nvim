-- im-switch.backend.windows - 通过 user32 的 FFI 直接切输入法（无需 Python）
--
-- 原理：对前台窗口投递 WM_INPUTLANGCHANGEREQUEST 异步切换输入法。
-- PostMessageW 本身瞬发（~0ms）且非阻塞，所以可以直接在主线程调用，
-- 不需要像 Python 版那样起子进程（省掉 ~60ms 启动开销和 Python 依赖）。
--
-- 为什么不切「微软拼音的中英文模式」(IMC_SETCONVERSIONMODE)？
-- 那条路走 SendMessage，微软拼音响应慢且不稳（0.2~10 秒）；
-- 直接切「输入法」本身则快得多。

local ffi = require("ffi")

ffi.cdef([[
  void* GetForegroundWindow(void);
  int GetWindowThreadProcessId(void* hWnd, uint32_t* lpdwProcessId);
  void* GetKeyboardLayout(uint32_t idThread);
  int PostMessageW(void* hWnd, unsigned int Msg, void* wParam, void* lParam);
]])

local user32 = ffi.load("user32")

local WM_INPUTLANGCHANGEREQUEST = 0x0050

local M = {}

--- 切到指定 locale id。返回 true 表示请求已投递（不对 IME 响应做等待）。
---@param lang_id number|string locale id，如 1033 / 2052（可传字符串，内部转数字）
---@return boolean
function M.switch(lang_id)
  local hwnd = user32.GetForegroundWindow()
  if hwnd == nil then
    return false
  end
  -- 关键：ffi.cast("void*", x) 的 x 必须是数字，若传字符串会被当成「内存地址」
  -- 而非 locale id（实测 cast("void*", "1033") 得到的是字符串的地址
  -- 0x023f412a32c0，不是 1033），导致切换投递垃圾值、无效。
  -- config 可能传字符串（如 "1033"），这里统一转成数字。
  lang_id = tonumber(lang_id)
  if lang_id == nil then
    return false
  end
  -- Windows 消息的 wParam/lParam 按指针宽度传，用 cast 避免截断
  user32.PostMessageW(
    hwnd,
    WM_INPUTLANGCHANGEREQUEST,
    ffi.cast("void*", 0),
    ffi.cast("void*", lang_id)
  )
  return true
end

--- 返回前台窗口当前输入法的 locale id（低 16 位），失败返回 nil。
---@return number|nil
function M.get()
  local hwnd = user32.GetForegroundWindow()
  if hwnd == nil then
    return nil
  end
  local tid = user32.GetWindowThreadProcessId(hwnd, nil)
  local layout = user32.GetKeyboardLayout(tid)
  -- void* 转 number：先 cast 成 int64_t 再取值，避免指针截断
  local n = tonumber(ffi.cast("int64_t", layout))
  if n == nil then
    return nil
  end
  return n % 0x10000 -- 取低 16 位
end

return M
