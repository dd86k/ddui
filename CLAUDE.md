# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

ddui is a BetterC-compatible Immediate Mode UI library written in D, ported from [rxi/microui](https://github.com/rxi/microui). The library generates drawing commands (text, shapes, icons) but does no rendering itself — rendering must be implemented by the application.

## Build Commands

Important: Currently, dmd 2.112 has issues compiling BetterC code. Switch to `gdc` or `ldc2` for testing.

**Library** (source library, no binary output):
```
dub
```

**Unittests** (in `source/ddui.d`, use a fake font):
```
dub test --compiler=ldc2
```

All demos require SDL2 dynamic libraries to be installed.

**Demo application** (multi-window):
```
dub build ddui:demo                          # default (GL 1.1)
dub build ddui:demo --config=gl11            # OpenGL 1.1
dub build ddui:demo --config=gl33            # OpenGL 3.3
```

**Demo application** (full-window):
```
dub build ddui:demo_app                          # default (GL 1.1)
dub build ddui:demo_app --config=gl11            # OpenGL 1.1
dub build ddui:demo_app --config=gl33            # OpenGL 3.3
dub build ddui:demo_app --config=software        # SDL software renderer
```

**Skeleton** (minimal starting point, OpenGL ES 2.0):
```
dub build ddui:skeleton
```

Unittests cover the core logic. The demos remain the functional test for rendering and input.

## Architecture

**Single-file core**: The entire UI library is `source/ddui.d` (~3300 lines). It uses `extern(C)` linkage, BetterC mode (no D runtime), and fixed-size stack-based buffers. The only allocation is the optional `mu_create`/`mu_destroy` pair (malloc), `mu_init` works on caller-owned memory.

**Key concepts**:
- `mu_Context` — central state: command stack, text pool, container/layout stacks, input state, focus/hover tracking, styling
- **Command stack** — UI building produces a flat list of drawing commands (JUMP, CLIP, RECT, TEXT, ICON) using array indices rather than pointers
- **Text pool** — TEXT command strings live in `mu_Context.text_stack`, commands hold a byte offset (`str_index`). Renderers resolve it with `mu_command_text`
- **Pool-based containers** — windows/panels stored in fixed-size pools with ID-based lookup (FNV-1a hash)
- **Layout** — row-based with configurable column widths, supports relative/absolute positioning
- **Menus** — menubar, menus and submenus drawn as autosized `"!menu"` windows (`mu_begin_menubar`, `mu_begin_menu`, `mu_begin_submenu`)
- **Frame skipping** — opt-in `mu_frame_dirty`/`mu_invalidate` let the app skip redraws when the command list is unchanged

**Naming conventions**: Public API uses `mu_` prefix (microui legacy). Renderer functions in demo use `r_` prefix.

## Demo Structure

```
demo/source/                — multi-window demo
├── main.d                  — SDL2/OpenGL init, input routing, render loop
├── stopwatch.d             — Cross-platform timing (Windows/POSIX)
└── renderer/sdl2/
    ├── gl11.d              — OpenGL 1.1 backend (primary)
    └── gl33.d              — OpenGL 3.3 backend (has known issues with glGenVertexArrays)

demo_app/source/            — full-window demo, same layout as demo plus:
└── renderer/sdl2/
    └── software.d          — SDL software renderer backend

skeleton/source/            — minimal template
├── main.d
└── renderer/sdl2/gles2.d   — OpenGL ES 2.0 backend
```

Demo dependencies: bindbc-opengl, bindbc-sdl, bindbc-loader (all dynamic configuration, pinned to exact versions).
