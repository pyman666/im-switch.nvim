# im-switch.nvim

[English](./README.md)

![version](https://img.shields.io/badge/version-1.0.0-blue)

> 在 Neovim 里进出插入模式时，自动、非阻塞地切换 Windows / macOS 输入法。
> 按 `Esc` 切到英文，进入插入模式切回中文，退出 Neovim 时恢复中文。

这是 [im-switch.vim](https://github.com/pyman666/im-switch.vim) 的 **Neovim 原生 Lua 版**：
Windows 端不再依赖 Python——改用 **Lua FFI 直接调 `user32`**，在进程内瞬发切换。

## 与 im-switch.vim 的区别

| | im-switch.vim | im-switch.nvim |
| --- | --- | --- |
| 语言 | Vimscript + Python | 纯 Lua |
| Windows 后端 | `python` 子进程 + ctypes | **Lua FFI 直接调 `PostMessageW`** |
| Windows 依赖 | Python 3 | **无**（Neovim 自带 FFI） |
| macOS 后端 | `im-select` CLI | `im-select` CLI（相同） |
| 切换开销 | 脚本启动 ~60ms | FFI 调用 ~0ms |

两者共用同一套设计底线和输入法切换原理，只是把 Python 那层换成了进程内 FFI。

## 为什么更快 / 免依赖

Windows 端切换靠对前台窗口投递 `WM_INPUTLANGCHANGEREQUEST`，`PostMessageW` 本身
瞬发（~0ms）且非阻塞。原版要起一个 Python 子进程去发这条消息（启动 ~60ms）；
本插件用 Neovim 的 Lua FFI **在 Neovim 进程内直接调** `PostMessageW`，
省掉子进程启动开销，也不再需要装 Python。

## 设计底线（两条不可妥协）

1. **按 `Esc` 之后必须是英文输入法**——normal 模式的 `h/j/k/l`、`w`、`f` 等键位不能被中文候选词吃掉。
2. **Neovim 全程不卡顿**——常规切换走非阻塞路径（FFI 瞬发 / `vim.system` 后台），不同步等 IME 响应；唯一例外是退出 Neovim 时 macOS 会同步执行一次 `im-select`，确保输入法在进程结束前切回（Windows 仍是瞬发 FFI 投递）。

## 效果

- 按 `Esc`（离开插入模式）→ 切到英文输入法
- 进入插入模式 → 切回中文输入法
- 按 `/` 或 `?` 进入搜索 → 切到中文，**可直接输入中文搜索词**；回车或 `Esc` 离开 → 切回英文
- 退出 Neovim（`:q`）→ 恢复中文输入法
- 全程不卡、不花屏

## 安装

### 前提

- **Neovim 0.10+**（用了 `vim.uv` / `vim.system`，这两个 API 都是 0.10 起才有）
- **Windows**：无需任何外部依赖（FFI 内置）
- **macOS**：装 [im-select](https://github.com/daipeihust/im-select)：

```sh
# Homebrew
brew tap daipeihust/tap && brew install im-select

# 或直接下载预编译二进制（Intel Mac）
curl -Ls https://raw.githubusercontent.com/daipeihust/im-select/master/macOS/out/intel/im-select \
  -o "$HOME/.local/bin/im-select" && chmod +x "$HOME/.local/bin/im-select"
# Apple Silicon 把上面的 intel 换成 apple
```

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

  -- macOS 下 im-select 的路径（默认 'im-select'，从 PATH 找）
  -- im_select = "~/.local/bin/im-select",  -- ~ / $HOME 会自动展开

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

## 怎么查自己的 locale id（Windows）

本插件就能查——切到你想要判断的输入法后运行 `:IMSwitch get`，消息栏会显示当前
locale id。常见值：`1033` = US Keyboard（英文），`2052` = 微软拼音（简体中文）。

## 工作原理

```
InsertLeave / InsertEnter (Neovim autocmd)
        │
        ▼  常规：非阻塞调度（FFI 瞬发 / vim.system 后台）
   ┌────────────────────────┬──────────────────────────┐
   │ Windows                │ macOS                    │
   │ Lua FFI -> user32      │ im-select <input-source> │
   │ PostMessageW           │ TISSelectInputSource     │
   │ WM_INPUTLANGCHANGEREQUEST│ 切换当前 App 的输入源   │
   └────────────────────────┴──────────────────────────┘
        │
        ▼
   输入法切换完成（Neovim 全程不卡）
```

两个平台的关键点相同：切的是**输入法/输入源本身**，不是 IME 的内部模式。
Windows 用 `WM_INPUTLANGCHANGEREQUEST`，macOS 用 `TISSelectInputSource`；
「切模式」那条路（`IMC_SETCONVERSIONMODE` / 模拟切换键）慢且不稳，所以都不走。

> 退出时的例外：`VimLeavePre` 上 macOS 走同步 `im-select`（`vim.fn.system`），确保进程结束前切回中文；Windows 仍走瞬发 FFI 投递，不等 IME 响应。

## 已知限制

- **`f{char}` / `t{char}` / `r{char}` 这类 normal 模式单字符命令无法直接输入中文**：按 `Esc` 之后输入法必须是英文（设计底线第 1 条），两者冲突。搜中文字符请用 `/`（已自动切中文）；要跳到某个中文字符，可 `yl` 复制后 `/<C-r>"` 搜索。
- 只内置 Windows / macOS；Linux 下插件会**静默禁用**（不注册 `:IMSwitch`、不装 autocmd、也不弹提示），可参考 `lua/im-switch/backend/` 自行接 `fcitx5` / `ibus`（同样的非阻塞思路）
- 切换作用于「当前前台 App」，切到 Neovim 之外时 autocmd 不触发（没焦点就没有 InsertLeave）
- 两个平台都需要两种输入法/输入源都启用（Windows: US Keyboard + 微软拼音；macOS: ABC + 简体拼音）
- 仅支持 Neovim（Vim 8 用户请用 [im-switch.vim](https://github.com/pyman666/im-switch.vim)）

## 更新记录

- **1.0.0**：首个正式版。Neovim 原生 Lua 重写；Windows 用 FFI 直接调 `PostMessageW`（免 Python），macOS 走 `im-select`；`uintptr_t` 参数 fail-fast；修复 `:IMSwitch 1033` 原始 id 的字符串回归
- **1.0.0 补丁（`21cb161`，未升版本号）**：修复 `/` / `?` 搜索切换失效（`CmdlineEnter` 改读 `vim.v.event.cmdtype`）；最低版本改为 Neovim 0.10+ 并加启动守卫；插件加载即安装 autocmd、`setup()` 可重复调用；`os` 禁止被覆盖；macOS 的 `im_select` 支持 `~` / `$HOME` 展开；修正 Linux 提示路径
- 详见 [im-switch.vim](https://github.com/pyman666/im-switch.vim)（Vim 8 通用版，版本线独立）

## License

MIT
