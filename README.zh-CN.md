# im-switch.nvim

[English](./README.md)

![version](https://img.shields.io/badge/version-1.1.0-blue)

> 在 Neovim 里进出插入模式时，自动、非阻塞地切换 Windows / macOS 输入法。
> 按 `Esc` 切到英文，进入插入模式切回中文，退出 Neovim 时恢复中文。

这是 [im-switch.vim](https://github.com/pyman666/im-switch.vim) 的 **Neovim 原生 Lua 版**：
既不依赖 Python 也不再依赖 `im-select`——Windows 和 macOS 都改用 **Lua FFI 在进程内直接切换**。

## 与 im-switch.vim 的区别

| | im-switch.vim | im-switch.nvim |
| --- | --- | --- |
| 语言 | Vimscript + Python | 纯 Lua |
| Windows 后端 | `python` 子进程 + ctypes | **Lua FFI 直接调 `PostMessageW`** |
| Windows 依赖 | Python 3 | **无**（Neovim 自带 FFI） |
| macOS 后端 | `im-select` CLI | **Lua FFI 直接调 `TISSelectInputSource`** |
| macOS 依赖 | `im-select` 二进制 | **无** |
| 切换开销 | 脚本启动 ~60ms，且每次切换再 spawn 一次 | 进程内 FFI 调用 ~0ms |

两者共用同一套设计底线和输入法切换原理，只是把子进程那层（Windows 的 Python、macOS 的
`im-select`）换成了进程内 FFI。

## 为什么更快 / 免依赖

Windows 端切换靠对前台窗口投递 `WM_INPUTLANGCHANGEREQUEST`，`PostMessageW` 本身
瞬发（~0ms）且非阻塞；原版要起一个 Python 子进程去发这条消息（启动 ~60ms）。
macOS 端调用 `TISSelectInputSource`——`im-select` 内部做的就是这件事，但原版每次切换都要
spawn 一个 `im-select` 二进制再等它退出。本插件把两个平台都改成 **Neovim 自带的 Lua FFI
在进程内直接调用**，省掉子进程开销，也不再需要装 Python 或 `im-select`。

## 设计底线（两条不可妥协）

1. **按 `Esc` 之后必须是英文输入法**——normal 模式的 `h/j/k/l`、`w`、`f` 等键位不能被中文候选词吃掉。
2. **Neovim 全程不卡顿**——所有切换都是进程内非阻塞 FFI 调用（Windows `PostMessageW`，
   macOS `TISSelectInputSource`），不起子进程、不同步等 IME 响应。

## 效果

- 按 `Esc`（离开插入模式）→ 切到英文输入法
- 进入插入模式 → 切回中文输入法
- 按 `/` 或 `?` 进入搜索 → 切到中文，**可直接输入中文搜索词**；回车或 `Esc` 离开 → 切回英文
- 退出 Neovim（`:q`）→ 恢复中文输入法
- 全程不卡、不花屏

## 安装

### 前提

- **Neovim 0.10+**（用了 `vim.uv`）
- **Windows**：无需任何外部依赖（FFI 内置）
- **macOS**：同样无需外部依赖——TIS API 直接走 FFI，**不用再装 `im-select`**

### lazy.nvim（推荐）

```lua
{
  "pyman666/im-switch.nvim",
  config = function()
    require("im-switch").setup({})
  end,
}
```

默认配置（Windows: US Keyboard + 微软拼音；macOS: ABC + 简体拼音）通常不用改。
插件加载时会自动安装 autocmd，不必显式 `setup()`；需要覆盖配置时才调用它，重复调用是幂等的。

### packer.nvim

```lua
use {
  "pyman666/im-switch.nvim",
  config = function() require("im-switch").setup({}) end,
}
```

## 配置

默认行为通常不用改。需要调整时在 `setup` 里覆盖（**只接受已知键**，拼错会告警）：

```lua
require("im-switch").setup({
  -- 英文 / 中文输入法标识。可用 en/zh 别名，也可直接写平台标识
  -- Windows（locale id）:
  en = "1033",   -- US Keyboard
  zh = "2052",   -- 微软拼音
  -- macOS（input source id）:
  -- en = "com.apple.keylayout.ABC",
  -- zh = "com.apple.inputmethod.SCIM.ITABC",

  -- `im_select` 自 1.1.0 起废弃（macOS 改用内置 FFI）。
  -- 保留该键只为让老配置不报「未知配置项」，值会被忽略。

  -- 是否自动切换（默认都开）
  on_enter  = true,  -- 进入插入模式 -> 中文
  on_leave  = true,  -- 离开插入模式 -> 英文
  on_search = true,  -- / 和 ? 搜索时 -> 中文，离开 -> 英文
  on_exit   = true,  -- 退出 Neovim -> 中文（恢复，避免留在英文）
})
```

如果主要写英文代码、不想进插入模式自动切中文：

```lua
require("im-switch").setup({ on_enter = false })
```

## 手动命令

```vim
:IMSwitch en    " 切英文
:IMSwitch zh    " 切中文
:IMSwitch 1033  " Windows: 用 locale id
:IMSwitch com.apple.keylayout.ABC  " macOS: 用 input source id
:IMSwitch get   " 查询当前输入法并显示在消息栏
:IMSwitch version " 查看插件版本
```

## 怎么查输入法标识

本插件就能查——切到你想要判断的输入法后运行 `:IMSwitch get`，消息栏会显示当前标识。
常见值：Windows 上 `1033` = US Keyboard（英文）、`2052` = 微软拼音（简体中文）；macOS 上
`com.apple.keylayout.ABC` / `com.apple.inputmethod.SCIM.ITABC`。

## 工作原理

```
InsertLeave / InsertEnter (Neovim autocmd)
        │
        ▼  非阻塞：进程内 FFI 调用
   ┌──────────────────────────┬────────────────────────────────────────┐
   │ Windows                  │ macOS                                  │
   │ Lua FFI -> user32        │ Lua FFI -> Carbon/HIToolbox            │
   │ PostMessageW             │ TISSelectInputSource                   │
   │ WM_INPUTLANGCHANGEREQUEST│ select the current App's input source  │
   └──────────────────────────┴────────────────────────────────────────┘
        │
        ▼
   输入法切换完成（Neovim 全程不卡）
```

两个平台的关键点相同：切的是**输入法/输入源本身**，不是 IME 的内部模式。
Windows 用 `WM_INPUTLANGCHANGEREQUEST`，macOS 用 `TISSelectInputSource`；
「切模式」那条路（`IMC_SETCONVERSIONMODE` / 模拟切换键）慢且不稳，所以都不走。

> macOS 上的做法：枚举「已启用」的输入源，用 `kTISPropertyInputSourceID` 匹配你的 `en`/`zh`
> 标识后选中它——和 `im-select` 内部是同一套 API，只是直接在 Neovim 进程里调用。
> 如果标识对应的输入源没启用，切换不会生效；可用 `:IMSwitch get` 看当前选中的是什么。

## 已知限制

- **`f{char}` / `t{char}` / `r{char}` 这类 normal 模式单字符命令无法直接输入中文**：按 `Esc` 之后输入法必须是英文（设计底线第 1 条），两者冲突。搜中文字符请用 `/`（已自动切中文）；要跳到某个中文字符，可 `yl` 复制后 `/<C-r>"` 搜索。
- 只内置 Windows / macOS；Linux 下插件会**静默禁用**（不注册 `:IMSwitch`、不装 autocmd、也不弹提示），可参考 `lua/im-switch/backend/` 自行接 `fcitx5` / `ibus`（同样的非阻塞思路）
- 切换作用于「当前前台 App」，切到 Neovim 之外时 autocmd 不触发（没焦点就没有 InsertLeave）
- 两个平台都需要两种输入法/输入源都启用（Windows: US Keyboard + 微软拼音；macOS: ABC + 简体拼音）
- 仅支持 Neovim（Vim 8 用户请用 [im-switch.vim](https://github.com/pyman666/im-switch.vim)）

## 更新记录

- **1.1.0**：macOS 后端改用 FFI（Carbon/HIToolbox `TISSelectInputSource`），不再需要
  `im-select`——两个平台都零外部依赖。后端改为懒加载，框架加载失败时只告警一次并优雅降级；
  `:IMSwitch <id>` 找不到标识时会提示；`im_select` 配置项废弃并被忽略（保留键名只为兼容老配置）；
  `:IMSwitch get` 在 macOS 上也可用。
- **1.0.0**：首个正式版。Neovim 原生 Lua 重写；Windows 用 FFI 直接调 `PostMessageW`（免 Python），macOS 走 `im-select`；`uintptr_t` 参数 fail-fast；修复 `:IMSwitch 1033` 原始 id 的字符串回归
- **1.0.0 补丁（`21cb161`，未升版本号）**：修复 `/` / `?` 搜索切换失效（`CmdlineEnter` 改读 `vim.v.event.cmdtype`）；最低版本改为 Neovim 0.10+ 并加启动守卫；插件加载即安装 autocmd、`setup()` 可重复调用；`os` 禁止被覆盖；macOS 的 `im_select` 支持 `~` / `$HOME` 展开；修正 Linux 提示路径
- 详见 [im-switch.vim](https://github.com/pyman666/im-switch.vim)（Vim 8 通用版，版本线独立）

## License

MIT
