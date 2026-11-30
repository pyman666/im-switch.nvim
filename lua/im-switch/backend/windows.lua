-- im-switch.backend.windows - 通过 user32 的 FFI 直接切输入法（无需 Python）
--
-- 原理：对前台窗口投递 WM_INPUTLANGCHANGEREQUEST 异步切换输入法。
-- PostMessageW 本身瞬发（~0ms）且非阻塞，所以可以直接在主线程调用，
-- 不需要像 Python 版那样起子进程（省掉 ~60ms 启动开销和 Python 依赖）。
--
-- wParam/lParam 声明成 uintptr_t（Windows 官方 UINT_PTR/LPARAM 即此类型）：
-- 整数型让 FFI 在传字符串时立即报类型错，而不是静默当地址——
-- 从根上杜绝 cast(void*, "1033") 被当内存地址的那类 bug。
--
-- 为什么不切「微软拼音的中英文模式」(IMC_SETCONVERSIONMODE)？
-- 那条路走 SendMessage，微软拼音响应慢且不稳（0.2~10 秒）；
-- 直接切「输入法」本身则快得多。

local ffi = require("ffi")

ffi.cdef([[
  void* GetForegroundWindow(void);
  int GetWindowThreadProcessId(void* hWnd, uint32_t* lpdwProcessId);
  void* GetKeyboardLayout(uint32_t idThread);
  int PostMessageW(void* hWnd, unsigned int Msg, uintptr_t wParam, uintptr_t lParam);
]])

local user32 = ffi.load("user32")

local WM_INPUTLANGCHANGEREQUEST = 0x0050

local M = {}

--- 切到指定 locale id。返回 true 表示请求已投递（不对 IME 响应做等待）。
---@param lang_id number|string locale id，如 1033 / 2052
---@return boolean
function M.switch(lang_id)
  -- 边界转换：:IMSwitch 1033 的 opts.args 永远是字符串，原始 id 绕过 config 层
  -- 的 resolve()，会以字符串到达这里。uintptr_t 参数遇到字符串会 fail-fast 报错，
  -- 所以先把「字符串数字」转成真数字。真非法值（如 "abc"）tonumber 得 nil，
  -- 仍会被 FFI 拦下（fail-fast 不变）。
  lang_id = tonumber(lang_id)
  if not lang_id then
    return false
  end
  local hwnd = user32.GetForegroundWindow()
  if hwnd == nil then
    return false
  end
  -- uintptr_t 参数直接传整数，无需 cast；传字符串会被 FFI 立即报类型错
  user32.PostMessageW(hwnd, WM_INPUTLANGCHANGEREQUEST, 0, lang_id)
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
