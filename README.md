# im-switch.nvim

[中文说明](./README.zh-CN.md)

![version](https://img.shields.io/badge/version-1.0.0-blue)

> Automatically and non-blockingly switch the Windows / macOS input method as you enter and leave
> Insert mode in Neovim. `Esc` switches to English; entering Insert mode switches back to your CJK
> input method; the original input method is restored when Neovim exits.

A **native Neovim Lua port** of [im-switch.vim](https://github.com/pyman666/im-switch.vim).
On Windows it no longer depends on Python — it calls `user32` directly through **Lua FFI**, switching
in-process with effectively zero latency.

## How it differs from im-switch.vim

| | im-switch.vim | im-switch.nvim |
| --- | --- | --- |
| Language | Vimscript + Python | Pure Lua |
| Windows backend | `python` subprocess + ctypes | **Lua FFI calls `PostMessageW` directly** |
| Windows dependency | Python 3 | **None** (Neovim ships FFI) |
| macOS backend | `im-select` CLI | `im-select` CLI (same) |
| Switch overhead | ~60ms script startup | ~0ms FFI call |

Both share the same design baseline and input-method switching principle; only the Python layer is
replaced with in-process FFI.

## Why it's faster / dependency-free

On Windows the switch posts `WM_INPUTLANGCHANGEREQUEST` to the foreground window. `PostMessageW` is
itself instantaneous (~0ms) and non-blocking. The original spawns a Python subprocess to send that
message (~60ms startup); this plugin uses Neovim's Lua FFI to **call `PostMessageW` in-process**,
removing the subprocess overhead and the Python requirement.

## Design baseline (two non-negotiables)

1. **After `Esc` the input method must be English** — normal-mode keys like `h/j/k/l`, `w`, `f` must
   not be swallowed by CJK candidate windows.
2. **Neovim never stalls** — regular switches take the non-blocking path (instant FFI / background
   `vim.system`), never synchronously waiting on the IME. The one exception is on exit: macOS runs a
   single synchronous `im-select` so the input method is switched back before the process ends
   (Windows still uses the instantaneous FFI post).

## Behavior

- Press `Esc` (leave Insert mode) → switch to the English input method
- Enter Insert mode → switch back to the CJK input method
- Press `/` or `?` to search → switch to CJK, **type CJK search terms directly**; `Enter`/`Esc` → back to English
- Quit Neovim (`:q`) → restore the CJK input method
- No lag, no flicker throughout

## Installation

### Prerequisites

- **Neovim 0.10+** (uses `vim.uv` / `vim.system`, both available since 0.10)
- **Windows**: no external dependencies (FFI is built in)
- **macOS**: install [im-select](https://github.com/daipeihust/im-select):

```sh
# Homebrew
brew tap daipeihust/tap && brew install im-select

# Or download a prebuilt binary (Intel Mac)
curl -Ls https://raw.githubusercontent.com/daipeihust/im-select/master/macOS/out/intel/im-select \
  -o "$HOME/.local/bin/im-select" && chmod +x "$HOME/.local/bin/im-select"
# On Apple Silicon replace intel above with apple
```

### lazy.nvim (recommended)

```lua
{
  "pyman666/im-switch.nvim",
  config = function()
    require("im-switch").setup({})
  end,
}
```

The defaults (Windows: US Keyboard + Microsoft Pinyin; macOS: ABC + Simplified Pinyin) usually need no
changes. The plugin installs its autocmds on load, so an explicit `setup()` isn't required; call it
only to override options. Repeated calls are idempotent.

### packer.nvim

```lua
use {
  "pyman666/im-switch.nvim",
  config = function() require("im-switch").setup({}) end,
}
```

## Configuration

The defaults usually need no changes. Override in `setup` when needed (**only known keys are
accepted**; a typo triggers a warning):

```lua
require("im-switch").setup({
  -- English / CJK input method identifiers. Use the en/zh aliases or platform ids directly.
  -- Windows (locale id):
  en = "1033",   -- US Keyboard
  zh = "2052",   -- Microsoft Pinyin
  -- macOS (input source id):
  -- en = "com.apple.keylayout.ABC",
  -- zh = "com.apple.inputmethod.SCIM.ITABC",

  -- Path to im-select on macOS (default 'im-select', resolved from PATH)
  -- im_select = "~/.local/bin/im-select",  -- ~ / $HOME are expanded

  -- Whether to auto-switch (all on by default)
  on_enter  = true,  -- entering Insert mode -> CJK
  on_leave  = true,  -- leaving Insert mode -> English
  on_search = true,  -- / and ? search -> CJK, leave -> English
  on_exit   = true,  -- quitting Neovim -> CJK (restore, avoid staying on English)
})
```

If you mostly write English code and don't want Insert mode to auto-switch to CJK:

```lua
require("im-switch").setup({ on_enter = false })
```

## Manual commands

```vim
:IMSwitch en    " switch to English
:IMSwitch zh    " switch to CJK
:IMSwitch 1033  " Windows: use a locale id
:IMSwitch com.apple.keylayout.ABC  " macOS: use an input source id
:IMSwitch get   " query the current input method and show it in the message area
:IMSwitch version " show the plugin version
```

## Finding your locale id (Windows)

The plugin can do this for you — switch to the input method you want to identify and run
`:IMSwitch get`; the message area shows the current locale id. Common values: `1033` = US Keyboard
(English), `2052` = Microsoft Pinyin (Simplified Chinese).

## How it works

```
InsertLeave / InsertEnter (Neovim autocmd)
        │
        ▼  Regular: non-blocking dispatch (instant FFI / background vim.system)
   ┌────────────────────────┬──────────────────────────┐
   │ Windows                │ macOS                    │
   │ Lua FFI -> user32      │ im-select <input-source> │
   │ PostMessageW           │ TISSelectInputSource     │
   │ WM_INPUTLANGCHANGEREQUEST│ switch the current App's input source │
   └────────────────────────┴──────────────────────────┘
        │
        ▼
   Input method switched (Neovim never blocks)
```

Both platforms share the key point: they switch the **input method / input source itself**, not the
IME's internal mode. Windows uses `WM_INPUTLANGCHANGEREQUEST`, macOS uses `TISSelectInputSource`.
The "switch mode" route (`IMC_SETCONVERSIONMODE` / simulated toggle keys) is slow and unreliable, so
neither uses it.

> The exit exception: on `VimLeavePre` macOS runs a synchronous `im-select` (`vim.fn.system`) to
> switch back to CJK before the process ends; Windows still uses the instantaneous FFI post and does
> not wait for the IME.

## Known limitations

- **Normal-mode single-char commands like `f{char}` / `t{char}` / `r{char}` can't type CJK
  directly**: after `Esc` the input method must be English (design baseline #1), which conflicts.
  To search for a CJK character use `/` (auto-switches to CJK); to jump to one, `yl` to copy it then
  `/<C-r>"` to search.
- Only Windows / macOS are built in. On Linux the plugin **silently disables** itself (no
  `:IMSwitch` command, no autocmds, no prompt); see `lua/im-switch/backend/` to wire up `fcitx5` /
  `ibus` yourself (same non-blocking approach).
- Switching applies to the "current foreground App"; when focus leaves Neovim the autocmds don't fire
  (no focus means no InsertLeave).
- Both platforms need both input methods / sources enabled (Windows: US Keyboard + Microsoft Pinyin;
  macOS: ABC + Simplified Pinyin).
- Neovim only (Vim 8 users should use [im-switch.vim](https://github.com/pyman666/im-switch.vim)).

## Changelog

- **1.0.0**: first stable release. Native Neovim Lua rewrite; Windows calls `PostMessageW` via FFI
  (no Python), macOS uses `im-select`; `uintptr_t` argument fails fast; fixed a string regression
  when `:IMSwitch 1033` is given a raw id.
- **1.0.0 patch** (`21cb161`, version number unchanged): fixed `/` / `?` search switching
  (`CmdlineEnter` now reads `vim.v.event.cmdtype`); minimum version raised to Neovim 0.10+ with a
  startup guard; autocmds install on plugin load and `setup()` is idempotent; `os` can't be
  overwritten; macOS `im_select` supports `~` / `$HOME` expansion; corrected the Linux hint path.
- See [im-switch.vim](https://github.com/pyman666/im-switch.vim) for the universal Vim 8 version
  (independent version line).

## License

MIT
