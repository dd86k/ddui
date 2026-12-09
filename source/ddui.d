/// Immediate-mode UI based on rxi/microui.
/// Authors: dd86k (dd@dax.moe)
/// Copyright: © 2020 rxi, © 2022 dd86k
/// License: BSD-3-Clause
module ddui;

// Original Copyright:
/*
** Copyright (c) 2020 rxi
**
** Permission is hereby granted, free of charge, to any person obtaining a copy
** of this software and associated documentation files (the "Software"), to
** deal in the Software without restriction, including without limitation the
** rights to use, copy, modify, merge, publish, distribute, sublicense, and/or
** sell copies of the Software, and to permit persons to whom the Software is
** furnished to do so, subject to the following conditions:
**
** The above copyright notice and this permission notice shall be included in
** all copies or substantial portions of the Software.
**
** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
** FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
** IN THE SOFTWARE.
*/

import core.stdc.stdio;
import core.stdc.stdlib;
import core.stdc.string;

extern (C):

enum MU_VERSION = "0.1.0";

/// Maximum length (in bytes) of the string carried by a single text command.
/// This affects all labels and text inputs.
enum MU_TEXTSTACK_SIZE = 1024;
/// Total per-frame arena (in bytes) shared by all text command strings.
/// Text commands store an offset into this pool instead of an inline copy,
/// keeping mu_Command small. Sized well above the demo's needs.
enum MU_TEXTPOOL_SIZE = 256 * 1024;
/// Maximum number of commands that the UI can generate.
/// Demo uses around 497 commands.
enum MU_COMMANDLIST_SIZE = 4096;
enum MU_ROOTLIST_SIZE = 32;
enum MU_CONTAINERSTACK_SIZE = 32;
enum MU_CLIPSTACK_SIZE = 32;
enum MU_IDSTACK_SIZE = 32;
enum MU_LAYOUTSTACK_SIZE = 16;
enum MU_FOCUSSTACK_SIZE = 32;
enum MU_CONTAINERPOOL_SIZE = 48;
enum MU_TREENODEPOOL_SIZE = 48;
enum MU_MENUSTACK_SIZE = 8;
enum MU_MAX_WIDTHS = 16;
enum MU_MAX_FMT = 64;
enum const(char)* MU_REAL_FMT = "%.3g";
enum const(char)* MU_SLIDER_FMT = "%.2f";

/// Length of the text input buffer.
enum MU_TEXT_LEN = 32;

/// Pixels added to the font height for the minimum row height.
enum MU_ROW_SLACK = 3;

/// Defines a stack with a maximum number of items that can be inserted.
/// Params: n = Maximum number of stack items allowed.
struct mu_Stack(T, size_t n)
{
    size_t idx;
    T[n] items;
    
    void push(T val)
    {
        assert(idx < n, "idx < n");
        items[idx] = val;
        ++idx;
    }

    void pop()
    {
        assert(idx > 0, "idx > 0");
        --idx;
    }
}

/// Returns minimum item.
auto mu_min(A, B)(A a, B b)
{
    return a < b ? a : b;
}
/// Returns maximum item.
auto mu_max(A, B)(A a, B b)
{
    return a > b ? a : b;
}
/// Returns a clamped value with a given minimum and maximum.
auto mu_clamp(X, A, B)(X x, A a, B b)
{
    return mu_min(b, mu_max(a, x));
}

/// Trims a byte count down to a UTF-8 codepoint boundary.
///
/// Given a length `n` into `text`, returns the largest `n' <= n` such that
/// `text[n']` is not a continuation byte (0x80..0xBF). Copying `text[0 .. n']`
/// therefore never leaves a partial sequence behind.
/// Params:
///   text = UTF-8 buffer.
///   n = Byte count to trim.
/// Returns: Byte count on a codepoint boundary.
size_t mu_utf8_trim(const(char)* text, size_t n)
{
    while (n > 0 && (text[n] & 0xc0) == 0x80)
        --n;
    return n;
}

/// Clamps a length to a capacity, on a UTF-8 codepoint boundary.
///
/// Returns `len` untouched when it already fits, otherwise `cap` trimmed back to
/// a codepoint boundary. Unlike calling mu_utf8_trim directly, this never reads
/// `text[len]`: callers commonly pass an explicit length into a buffer that is
/// neither nul-terminated nor readable past that length.
/// Params:
///   text = UTF-8 buffer.
///   len = Byte count the caller has.
///   cap = Byte count the caller can accept.
/// Returns: Byte count on a codepoint boundary, `<= len` and `<= cap`.
size_t mu_utf8_clamp(const(char)* text, size_t len, size_t cap)
{
    return len <= cap ? len : mu_utf8_trim(text, cap);
}

unittest
{
    // "aé€" = 61 | C3 A9 | E2 82 AC, with no terminator: reading s[6] is invalid
    static immutable char[] s = ['a', '\xC3', '\xA9', '\xE2', '\x82', '\xAC'];
    const(char)* p = s.ptr;

    assert(mu_utf8_clamp(p, 6, 6) == 6); // exact fit, no read past the end
    assert(mu_utf8_clamp(p, 6, 9) == 6); // room to spare
    assert(mu_utf8_clamp(p, 6, 5) == 3); // cut inside '€' -> after 'é'
    assert(mu_utf8_clamp(p, 6, 0) == 0); // no room at all
}

/// Byte offset of the codepoint boundary just before `i`.
size_t mu_utf8_prev(const(char)* s, size_t i)
{
    if (i == 0)
        return 0;
    --i;
    while (i > 0 && (s[i] & 0xc0) == 0x80)
        --i;
    return i;
}

/// Byte offset of the codepoint boundary just after `i` (clamped to `len`).
size_t mu_utf8_next(const(char)* s, size_t i, size_t len)
{
    if (i >= len)
        return len;
    ++i;
    while (i < len && (s[i] & 0xc0) == 0x80)
        ++i;
    return i;
}

/// Byte offset of the word boundary left of `i`: skip whitespace, then the word.
/// Bytes are read unsigned so utf-8 continuation/lead bytes never count as space.
size_t mu_word_prev(const(char)* s, size_t i)
{
    while (i > 0 && cast(ubyte) s[i - 1] <= ' ')
        --i;
    while (i > 0 && cast(ubyte) s[i - 1] > ' ')
        --i;
    return i;
}

/// Byte offset of the word boundary right of `i` (clamped to `len`).
size_t mu_word_next(const(char)* s, size_t i, size_t len)
{
    while (i < len && cast(ubyte) s[i] <= ' ')
        ++i;
    while (i < len && cast(ubyte) s[i] > ' ')
        ++i;
    return i;
}

unittest
{
    // "aé€" = 61 | C3 A9 | E2 82 AC
    static immutable char[] s = ['a', '\xC3', '\xA9', '\xE2', '\x82', '\xAC', '\0'];
    const(char)* p = s.ptr;

    assert(mu_utf8_prev(p, 6) == 3); // before '€'
    assert(mu_utf8_prev(p, 3) == 1); // before 'é'
    assert(mu_utf8_prev(p, 1) == 0); // before 'a'
    assert(mu_utf8_prev(p, 0) == 0); // clamped at start

    assert(mu_utf8_next(p, 0, 6) == 1); // past 'a'
    assert(mu_utf8_next(p, 1, 6) == 3); // past 'é'
    assert(mu_utf8_next(p, 3, 6) == 6); // past '€'
    assert(mu_utf8_next(p, 6, 6) == 6); // clamped at end

    // words: multibyte codepoints must not read as whitespace
    static immutable char[] w = ['a', 'b', ' ', 'c', 'd', '\0'];
    const(char)* q = w.ptr;
    assert(mu_word_prev(q, 5) == 3); // "cd" -> start of word
    assert(mu_word_prev(q, 3) == 0); // over space then "ab"
    assert(mu_word_next(q, 0, 5) == 2); // end of "ab"
    assert(mu_word_next(q, 2, 5) == 5); // over space then "cd"
    assert(mu_word_prev(s.ptr, 6) == 0); // "aé€" is one word
}

unittest
{
    // "aé€" = 61 | C3 A9 | E2 82 AC  (1 + 2 + 3 bytes)
    static immutable char[] s = ['a', '\xC3', '\xA9', '\xE2', '\x82', '\xAC', '\0'];
    const(char)* p = s.ptr;

    // boundaries (lead byte or end) pass through untouched
    assert(mu_utf8_trim(p, 0) == 0); // start
    assert(mu_utf8_trim(p, 1) == 1); // after 'a'
    assert(mu_utf8_trim(p, 3) == 3); // after 'é'
    assert(mu_utf8_trim(p, 6) == 6); // after '€' (the nul terminator)

    // cuts inside a sequence back off to its start
    assert(mu_utf8_trim(p, 2) == 1); // mid 'é' -> after 'a'
    assert(mu_utf8_trim(p, 4) == 3); // 1 byte into '€' -> after 'é'
    assert(mu_utf8_trim(p, 5) == 3); // 2 bytes into '€' -> after 'é'
}

alias mu_Id = uint;
alias mu_Real = float;
alias mu_Font = void*;

enum
{
    MU_CLIP_PART = 1,
    MU_CLIP_ALL
}

enum
{
    MU_COMMAND_JUMP = 1,
    MU_COMMAND_CLIP,
    MU_COMMAND_RECT,
    MU_COMMAND_TEXT,
    MU_COMMAND_ICON,
    MU_COMMAND_MAX
}

enum
{
    MU_COLOR_TEXT,
    MU_COLOR_BORDER,
    MU_COLOR_WINDOWBG,
    MU_COLOR_TITLEBG,
    MU_COLOR_TITLETEXT,
    MU_COLOR_PANELBG,
    MU_COLOR_BUTTON,
    MU_COLOR_BUTTONHOVER,
    MU_COLOR_BUTTONFOCUS,
    MU_COLOR_BASE,
    MU_COLOR_BASEHOVER,
    MU_COLOR_BASEFOCUS,
    MU_COLOR_SCROLLBASE,
    MU_COLOR_SCROLLTHUMB,
    MU_COLOR_SELECTION,
    MU_COLOR_MAX
}

enum
{
    MU_ICON_CLOSE = 1,
    MU_ICON_CHECK,
    MU_ICON_COLLAPSED,
    MU_ICON_EXPANDED,
    MU_ICON_DROPDOWN,
    MU_ICON_MAX
}

enum
{
    MU_RES_ACTIVE = (1 << 0),
    MU_RES_SUBMIT = (1 << 1),
    MU_RES_CHANGE = (1 << 2)
}

enum
{
    MU_OPT_ALIGNCENTER = (1 << 0),
    MU_OPT_ALIGNRIGHT = (1 << 1),
    MU_OPT_NOINTERACT = (1 << 2),
    MU_OPT_NOFRAME = (1 << 3),
    MU_OPT_NORESIZE = (1 << 4),
    MU_OPT_NOSCROLL = (1 << 5),
    MU_OPT_NOCLOSE = (1 << 6),
    MU_OPT_NOTITLE = (1 << 7),
    MU_OPT_HOLDFOCUS = (1 << 8),
    MU_OPT_AUTOSIZE = (1 << 9),
    MU_OPT_POPUP = (1 << 10),
    MU_OPT_CLOSED = (1 << 11),
    MU_OPT_EXPANDED = (1 << 12),
    MU_OPT_TABSTOP = (1 << 13),
    MU_OPT_PASSWORD = (1 << 14),
}

enum
{
    MU_MOUSE_LEFT = (1 << 0),
    MU_MOUSE_RIGHT = (1 << 1),
    MU_MOUSE_MIDDLE = (1 << 2)
}

enum
{
    MU_KEY_SHIFT = (1 << 0),
    MU_KEY_CTRL = (1 << 1),
    MU_KEY_ALT = (1 << 2),
    MU_KEY_BACKSPACE = (1 << 3),
    MU_KEY_RETURN = (1 << 4),
    MU_KEY_TAB = (1 << 5),
    MU_KEY_LEFT = (1 << 6),
    MU_KEY_RIGHT = (1 << 7),
    MU_KEY_HOME = (1 << 8),
    MU_KEY_END = (1 << 9),
    MU_KEY_DELETE = (1 << 10),
    MU_KEY_COPY = (1 << 11),
    MU_KEY_CUT = (1 << 12),
    MU_KEY_PASTE = (1 << 13),
    MU_KEY_SELECTALL = (1 << 14),
}

/// 2D vector point
struct mu_Vec2
{
    int x, y;
}

/// 2D rectangle
struct mu_Rect
{
    int x, y, w, h;
}

/// RGBA color
struct mu_Color
{
    ubyte r, g, b, a;
}

///
struct mu_PoolItem
{
    mu_Id id;
    int last_update;
}

///
struct mu_BaseCommand
{
    int type;
}

/// These are used to skip command items to the next valid one.
struct mu_JumpCommand
{
    mu_BaseCommand base;
    int dst_idx;
}

///
struct mu_ClipCommand
{
    mu_BaseCommand base;
    mu_Rect rect;
}

///
struct mu_RectCommand
{
    mu_BaseCommand base;
    mu_Rect rect;
    mu_Color color;
}

///
struct mu_TextCommand
{
    mu_BaseCommand base;
    mu_Color color;
    mu_Font font;
    mu_Vec2 pos;
    /// Byte offset of the string within `mu_Context.text_stack`.
    /// Resolve to a pointer with `mu_command_text`.
    int str_index;
    /// String length in bytes, excluding the nul terminator.
    int str_len;
}

///
struct mu_IconCommand
{
    mu_BaseCommand base;
    mu_Rect rect;
    int id;
    mu_Color color;
}

///
union mu_Command
{
    int type;
    mu_BaseCommand base;
    mu_JumpCommand jump;
    mu_ClipCommand clip;
    mu_RectCommand rect;
    mu_TextCommand text;
    mu_IconCommand icon;
}
version (D_LP64) static assert(mu_Command.sizeof == 32);

///
struct mu_Layout
{
    mu_Rect body_;
    mu_Rect next;
    mu_Vec2 position;
    mu_Vec2 size;
    mu_Vec2 max;
    int[MU_MAX_WIDTHS] widths;
    int items;
    int item_index;
    int next_row;
    int next_type;
    int indent;
}

///
struct mu_Container
{
    int head_idx, tail_idx;
    mu_Rect rect;
    mu_Rect body_;
    mu_Vec2 content_size;
    mu_Vec2 scroll;
    int zindex;
    int open;
}

///
struct mu_Style
{
    mu_Font font;
    mu_Vec2 size;
    int padding;
    int spacing;
    int indent;
    int title_height;
    int scrollbar_size;
    int thumb_size;
    int menu_width;
    mu_Color[MU_COLOR_MAX] colors;
}

/// Main DDUI context structure.
/// The instance of which will be given to DDUI functions.
struct mu_Context
{
    /// Text width callback.
    int function(mu_Font font, const(char)* str, int len) text_width;
    /// Text height callback.
    int function(mu_Font font) text_height;
    /// Callback for drawing boxes.
    void function(mu_Context* ctx, mu_Rect rect, int colorid) mu_draw_frame;
    /// Clipboard read callback (optional). Returns a nul-terminated string that
    /// stays valid for the duration of the call, or null when unavailable.
    const(char)* function(mu_Context* ctx) get_clipboard;
    /// Clipboard write callback (optional). `str` is a nul-terminated string.
    void function(mu_Context* ctx, const(char)* str) set_clipboard;
    
    //
    // core state
    //
    
    mu_Style* style;
    mu_Id hover;
    mu_Id focus;
    mu_Id last_id;
    mu_Rect last_rect;
    int last_zindex;
    int updated_focus;
    int frame;
    mu_Container* hover_root;
    mu_Container* next_hover_root;
    mu_Container* scroll_target;
    char[MU_MAX_FMT] number_edit_buf;
    mu_Id number_edit;

    /// textbox caret: control the caret is attached to, and its byte offset
    /// into that control's buffer. Persists between frames while focus holds.
    /// `select_anchor` is the other end of the selection; equal to `caret`
    /// when nothing is selected.
    mu_Id caret_id;
    size_t caret;
    size_t select_anchor;

    //
    // menu state
    //

    /// currently open menu chain (controller ids), root first. Persists between frames.
    mu_Id[MU_MENUSTACK_SIZE] menu_stack;
    /// number of open levels in `menu_stack`
    int menu_stack_len;
    /// per-frame: nesting depth while emitting menu content
    int menu_depth;
    /// per-frame: set when a mouse press was consumed by the menu system
    int menu_consumed;
    /// per-frame: menubar horizontal cursor and geometry
    int menubar_x;
    int menubar_y;
    int menubar_h;
    int in_menubar;

    //
    // stacks
    //
    
    mu_Stack!(mu_Command,    MU_COMMANDLIST_SIZE)    command_list;
    mu_Stack!(char,          MU_TEXTPOOL_SIZE)       text_stack;
    mu_Stack!(mu_Container*, MU_ROOTLIST_SIZE)       root_list;
    mu_Stack!(mu_Container*, MU_CONTAINERSTACK_SIZE) container_stack;
    mu_Stack!(mu_Rect,       MU_CLIPSTACK_SIZE)      clip_stack;
    mu_Stack!(mu_Id,         MU_IDSTACK_SIZE)        id_stack;
    mu_Stack!(mu_Layout,     MU_LAYOUTSTACK_SIZE)    layout_stack;
    mu_Stack!(mu_Id,         MU_FOCUSSTACK_SIZE)     focus_list;
    /// Acts like /dev/null when at over-capacity, but still instanced, so
    /// can effectively return a valid pointer. Just never rendered.
    mu_Command command_sink;

    //
    // retained state pools
    //
    
    mu_PoolItem [MU_CONTAINERPOOL_SIZE] container_pool;
    mu_Container[MU_CONTAINERPOOL_SIZE] containers;
    mu_PoolItem [MU_TREENODEPOOL_SIZE]  treenode_pool;
    mu_Id last_frame_hash;
    bool  last_frame_valid;
    
    //
    // input state
    //
    
    mu_Vec2 mouse_pos;
    mu_Vec2 last_mouse_pos;
    mu_Vec2 mouse_delta;
    mu_Vec2 scroll_delta;
    int mouse_down;
    int mouse_pressed;
    int key_down;
    int key_pressed;
    char[MU_TEXT_LEN] input_text;
}

/// Creates a button.
int mu_button(mu_Context* ctx, const(char)* label)
{
    return mu_button_ex(ctx, label, 0, MU_OPT_ALIGNCENTER);
}

/// Creates a editable textbox.
int mu_textbox(mu_Context* ctx, char* buf, int bufsz, int length = -1)
{
    return mu_textbox_ex(ctx, buf, bufsz, 0, length);
}

/// Creates a slider.
int mu_slider(mu_Context* ctx, mu_Real* value, mu_Real low, mu_Real high)
{
    return mu_slider_ex(ctx, value, low, high, cast(mu_Real) 0, MU_SLIDER_FMT, MU_OPT_ALIGNCENTER);
}

/// Creates a number box.
int mu_number(mu_Context* ctx, mu_Real* value, mu_Real step)
{
    return mu_number_ex(ctx, value, step, MU_SLIDER_FMT, MU_OPT_ALIGNCENTER);
}

/// Creates a progress bar.
void mu_progress(mu_Context* ctx, mu_Real value, mu_Real low, mu_Real high)
{
    mu_progress_ex(ctx, value, low, high, cast(const(char)*) "%.0f%%", MU_OPT_ALIGNCENTER, null);
}

/// Creates a progress bar with a custom fill color.
void mu_progress_colored(mu_Context* ctx, mu_Real value, mu_Real low, mu_Real high,
    mu_Color color)
{
    mu_progress_ex(ctx, value, low, high, cast(const(char)*) "%.0f%%", MU_OPT_ALIGNCENTER, &color);
}

/// Creates a dropdown.
int mu_dropdown(mu_Context* ctx, int* selected, const(char*)* items, int item_count)
{
    return mu_dropdown_ex(ctx, selected, items, item_count, 0);
}

/// 
int mu_header(mu_Context* ctx, const(char)* label)
{
    return mu_header_ex(ctx, label, 0);
}

/// 
int mu_begin_treenode(mu_Context* ctx, const(char)* label)
{
    return mu_begin_treenode_ex(ctx, label, 0);
}

/// Creates a window.
int mu_begin_window(mu_Context* ctx, const(char)* title, mu_Rect rect)
{
    return mu_begin_window_ex(ctx, title, rect, 0);
}

/// Creates a panel.
mu_Container* mu_begin_panel(mu_Context* ctx, const(char)* name)
{
    return mu_begin_panel_ex(ctx, name, 0);
}

immutable mu_Rect unclipped_rect = { 0, 0, 0x1000000, 0x1000000 };

/// Default style.
pragma(mangle, "mu_default_style")
__gshared mu_Style default_style = {
    // Font
    null,
    // Size in pixels
    { 68, 10 },
    // Padding in pixels
    5,
    // Margin in pixels
    4,
    // Indentation
    24,
    // Title height
    24,
    // Scrollbar size
    12,
    // Thumb size
    8,
    // Menu popup width
    160,
    [
        // MU_COLOR_TEXT
        { 230, 230, 230, 255 },
        // MU_COLOR_BORDER
        {  25,  25,  25, 255 },
        // MU_COLOR_WINDOWBG
        {  50,  50,  50, 255 },
        // MU_COLOR_TITLEBG
        {  25,  25,  25, 255 },
        // MU_COLOR_TITLETEXT
        { 240, 240, 240, 255 },
        // MU_COLOR_PANELBG
        {   0,   0,   0,   0 },
        // MU_COLOR_BUTTON
        {  75,  75,  75, 255 },
        // MU_COLOR_BUTTONHOVER
        {  95,  95,  95, 255 },
        // MU_COLOR_BUTTONFOCUS
        { 115, 115, 115, 255 },
        // MU_COLOR_BASE
        {  30,  30,  30, 255 },
        // MU_COLOR_BASEHOVER
        {  35,  35,  35, 255 },
        // MU_COLOR_BASEFOCUS
        {  40,  40,  40, 255 },
        // MU_COLOR_SCROLLBASE
        {  43,  43,  43, 255 },
        // MU_COLOR_SCROLLTHUMB
        {  30,  30,  30, 255 },
        // MU_COLOR_SELECTION
        {  60,  90, 160, 255 },
    ]
};

/// Expand a rectangle from its center by n pixels.
/// Params:
///     rect = Rectangle
///     n = Pixels
/// Returns: New rectangle
mu_Rect mu_expand_rect(mu_Rect rect, int n)
{
    return mu_Rect(rect.x - n, rect.y - n, rect.w + n * 2, rect.h + n * 2);
}

/// Calculate intersection of two rectangles, zero-sized if they don't overlap.
mu_Rect mu_intersect_rects(mu_Rect r1, mu_Rect r2)
{
    int x1 = mu_max(r1.x, r2.x);
    int y1 = mu_max(r1.y, r2.y);
    int x2 = mu_min(r1.x + r1.w, r2.x + r2.w);
    int y2 = mu_min(r1.y + r1.h, r2.y + r2.h);
    if (x2 < x1)
    {
        x2 = x1;
    }
    if (y2 < y1)
    {
        y2 = y1;
    }
    return mu_Rect(x1, y1, x2 - x1, y2 - y1);
}

/// Returns nonzero if point p lies inside rectangle r.
int rect_overlaps_vec2(mu_Rect r, mu_Vec2 p)
{
    return p.x >= r.x && p.x < r.x + r.w && p.y >= r.y && p.y < r.y + r.h;
}

/// Draw a frame of a window
void mu_draw_frame(mu_Context* ctx, mu_Rect rect, int colorid)
{
    mu_draw_rect(ctx, rect, ctx.style.colors[colorid]);
    
    if (colorid == MU_COLOR_SCROLLBASE ||
        colorid == MU_COLOR_SCROLLTHUMB ||
        colorid == MU_COLOR_TITLEBG)
    {
        return;
    }
    
    // draw border
    if (ctx.style.colors[MU_COLOR_BORDER].a)
    {
        mu_draw_box(ctx, mu_expand_rect(rect, 1), ctx.style.colors[MU_COLOR_BORDER]);
    }
}

/// Initiates context by zeroing the context and sets style, or the default style
/// if null.
/// Set `text_width` and `text_height` before `mu_begin`.
void mu_init(mu_Context* ctx, mu_Style *style = null)
{
    memset(ctx, 0, mu_Context.sizeof);
    ctx.mu_draw_frame = &mu_draw_frame;
    ctx.style = style ? style : cast(mu_Style*)&default_style;
}

/// Allocates a context on the heap and initializes it. Prefer this over placing
/// a `mu_Context` on the stack: the fixed command/text buffers make the struct
/// several megabytes, which overflows the default thread stack on some targets
/// (notably MSVC). Free the result with `mu_destroy`.
/// Returns: The new context, or null if the allocation failed.
mu_Context* mu_create(mu_Style *style = null)
{
    mu_Context* ctx = cast(mu_Context*) malloc(mu_Context.sizeof);
    if (ctx == null)
    {
        return null;
    }
    mu_init(ctx, style);
    return ctx;
}

/// Frees a context allocated with `mu_create`. Passing null is a no-op.
void mu_destroy(mu_Context* ctx)
{
    free(ctx);
}

/// Starts a frame, resetting the command list and per-frame state.
void mu_begin(mu_Context* ctx)
{
    assert(ctx.text_width && ctx.text_height, "ctx.text_width && ctx.text_height");
    ctx.command_list.idx = 0;
    ctx.text_stack.idx = 0;
    ctx.root_list.idx = 0;
    ctx.focus_list.idx = 0;
    ctx.scroll_target = null;
    ctx.hover_root = ctx.next_hover_root;
    ctx.next_hover_root = null;
    ctx.mouse_delta.x = ctx.mouse_pos.x - ctx.last_mouse_pos.x;
    ctx.mouse_delta.y = ctx.mouse_pos.y - ctx.last_mouse_pos.y;
    ctx.menu_depth = 0;
    ctx.menu_consumed = 0;
    ctx.in_menubar = 0;
    ctx.frame++;
}

/// Ends a frame, applying scroll and tab focus, resetting input and linking
/// root containers by z-index.
void mu_end(mu_Context* ctx)
{
    // check stacks
    assert(ctx.container_stack.idx == 0, "ctx.container_stack.idx == 0");
    assert(ctx.clip_stack.idx == 0, "ctx.clip_stack.idx == 0");
    assert(ctx.id_stack.idx == 0, "ctx.id_stack.idx == 0");
    assert(ctx.layout_stack.idx == 0, "ctx.layout_stack.idx == 0");

    // handle scroll input
    if (ctx.scroll_target)
    {
        ctx.scroll_target.scroll.x += ctx.scroll_delta.x;
        ctx.scroll_target.scroll.y += ctx.scroll_delta.y;
    }

    // handle tab navigation across registered tabstops
    if (ctx.key_pressed & MU_KEY_TAB && ctx.focus_list.idx > 0)
    {
        size_t n = ctx.focus_list.idx;
        int dir = (ctx.key_down & MU_KEY_SHIFT) ? -1 : 1;
        size_t cur = n; // sentinel = "focus not in list"
        for (size_t i = 0; i < n; i++)
        {
            if (ctx.focus_list.items[i] == ctx.focus)
            {
                cur = i;
                break;
            }
        }
        size_t next_idx = (cur == n)
            ? (dir > 0 ? 0 : n - 1)
            : cast(size_t)((cast(long)cur + dir + cast(long)n) % cast(long)n);
        ctx.focus = ctx.focus_list.items[next_idx];
        ctx.updated_focus = 1;
    }

    // unset focus if focus id was not touched this frame
    if (!ctx.updated_focus)
    {
        ctx.focus = 0;
    }

    ctx.updated_focus = 0;

    // bring hover root to front if mouse was pressed
    if (ctx.mouse_pressed && ctx.next_hover_root &&
        ctx.next_hover_root.zindex < ctx.last_zindex &&
        ctx.next_hover_root.zindex)
    {
        mu_bring_to_front(ctx, ctx.next_hover_root);
    }

    // close any open menu chain when a press landed outside the menu system
    if (ctx.mouse_pressed && ctx.menu_consumed == false)
    {
        ctx.menu_stack_len = 0;
    }

    // reset input state
    ctx.input_text[0] = '\0';
    ctx.key_pressed = 0;
    ctx.mouse_pressed = 0;
    ctx.scroll_delta = mu_Vec2(0, 0);
    ctx.last_mouse_pos = ctx.mouse_pos;

    // sort root containers by zindex (insertion sort, max MU_ROOTLIST_SIZE=32 elements)
    // needed to track zindex, otherwise very minimal perf impact
    size_t n = ctx.root_list.idx;
    for (size_t i = 1; i < n; i++)
    {
        mu_Container* key = ctx.root_list.items[i];
        size_t j = i;
        while (j > 0 && ctx.root_list.items[j - 1].zindex > key.zindex) {
            ctx.root_list.items[j] = ctx.root_list.items[j - 1];
            j--;
        }
        ctx.root_list.items[j] = key;
    }

    if (n == 0)
        return;

    // Set root container jump commands
    // First container should have the first command jump to it
    mu_Command* cmd = cast(mu_Command*) ctx.command_list.items;
    cmd.jump.dst_idx = ctx.root_list.items[0].head_idx + 1;
    
    // Otherwise set the previous container's tail to jump to this one
    for (size_t i = 1; i < n; ++i)
    {
        mu_Container* cnt  = ctx.root_list.items[i];
        mu_Container* prev = ctx.root_list.items[i - 1];
        ctx.command_list.items[prev.tail_idx].jump.dst_idx = cnt.head_idx + 1;
    }
    // Set last container's tail to jump past end of command list
    ctx.command_list.items[ctx.root_list.items[n - 1].tail_idx].jump.dst_idx = cast(int)ctx.command_list.idx;
}

/// Gives keyboard focus to control id, or clears it with 0.
void mu_set_focus(mu_Context* ctx, mu_Id id)
{
    ctx.focus = id;
    ctx.updated_focus = 1;
}

/// 32bit fnv-1a hash
private enum HASH_INITIAL = 0x811c_9dc5;

/// Folds size bytes of data into hash with FNV-1a.
private
void mu_hash(mu_Id* hash, const(void)* data, size_t size)
{
    const(ubyte)* p = cast(const(ubyte)*) data;
    while (size--)
    {
        *hash = (*hash ^ *p++) * 0x1000193;
    }
}

/// Get ID for data, hashed on top of the ID stack. Also stored in `last_id`.
mu_Id mu_get_id(mu_Context* ctx, const(void)* data, size_t size)
{
    int idx = cast(int)ctx.id_stack.idx;
    mu_Id res = (idx > 0) ? ctx.id_stack.items[idx - 1] : HASH_INITIAL;
    mu_hash(&res, data, size);
    ctx.last_id = res;
    return res;
}

// TODO: Consider mu_push_id2(mu_Context* ctx, mu_Id id)
/// Push an ID derived from data so the following controls get unique IDs.
void mu_push_id(mu_Context* ctx, const void* data, int size)
{
    ctx.id_stack.push(mu_get_id(ctx, data, size));
}

/// Pop the ID pushed by `mu_push_id`.
void mu_pop_id(mu_Context* ctx)
{
    ctx.id_stack.pop();
}

/// Push a rect intersected with the current clip rectangle.
void mu_push_clip_rect(mu_Context* ctx, mu_Rect rect)
{
    mu_Rect last = mu_get_clip_rect(ctx);
    ctx.clip_stack.push(mu_intersect_rects(rect, last));
}

/// Pop the clip rectangle pushed by `mu_push_clip_rect`.
void mu_pop_clip_rect(mu_Context* ctx)
{
    ctx.clip_stack.pop();
}

/// Get the current clip rectangle.
mu_Rect mu_get_clip_rect(mu_Context* ctx)
{
    assert(ctx.clip_stack.idx > 0, "ctx.clip_stack.idx > 0");
    return ctx.clip_stack.items[ctx.clip_stack.idx - 1];
}

/// Check how r is clipped by the current clip rectangle: 0, `MU_CLIP_PART` or
/// `MU_CLIP_ALL`.
int mu_check_clip(mu_Context* ctx, mu_Rect r)
{
    mu_Rect cr = mu_get_clip_rect(ctx);
    if (r.x > cr.x + cr.w || r.x + r.w < cr.x ||
        r.y > cr.y + cr.h || r.y + r.h < cr.y)
    {
        return MU_CLIP_ALL;
    }
    if (r.x >= cr.x && r.x + r.w <= cr.x + cr.w &&
        r.y >= cr.y && r.y + r.h <= cr.y + cr.h)
    {
        return 0;
    }
    return MU_CLIP_PART;
}

/// Push a layout over body_ offset by scroll, with one full-width row.
void mu_push_layout(mu_Context* ctx, mu_Rect body_, mu_Vec2 scroll)
{
    mu_Layout layout = void;
    int width = 0;
    memset(&layout, 0, layout.sizeof);
    layout.body_ = mu_Rect(body_.x - scroll.x, body_.y - scroll.y, body_.w, body_.h);
    layout.max = mu_Vec2(-0x1000000, -0x1000000); // ?
    ctx.layout_stack.push(layout);
    mu_layout_row(ctx, 1, &width, 0);
}

/// Get current layout.
mu_Layout* mu_get_layout(mu_Context* ctx)
{
    return &ctx.layout_stack.items[ctx.layout_stack.idx - 1];
}

/// Pop the current container with its layout and ID, recording its content size.
void mu_pop_container(mu_Context* ctx)
{
    mu_Container* cnt = mu_get_current_container(ctx);
    mu_Layout* layout = mu_get_layout(ctx);
    cnt.content_size.x = layout.max.x - layout.body_.x;
    cnt.content_size.y = layout.max.y - layout.body_.y;
    // pop container, layout and id
    ctx.container_stack.pop();
    ctx.layout_stack.pop();
    mu_pop_id(ctx);
}

/// Container currently being built.
mu_Container* mu_get_current_container(mu_Context* ctx)
{
    assert(ctx.container_stack.idx > 0, "ctx.container_stack.idx > 0");
    return ctx.container_stack.items[ctx.container_stack.idx - 1];
}

/// Get container for id from the pool, created if missing. Null if missing and opt
/// has `MU_OPT_CLOSED`.
mu_Container* mu_get_container2(mu_Context* ctx, mu_Id id, int opt)
{
    // try to get existing container from pool
    int idx = mu_pool_get(ctx, ctx.container_pool.ptr, MU_CONTAINERPOOL_SIZE, id);
    if (idx >= 0)
    {
        if (ctx.containers[idx].open || ~opt & MU_OPT_CLOSED)
        {
            mu_pool_update(ctx, ctx.container_pool.ptr, idx);
        }
        return &ctx.containers[idx];
    }
    if (opt & MU_OPT_CLOSED)
    {
        return null;
    }
    
    // container not found in pool: init new container
    idx = mu_pool_init(ctx, ctx.container_pool.ptr, MU_CONTAINERPOOL_SIZE, id);
    mu_Container* cnt = &ctx.containers[idx];
    memset(cnt, 0, mu_Container.sizeof);
    // memset zeroes head_idx/tail_idx to 0, but mu_in_hover_root uses -1
    // as the sentinel for "not a root container". Without this, panels get
    // head_idx=0 which is treated as a valid root, breaking hover detection
    // for all controls inside panels.
    cnt.head_idx = -1;
    cnt.tail_idx = -1;
    cnt.open = 1;
    mu_bring_to_front(ctx, cnt);
    return cnt;
}

/// Get container named name, created if missing.
/// Pass -1 for len if string is nul-terminated, otherwise its length in Bytes.
mu_Container* mu_get_container(mu_Context* ctx, const(char)* name, int len = -1)
{
    if (len < 0) len = cast(int) strlen(name);
    mu_Id id = mu_get_id(ctx, name, len);
    return mu_get_container2(ctx, id, 0);
}

/// Move container's z-index above all other containers.
void mu_bring_to_front(mu_Context* ctx, mu_Container* cnt)
{
    cnt.zindex = ++ctx.last_zindex;
}

/*============================================================================
** pool
**============================================================================*/

/// Init pool.
///
/// Claims the least recently used pool slot for id and returns its index.
int mu_pool_init(mu_Context* ctx, mu_PoolItem* items, int len, mu_Id id)
{
    int i, n = -1, f = ctx.frame;
    for (i = 0; i < len; i++)
    {
        if (items[i].last_update < f)
        {
            f = items[i].last_update;
            n = i;
        }
    }
    assert(n > -1, "n > -1");
    items[n].id = id;
    mu_pool_update(ctx, items, n);
    return n;
}

/// Get index of id in the pool, or -1.
int mu_pool_get(mu_Context* ctx, mu_PoolItem* items, int len, mu_Id id)
{
    for (int i = 0; i < len; i++)
    {
        if (items[i].id == id)
        {
            return i;
        }
    }
    return -1;
}

/// Mark pool slot idx as used this frame.
void mu_pool_update(mu_Context* ctx, mu_PoolItem* items, int idx)
{
    items[idx].last_update = ctx.frame;
}

/*============================================================================
** input handlers
**============================================================================*/

/// Set the mouse position.
void mu_input_mousemove(mu_Context* ctx, int x, int y)
{
    ctx.mouse_pos = mu_Vec2(x, y);
}

/// Mark mouse button button as down and pressed (`MU_MOUSE_*`) at x, y.
void mu_input_mousedown(mu_Context* ctx, int x, int y, int btn)
{
    mu_input_mousemove(ctx, x, y);
    ctx.mouse_down |= btn;
    ctx.mouse_pressed |= btn;
}

/// Release mouse button button (`MU_MOUSE_*`) at x, y.
void mu_input_mouseup(mu_Context* ctx, int x, int y, int btn)
{
    mu_input_mousemove(ctx, x, y);
    ctx.mouse_down &= ~btn;
}

/// Add x, y to this frame's scroll delta.
void mu_input_scroll(mu_Context* ctx, int x, int y)
{
    ctx.scroll_delta.x += x;
    ctx.scroll_delta.y += y;
}

/// Press keyboard key (`MU_KEY_*`).
void mu_input_keydown(mu_Context* ctx, int key)
{
    ctx.key_pressed |= key;
    ctx.key_down |= key;
}

/// Release keyboard key (`MU_KEY_*`).
void mu_input_keyup(mu_Context* ctx, int key)
{
    ctx.key_down &= ~key;
}

/// Append UTF-8 text input for this frame, cut at a codepoint boundary when
/// full. tlen is -1 for nul-terminated.
void mu_input_text(mu_Context* ctx, const(char)* text, int tlen = -1)
{
    if (tlen < 0) tlen = cast(int) strlen(text);
    size_t len = strlen(ctx.input_text.ptr);
    // clamp to remaining space, then back off to a utf-8 codepoint boundary
    // so a truncated chunk never leaves a partial sequence in the buffer
    size_t n = mu_utf8_clamp(text, cast(size_t) tlen, ctx.input_text.sizeof - len - 1);
    memcpy(ctx.input_text.ptr + len, text, n);
    ctx.input_text[len + n] = '\0';
}
unittest
{
    import core.stdc.string : strlen, strcmp;

    // mu_Context is multiple MB, so heap-allocate rather than blow the stack.
    // char.init is 0xFF and mu_begin isn't run here, so the input buffer must
    // be nul-terminated by hand before strlen touches it.
    mu_Context* ctx = new mu_Context;

    // ASCII appends accumulate
    ctx.input_text[0] = '\0';
    mu_input_text(ctx, "abc");
    mu_input_text(ctx, "de");
    assert(strcmp(ctx.input_text.ptr, "abcde") == 0);

    // a multi-byte char that fits is stored whole
    ctx.input_text[0] = '\0';
    mu_input_text(ctx, "\xC3\xA9"); // "é"
    assert(strlen(ctx.input_text.ptr) == 2);

    // when only 1 byte of space is left, a 2-byte char is dropped, not split
    enum size_t fill = MU_TEXT_LEN - 2; // leaves room for 1 byte + nul
    ctx.input_text[0 .. fill] = 'x';
    ctx.input_text[fill] = '\0';
    mu_input_text(ctx, "\xC3\xA9");
    assert(strlen(ctx.input_text.ptr) == fill); // nothing appended
    foreach (char c; ctx.input_text[0 .. fill])
        assert(c == 'x'); // no stray partial byte
}

/*============================================================================
** commandlist
**============================================================================*/

/// Slots kept for root container head/tail jumps, so a full list can never
/// leave mu_end patching a jump that was dropped.
private enum MU_JUMP_RESERVE = 2 * MU_ROOTLIST_SIZE;
static assert(MU_COMMANDLIST_SIZE > MU_JUMP_RESERVE);

/// Number of non-jump commands that can still be pushed this frame.
private size_t mu_command_room(mu_Context* ctx)
{
    enum size_t limit = MU_COMMANDLIST_SIZE - MU_JUMP_RESERVE;
    return ctx.command_list.idx < limit ? limit - ctx.command_list.idx : 0;
}

/// Pushes a command. Once the list is full, non-jump commands are written to
/// a sink and silently dropped, so callers never need to check the result.
mu_Command* mu_push_command(mu_Context* ctx, int type)
{
    if (type != MU_COMMAND_JUMP && mu_command_room(ctx) == 0)
        return &ctx.command_sink;
    assert(ctx.command_list.idx < MU_COMMANDLIST_SIZE, "command list overflow");
    mu_Command* cmd = &ctx.command_list.items[ctx.command_list.idx];
    cmd.base.type = type;
    ++ctx.command_list.idx;
    return cmd;
}

/// Get the range of commands as they appear in the command list,
/// useful with a foreach loop.
///
/// However, if you do care about zindex ordering (for multi-window),
/// use mu_get_next_command instead.
/// Params: ctx = ddui context.
/// Returns: Commands.
mu_Command[] mu_command_range(mu_Context* ctx)
{
    return ctx.command_list.items.ptr[0 .. ctx.command_list.idx];
}

/// An alternative to mu_command_range, iterate commands in z-index order
/// by following JUMP commands, useful if you plan to use multi-window.
/// Params:
///     ctx = ddui context.
///     cmd = Command pointer, needs to be intiated to null.
/// Returns: 1 while there are commands.
int mu_get_next_command(mu_Context* ctx, mu_Command** cmd)
{
    if (*cmd)
    {
        *cmd = *cmd + 1;
    }
    else // First
    {
        *cmd = ctx.command_list.items.ptr;
    }
    while (*cmd != &ctx.command_list.items[ctx.command_list.idx])
    {
        if ((*cmd).type != MU_COMMAND_JUMP)
        {
            return 1;
        }
        *cmd = &ctx.command_list.items[(*cmd).jump.dst_idx];
    }
    return 0;
}

/// Deprecated alias of `mu_get_next_command`.
deprecated("Use mu_get_next_command.")
int mu_next_command(mu_Context* ctx, mu_Command** cmd)
{
    return mu_get_next_command(ctx, cmd);
}

/// Hashes what the command list would render, in z-index order.
///
/// Call after mu_end. If the hash matches the previous frame's, the output is
/// identical and the application can skip rendering and presenting. State
/// outside the command list (background color, a resized or exposed window)
/// remains the application's to track.
/// Params: ctx = ddui context.
/// Returns: 32-bit FNV-1a hash of the frame.
mu_Id mu_frame_hash(mu_Context* ctx)
{
    mu_Id h = HASH_INITIAL;
    mu_Command* cmd = null;
    // hash per field rather than whole union slots: unused bytes may hold
    // stale data from a larger command written to the same slot earlier
    while (mu_get_next_command(ctx, &cmd))
    {
        switch (cmd.type)
        {
        case MU_COMMAND_CLIP: mu_hash(&h, &cmd.clip, mu_ClipCommand.sizeof); break;
        case MU_COMMAND_RECT: mu_hash(&h, &cmd.rect, mu_RectCommand.sizeof); break;
        case MU_COMMAND_ICON: mu_hash(&h, &cmd.icon, mu_IconCommand.sizeof); break;
        case MU_COMMAND_TEXT:
            // str_index varies with emission order, so hash the string itself
            mu_hash(&h, &cmd.text.base, mu_BaseCommand.sizeof);
            mu_hash(&h, &cmd.text.color, mu_Color.sizeof);
            mu_hash(&h, &cmd.text.font, mu_Font.sizeof);
            mu_hash(&h, &cmd.text.pos, mu_Vec2.sizeof);
            mu_hash(&h, &cmd.text.str_len, int.sizeof);
            mu_hash(&h, mu_command_text(ctx, cmd), cmd.text.str_len);
            break;
        default:
        }
    }
    return h;
}
unittest
{
    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    mu_Context* ctx = new mu_Context;
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;

    static mu_Id frame(mu_Context* ctx, const(char)* text, int x)
    {
        ctx.command_list.idx = 0;
        ctx.text_stack.idx = 0;
        ctx.clip_stack.idx = 0;
        ctx.clip_stack.push(unclipped_rect);
        mu_draw_text(ctx, null, text, -1, mu_Vec2(x, 0), mu_Color(1, 2, 3, 4));
        mu_draw_rect(ctx, mu_Rect(x, 0, 4, 4), mu_Color(1, 2, 3, 4));
        return mu_frame_hash(ctx);
    }

    mu_Id a = frame(ctx, "hello", 0);
    assert(frame(ctx, "hello", 0) == a);
    assert(frame(ctx, "hellO", 0) != a);
    assert(frame(ctx, "hello", 1) != a);

    // stale bytes in a reused slot must not affect the hash
    ctx.command_list.items[1].text.str_len = 12345;
    assert(frame(ctx, "hello", 0) == a);
}

/// Reports whether this frame's output differs from the last one checked.
///
/// Call after mu_end, at most once per frame; skip rendering and presenting
/// when false. Opt-in: the hash is only computed when called. The first call
/// and the first call after mu_invalidate always return true.
/// Params: ctx = ddui context.
/// Returns: True if the frame should be rendered.
bool mu_frame_dirty(mu_Context* ctx)
{
    mu_Id hash = mu_frame_hash(ctx);
    bool dirty = ctx.last_frame_valid == false || hash != ctx.last_frame_hash;
    ctx.last_frame_hash = hash;
    ctx.last_frame_valid = true;
    return dirty;
}

/// Forces the next mu_frame_dirty to return true.
///
/// Call when the rendered image is lost or depends on state outside ddui:
/// window exposed or resized, context lost, background color changed, etc.
void mu_invalidate(mu_Context* ctx)
{
    ctx.last_frame_valid = false;
}
unittest
{
    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    mu_Context* ctx = new mu_Context;
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;

    static bool frame(mu_Context* ctx, const(char)* text)
    {
        ctx.command_list.idx = 0;
        ctx.text_stack.idx = 0;
        ctx.clip_stack.idx = 0;
        ctx.clip_stack.push(unclipped_rect);
        mu_draw_text(ctx, null, text, -1, mu_Vec2(0, 0), mu_Color(1, 2, 3, 4));
        return mu_frame_dirty(ctx);
    }

    assert(frame(ctx, "a"));
    assert(frame(ctx, "a") == false);
    assert(frame(ctx, "b"));
    assert(frame(ctx, "b") == false);
    mu_invalidate(ctx);
    assert(frame(ctx, "b"));
    assert(frame(ctx, "b") == false);
}

/// Push a JUMP command to idx.
/// Returns: JUMP's own index.
int mu_push_jump(mu_Context* ctx, int idx)
{
    mu_Command *cmd = mu_push_command(ctx, MU_COMMAND_JUMP);
    cmd.jump.dst_idx = idx;
    assert(cmd == &ctx.command_list.items[ctx.command_list.idx - 1]);
    return cast(int)(ctx.command_list.idx - 1);
}

/// Push a CLIP command for rect.
void mu_set_clip(mu_Context* ctx, mu_Rect rect)
{
    mu_Command* cmd = mu_push_command(ctx, MU_COMMAND_CLIP/*, mu_ClipCommand.sizeof*/);
    cmd.clip.rect = rect;
}

/// Push a filled rectangle, clipped to the current clip rectangle.
void mu_draw_rect(mu_Context* ctx, mu_Rect rect, mu_Color color)
{
    rect = mu_intersect_rects(rect, mu_get_clip_rect(ctx));
    if (rect.w > 0 && rect.h > 0)
    {
        mu_Command* cmd = mu_push_command(ctx, MU_COMMAND_RECT/*, mu_RectCommand.sizeof*/);
        cmd.rect.rect = rect;
        cmd.rect.color = color;
    }
}

/// Draw a 1px rectangle outline.
void mu_draw_box(mu_Context* ctx, mu_Rect rect, mu_Color color)
{
    mu_draw_rect(ctx, mu_Rect(rect.x + 1, rect.y, rect.w - 2, 1), color);
    mu_draw_rect(ctx, mu_Rect(rect.x + 1, rect.y + rect.h - 1, rect.w - 2, 1), color);
    mu_draw_rect(ctx, mu_Rect(rect.x, rect.y, 1, rect.h), color);
    mu_draw_rect(ctx, mu_Rect(rect.x + rect.w - 1, rect.y, 1, rect.h), color);
}

/// Push a TEXT command at pos, wrapped in CLIP commands if partly clipped.
/// len and width are -1 to compute them.
void mu_draw_text(mu_Context* ctx, mu_Font font, const(char)* str, int len,
    mu_Vec2 pos, mu_Color color, int width = -1)
{
    if (len < 0)
    {
        len = cast(int)strlen(str);
    }
    if (width < 0)
    {
        width = ctx.text_width(font, str, len);
    }

    mu_Rect rect = mu_Rect(pos.x, pos.y, width, ctx.text_height(font));
    int clipped = mu_check_clip(ctx, rect);
    if (clipped == MU_CLIP_ALL)
    {
        return;
    }
    // all-or-nothing: a dropped clip reset would leak into the next root
    if (mu_command_room(ctx) < (clipped == MU_CLIP_PART ? 3 : 1))
    {
        return;
    }
    if (clipped == MU_CLIP_PART)
    {
        mu_set_clip(ctx, mu_get_clip_rect(ctx));
    }

    // copy the string into the shared text arena; the command only keeps an
    // offset into it. bound the copy to the per-command cap and remaining pool
    // space (trimmed to a utf-8 boundary) so we never overrun or split a char.
    size_t space = ctx.text_stack.items.length - ctx.text_stack.idx;
    size_t cap = space > 0 ? mu_min(space - 1, cast(size_t) MU_TEXTSTACK_SIZE - 1) : 0;
    size_t n = mu_utf8_clamp(str, cast(size_t) len, cap);

    int idx = cast(int) ctx.text_stack.idx;
    memcpy(ctx.text_stack.items.ptr + idx, str, n);
    ctx.text_stack.items[idx + n] = '\0';
    ctx.text_stack.idx += n + 1;

    // add command
    mu_Command* cmd = mu_push_command(ctx, MU_COMMAND_TEXT);
    cmd.text.str_index = idx;
    cmd.text.str_len = cast(int) n;
    cmd.text.pos = pos;
    cmd.text.color = color;
    cmd.text.font = font;
    
    // reset clipping if it was set
    if (clipped)
    {
        mu_set_clip(ctx, unclipped_rect);
    }
}

/// Resolves the nul-terminated string of a text command.
///
/// Text command strings live in the context's per-frame arena rather than
/// inside the command, so a renderer consuming the command list calls this to
/// obtain the pointer. Valid until the next mu_begin.
/// Params:
///   ctx = ddui context that produced the command.
///   cmd = A command of type MU_COMMAND_TEXT.
/// Returns: Pointer to the nul-terminated string.
const(char)* mu_command_text(mu_Context* ctx, const(mu_Command)* cmd)
{
    return ctx.text_stack.items.ptr + cmd.text.str_index;
}

/// D-slice variant of mu_command_text.
///
/// Returns the command's string as a slice: no nul terminator needed since the
/// length is carried, and no strlen scan. The element type is `const(char)`
/// rather than `immutable` because the arena is reused each frame; the slice is
/// valid until the next mu_begin. Available in BetterC (a slice is just ptr+len).
/// Params:
///   ctx = ddui context that produced the command.
///   cmd = A command of type MU_COMMAND_TEXT.
/// Returns: The string as a `const(char)[]` slice.
extern(D) const(char)[] mu_command_text_slice(mu_Context* ctx, const(mu_Command)* cmd)
{
    return ctx.text_stack.items.ptr[cmd.text.str_index .. cmd.text.str_index + cmd.text.str_len];
}

unittest
{
    import core.stdc.string : strcmp;

    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    // mu_Context is multiple MB: heap-allocate. text_width/height must be set
    // and a clip rect pushed, both of which mu_begin normally handles.
    mu_Context* ctx = new mu_Context;
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;
    ctx.clip_stack.push(unclipped_rect); // everything visible

    mu_draw_text(ctx, null, "hi", -1, mu_Vec2(0, 0), mu_Color(0, 0, 0, 0));
    mu_draw_text(ctx, null, "world", 5, mu_Vec2(0, 0), mu_Color(0, 0, 0, 0));

    assert(ctx.command_list.idx == 2);
    const(mu_Command)* c0 = &ctx.command_list.items[0];
    const(mu_Command)* c1 = &ctx.command_list.items[1];

    // strings round-trip out of the shared arena, nul-terminated
    assert(c0.type == MU_COMMAND_TEXT);
    assert(strcmp(mu_command_text(ctx, c0), "hi") == 0);
    assert(strcmp(mu_command_text(ctx, c1), "world") == 0);
    assert(c0.text.str_len == 2 && c1.text.str_len == 5);

    // the slice variant carries its own length (no nul needed)
    assert(mu_command_text_slice(ctx, c0) == "hi");
    assert(mu_command_text_slice(ctx, c1) == "world");

    // packed back to back: second starts after first + its nul terminator
    assert(c1.text.str_index == c0.text.str_index + 3);
}

unittest
{
    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    mu_Context* ctx = new mu_Context;
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;
    ctx.clip_stack.push(unclipped_rect);

    enum size_t limit = MU_COMMANDLIST_SIZE - MU_JUMP_RESERVE;
    int head = mu_push_jump(ctx, -1);
    foreach (i; 0 .. MU_COMMANDLIST_SIZE)
        mu_draw_rect(ctx, mu_Rect(0, 0, 4, 4), mu_Color(0, 0, 0, 0));
    assert(ctx.command_list.idx == limit);

    // text, icons and rects are dropped once full
    mu_draw_text(ctx, null, "x", 1, mu_Vec2(0, 0), mu_Color(0, 0, 0, 0));
    mu_draw_icon(ctx, 1, mu_Rect(0, 0, 4, 4), mu_Color(0, 0, 0, 0));
    assert(ctx.command_list.idx == limit);

    // jumps still land in the reserve, so the chain stays walkable
    int tail = mu_push_jump(ctx, -1);
    assert(tail == cast(int) limit);
    ctx.command_list.items[head].jump.dst_idx = head + 1;
    ctx.command_list.items[tail].jump.dst_idx = cast(int) ctx.command_list.idx;
    mu_Command* cmd = null;
    size_t n;
    while (mu_get_next_command(ctx, &cmd))
        ++n;
    assert(n == limit - 1);
}

unittest
{
    // a clipped draw that can't fit clip+draw+reset must emit nothing
    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    mu_Context* ctx = new mu_Context;
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;
    ctx.clip_stack.push(mu_Rect(0, 0, 10, 20));

    enum size_t limit = MU_COMMANDLIST_SIZE - MU_JUMP_RESERVE;
    ctx.command_list.idx = limit - 2;
    mu_draw_text(ctx, null, "partial", -1, mu_Vec2(5, 5), mu_Color(0, 0, 0, 0));
    assert(ctx.command_list.idx == limit - 2);
    mu_draw_text(ctx, null, "a", -1, mu_Vec2(0, 0), mu_Color(0, 0, 0, 0));
    assert(ctx.command_list.idx == limit - 1);
}

/// Push an ICON command for icon id in rect, wrapped in CLIP commands if
/// partly clipped.
void mu_draw_icon(mu_Context* ctx, int id, mu_Rect rect, mu_Color color)
{
    // do clip command if the rect isn't fully contained within the cliprect
    int clipped = mu_check_clip(ctx, rect);
    if (clipped == MU_CLIP_ALL)
    {
        return;
    }
    if (mu_command_room(ctx) < (clipped == MU_CLIP_PART ? 3 : 1))
    {
        return;
    }
    if (clipped == MU_CLIP_PART)
    {
        mu_set_clip(ctx, mu_get_clip_rect(ctx));
    }
    // do icon command
    mu_Command* cmd = mu_push_command(ctx, MU_COMMAND_ICON/*, mu_IconCommand.sizeof*/);
    cmd.icon.id = id;
    cmd.icon.rect = rect;
    cmd.icon.color = color;
    // reset clipping if it was set
    if (clipped)
    {
        mu_set_clip(ctx, unclipped_rect);
    }
}

/*============================================================================
** layout
**============================================================================*/

// How `mu_layout_set_next` places the next cell (`mu_Layout.next_type`).
enum
{
    RELATIVE = 1,   /// Offset by the layout body, moves the layout cursor past it.
    ABSOLUTE = 2    /// Screen coordinates, layout cursor untouched.
}

/// Start a nested column layout in the next cell. Finish with
/// `mu_layout_end_column`.
void mu_layout_begin_column(mu_Context* ctx)
{
    mu_push_layout(ctx, mu_layout_next(ctx), mu_Vec2(0, 0));
}

/// End a column layout, advancing the parent layout past it.
void mu_layout_end_column(mu_Context* ctx)
{
    mu_Layout* b = mu_get_layout(ctx);
    ctx.layout_stack.pop();
    // inherit position/next_row/max from child layout if they are greater
    mu_Layout* a = mu_get_layout(ctx);
    a.position.x = mu_max(a.position.x, b.position.x + b.body_.x - a.body_.x);
    a.next_row = mu_max(a.next_row, b.next_row + b.body_.y - a.body_.y);
    a.max.x = mu_max(a.max.x, b.max.x);
    a.max.y = mu_max(a.max.y, b.max.y);
}

/// Start a row of items cells. Null widths keeps the previous ones. Zero uses
/// the default size, negative is relative to the far edge.
void mu_layout_row(mu_Context* ctx, int items, const(int)* widths, int height)
{
    mu_Layout* layout = mu_get_layout(ctx);
    if (widths)
    {
        assert(items <= MU_MAX_WIDTHS, "items <= MU_MAX_WIDTHS");
        memcpy(layout.widths.ptr, widths, items * widths[0].sizeof);
    }
    layout.items = items;
    layout.position = mu_Vec2(layout.indent, layout.next_row);
    layout.size.y = height;
    layout.item_index = 0;
}

/// Set the cell width used when the row has no items.
void mu_layout_width(mu_Context* ctx, int width)
{
    mu_get_layout(ctx).size.x = width;
}

/// Set the row height, 0 for the default.
void mu_layout_height(mu_Context* ctx, int height)
{
    mu_get_layout(ctx).size.y = height;
}

/// Place the next cell at r, relative to the layout body if relative is
/// nonzero, else absolute.
void mu_layout_set_next(mu_Context* ctx, mu_Rect r, int relative)
{
    mu_Layout* layout = mu_get_layout(ctx);
    layout.next = r;
    layout.next_type = relative ? RELATIVE : ABSOLUTE;
}

/// Default row height: style size plus padding, grown to fit the font.
int mu_row_height(mu_Context* ctx)
{
    return mu_max(ctx.style.size.y + ctx.style.padding * 2,
        ctx.text_height(ctx.style.font) + MU_ROW_SLACK);
}

/// Title bar height: `title_height`, grown to fit the font.
private int mu_title_height(mu_Context* ctx)
{
    return mu_max(ctx.style.title_height, mu_row_height(ctx));
}

/// Get rectangle of the next layout cell, advancing the layout.
mu_Rect mu_layout_next(mu_Context* ctx)
{
    mu_Layout* layout = mu_get_layout(ctx);
    mu_Style* style = ctx.style;
    mu_Rect res = void;

    if (layout.next_type)
    {
        /* handle rect set by `mu_layout_set_next` */
        int type = layout.next_type;
        layout.next_type = 0;
        res = layout.next;
        if (type == ABSOLUTE)
        {
            return (ctx.last_rect = res);
        }
    }
    else
    {
        // handle next row
        if (layout.item_index == layout.items)
        {
            mu_layout_row(ctx, layout.items, null, layout.size.y);
        }

        // position
        res.x = layout.position.x;
        res.y = layout.position.y;

        // size
        res.w = layout.items > 0 ? layout.widths[layout.item_index] : layout.size.x;
        res.h = layout.size.y;
        if (res.w == 0)
        {
            res.w = style.size.x + style.padding * 2;
        }
        if (res.h == 0)
        {
            res.h = mu_row_height(ctx);
        }
        if (res.w < 0)
        {
            res.w += layout.body_.w - res.x + 1;
        }
        if (res.h < 0)
        {
            res.h += layout.body_.h - res.y + 1;
        }

        layout.item_index++;
    }

    // update position
    layout.position.x += res.w + style.spacing;
    layout.next_row = mu_max(layout.next_row, res.y + res.h + style.spacing);

    // apply body_ offset
    res.x += layout.body_.x;
    res.y += layout.body_.y;

    // update max position
    layout.max.x = mu_max(layout.max.x, res.x + res.w);
    layout.max.y = mu_max(layout.max.y, res.y + res.h);

    return (ctx.last_rect = res);
}

/*============================================================================
** controls
**============================================================================*/

/// Returns nonzero if the current root container is the hovered one.
int mu_in_hover_root(mu_Context* ctx)
{
    size_t i = ctx.container_stack.idx;
    while (i--)
    {
        if (ctx.container_stack.items[i] == ctx.hover_root)
        {
            return 1;
        }
        // only root containers have their `head` field set; stop searching if we've
        // reached the current root container
        if (ctx.container_stack.items[i].head_idx != -1)
        {
            break;
        }
    }
    return 0;
}

/// Draw a control frame, shifting colorid to its hover or focus variant.
/// Skipped with `MU_OPT_NOFRAME`.
void mu_draw_control_frame(mu_Context* ctx, mu_Id id, mu_Rect rect,
    int colorid, int opt)
{
    if (opt & MU_OPT_NOFRAME)
    {
        return;
    }
    colorid += (ctx.focus == id) ? 2 : (ctx.hover == id) ? 1 : 0;
    ctx.mu_draw_frame(ctx, rect, colorid);
}

/// Draw str in rect with the style font, aligned by `MU_OPT_ALIGNCENTER` or
/// `MU_OPT_ALIGNRIGHT` and clipped to rect.
void mu_draw_control_text(mu_Context* ctx, const(char)* str,
    mu_Rect rect, int colorid, int opt, int len = -1)
{
    if (len < 0) len = cast(int) strlen(str);
    mu_Font font = ctx.style.font;
    int tw = ctx.text_width(font, str, len);
    mu_push_clip_rect(ctx, rect);
    
    mu_Vec2 pos = void;
    pos.y = rect.y + (rect.h - ctx.text_height(font)) / 2;
    if (opt & MU_OPT_ALIGNCENTER)
    {
        pos.x = rect.x + (rect.w - tw) / 2;
    }
    else if (opt & MU_OPT_ALIGNRIGHT)
    {
        pos.x = rect.x + rect.w - tw - ctx.style.padding;
    }
    else
    {
        pos.x = rect.x + ctx.style.padding;
    }
    
    mu_draw_text(ctx, font, str, len, pos, ctx.style.colors[colorid], tw);
    mu_pop_clip_rect(ctx);
}

/// Returns nonzero if the mouse is over rect, inside the clip rectangle and the hovered
/// root container.
int mu_mouse_over(mu_Context* ctx, mu_Rect rect)
{
    return rect_overlaps_vec2(rect, ctx.mouse_pos) &&
        rect_overlaps_vec2(mu_get_clip_rect(ctx), ctx.mouse_pos) &&
        mu_in_hover_root(ctx);
}

/// Update hover and focus for control id at rect. Call once per frame for each
/// custom control.
void mu_update_control(mu_Context* ctx, mu_Id id, mu_Rect rect, int opt)
{
    int mouseover = mu_mouse_over(ctx, rect);

    if (ctx.focus == id)
    {
        ctx.updated_focus = 1;
    }
    
    if (opt & MU_OPT_NOINTERACT)
    {
        return;
    }

    if (opt & MU_OPT_TABSTOP && ctx.focus_list.idx < MU_FOCUSSTACK_SIZE)
    {
        ctx.focus_list.push(id);
    }

    if (mouseover && !ctx.mouse_down)
    {
        ctx.hover = id;
    }

    if (ctx.focus == id)
    {
        if (ctx.mouse_pressed && !mouseover)
        {
            mu_set_focus(ctx, 0);
        }
        if (!ctx.mouse_down && ~opt & MU_OPT_HOLDFOCUS && ~opt & MU_OPT_TABSTOP)
        {
            mu_set_focus(ctx, 0);
        }
    }

    if (ctx.hover == id)
    {
        if (ctx.mouse_pressed)
        {
            mu_set_focus(ctx, id);
        }
        else if (!mouseover)
        {
            ctx.hover = 0;
        }
    }
}

/// Draw text word-wrapped to the layout width. Newlines start a new line.
void mu_text(mu_Context* ctx, const(char)* text, int len = -1)
{
    if (len < 0) len = cast(int) strlen(text);
    const(char)* start = void, end = void, p = text;
    const(char)* bound = text + len;
    int width = -1;
    mu_Font font = ctx.style.font;
    mu_Color color = ctx.style.colors[MU_COLOR_TEXT];
    mu_layout_begin_column(ctx);
    mu_layout_row(ctx, 1, &width, ctx.text_height(font));
    do
    {
        mu_Rect r = mu_layout_next(ctx);
        int w = 0, linew = 0;
        start = end = p;
        do
        {
            const(char)* word = p;
            while (p < bound && *p != ' ' && *p != '\n')
            {
                ++p;
            }
            w += ctx.text_width(font, word, cast(int)(p - word));
            if (w > r.w && end != start)
            {
                break;
            }
            end = p;
            linew = w;
            if (p < bound)
            {
                w += ctx.text_width(font, p, 1);
                ++p;
            }
        } while (end < bound && *end != '\n');
        mu_draw_text(ctx, font, start, cast(int)(end - start), mu_Vec2(r.x, r.y), color, linew);
        p = end + 1;
    } while (end < bound);
    mu_layout_end_column(ctx);
}

/// Draw one line of text in the next cell.
void mu_label(mu_Context* ctx, const(char)* text, int len = -1)
{
    mu_draw_control_text(ctx, text, mu_layout_next(ctx), MU_COLOR_TEXT, 0, len);
}

/// Place a button with a label and/or icon, label may be null. `MU_RES_SUBMIT` on click
/// or Return.
int mu_button_ex(mu_Context* ctx, const(char)* label, int icon, int opt, int len = -1)
{
    if (len < 0 && label) len = cast(int) strlen(label);
    int res = 0;
    mu_Id id = label ?
        mu_get_id(ctx, label, len) :
        mu_get_id(ctx, &icon, icon.sizeof);
    mu_Rect r = mu_layout_next(ctx);
    mu_update_control(ctx, id, r, opt | MU_OPT_TABSTOP);

    // handle click
    if (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id)
    {
        res |= MU_RES_SUBMIT;
    }
    // handle keyboard activation
    if (ctx.focus == id && ctx.key_pressed & MU_KEY_RETURN)
    {
        res |= MU_RES_SUBMIT;
    }

    // draw
    mu_draw_control_frame(ctx, id, r, MU_COLOR_BUTTON, opt);
    if (label)
    {
        mu_draw_control_text(ctx, label, r, MU_COLOR_TEXT, opt, len);
    }
    
    if (icon)
    {
        mu_draw_icon(ctx, icon, r, ctx.style.colors[MU_COLOR_TEXT]);
    }
    
    return res;
}

/// Place Checkbox toggling state. `MU_RES_CHANGE` when toggled.
int mu_checkbox(mu_Context* ctx, const(char)* label, int* state, int len = -1)
{
    int res = 0;
    mu_Id id = mu_get_id(ctx, &state, state.sizeof); // sizeof(state), so pointer?
    mu_Rect r = mu_layout_next(ctx);
    mu_Rect box = mu_Rect(r.x, r.y, r.h, r.h);
    mu_update_control(ctx, id, r, MU_OPT_TABSTOP);
    
    // handle click
    if (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id)
    {
        res |= MU_RES_CHANGE;
        *state = !*state;
    }
    // handle keyboard activation
    if (ctx.focus == id && ctx.key_pressed & MU_KEY_RETURN)
    {
        res |= MU_RES_CHANGE;
        *state = !*state;
    }
    
    // draw
    mu_draw_control_frame(ctx, id, box, MU_COLOR_BASE, 0);
    if (*state)
    {
        mu_draw_icon(ctx, MU_ICON_CHECK, box, ctx.style.colors[MU_COLOR_TEXT]);
    }
    
    r = mu_Rect(r.x + box.w, r.y, r.w - box.w, r.h);
    mu_draw_control_text(ctx, label, r, MU_COLOR_TEXT, 0, len);
    return res;
}

/// Removes the current selection from `buf` (if any) and collapses the caret to
/// its start. `*len` and the caret/anchor are updated in place.
private void mu_textbox_erase_selection(mu_Context* ctx, char* buf, size_t* len)
{
    size_t lo = mu_min(ctx.caret, ctx.select_anchor);
    size_t hi = mu_max(ctx.caret, ctx.select_anchor);
    if (lo == hi)
        return;
    memmove(buf + lo, buf + hi, *len - hi);
    *len -= hi - lo;
    buf[*len] = '\0';
    ctx.caret = lo;
    ctx.select_anchor = lo;
}

/// Inserts `text` (up to `n` bytes, trimmed to a codepoint boundary and clamped
/// to `bufsz`) at the caret, advancing it. Returns true when anything changed.
private bool mu_textbox_insert(mu_Context* ctx, char* buf, int bufsz, size_t* len,
    const(char)* text, size_t n)
{
    n = mu_utf8_clamp(text, n, bufsz - *len - 1);
    if (n == 0)
        return false;
    memmove(buf + ctx.caret + n, buf + ctx.caret, *len - ctx.caret);
    memcpy(buf + ctx.caret, text, n);
    *len += n;
    ctx.caret += n;
    ctx.select_anchor = ctx.caret; // inserting collapses any selection
    buf[*len] = '\0';
    return true;
}

/// Byte offset of the codepoint boundary in `buf` nearest to screen x `mousex`,
/// given the text is drawn starting at `originx`.
private size_t mu_textbox_hit(mu_Context* ctx, mu_Font font, const(char)* buf,
    size_t len, int originx, int mousex)
{
    int target = mousex - originx;
    if (target <= 0 || len == 0)
        return 0;
    // prefix widths grow monotonically: bisect between boundaries lo and hi,
    // keeping wlo < target <= whi. Exact prefixes match the caret drawing.
    size_t lo = 0, hi = len;
    int wlo = 0, whi = ctx.text_width(font, buf, cast(int) len);
    if (whi <= target)
        return len;
    while (mu_utf8_next(buf, lo, len) < hi)
    {
        size_t mid = mu_utf8_trim(buf, lo + (hi - lo) / 2);
        if (mid <= lo)
            mid = mu_utf8_next(buf, lo, len);
        int w = ctx.text_width(font, buf, cast(int) mid);
        if (w < target)
        {
            lo = mid;
            wlo = w;
        }
        else
        {
            hi = mid;
            whi = w;
        }
    }
    return target - wlo <= whi - target ? lo : hi;
}


unittest
{
    import core.stdc.string : strcmp;

    // 8px per byte fixed-width font, matching the other tests
    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    mu_Context* ctx = new mu_Context;
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;

    char[16] buf = 0;
    strcpy(buf.ptr, "hello");
    size_t len = 5;

    // erase the "ell" selection (caret 1 .. anchor 4) -> "ho"
    ctx.caret = 1;
    ctx.select_anchor = 4;
    mu_textbox_erase_selection(ctx, buf.ptr, &len);
    assert(strcmp(buf.ptr, "ho") == 0);
    assert(len == 2 && ctx.caret == 1 && ctx.select_anchor == 1);

    // insert "X" at the caret -> "hXo", caret advances, selection collapsed
    assert(mu_textbox_insert(ctx, buf.ptr, buf.sizeof, &len, "X", 1));
    assert(strcmp(buf.ptr, "hXo") == 0);
    assert(len == 3 && ctx.caret == 2 && ctx.select_anchor == 2);

    // hit-test: origin 0, each glyph 8px wide. x=17 is nearest the boundary at byte 2
    assert(mu_textbox_hit(ctx, null, buf.ptr, len, 0, 0) == 0);
    assert(mu_textbox_hit(ctx, null, buf.ptr, len, 0, 17) == 2);
    assert(mu_textbox_hit(ctx, null, buf.ptr, len, 0, 100) == 3); // past the end -> clamp
    assert(mu_textbox_hit(ctx, null, buf.ptr, len, 0, 12) == 1); // tie -> left
    assert(mu_textbox_hit(ctx, null, buf.ptr, len, 0, 13) == 2);

    // multi-byte: "a\xC3\xA9b" boundaries at 0, 1, 3, 4 -> x 0, 8, 24, 32
    static immutable char[] u = ['a', '\xC3', '\xA9', 'b'];
    assert(mu_textbox_hit(ctx, null, u.ptr, 4, 0, 15) == 1);
    assert(mu_textbox_hit(ctx, null, u.ptr, 4, 0, 17) == 3);
    assert(mu_textbox_hit(ctx, null, u.ptr, 4, 0, 29) == 4);
}

/// Place a single-line text box editing buf (bufsz bytes) in r. `MU_RES_CHANGE` on
/// edit, `MU_RES_SUBMIT` on Return.
int mu_textbox_raw(mu_Context* ctx, char* buf, int bufsz, mu_Id id, mu_Rect r,
    int opt, int length = -1)
{
    int res = 0;
    mu_update_control(ctx, id, r, opt | MU_OPT_HOLDFOCUS | MU_OPT_TABSTOP);

    size_t len = length < 0 ? strlen(buf) : cast(size_t) length;

    // text origin on screen: rests at the left padding, but scrolls left to keep
    // the caret visible when the content overflows. Computed up front so mouse
    // hit-testing and drawing agree on where each glyph sits.
    mu_Font font = ctx.style.font;
    int left = r.x + ctx.style.padding;
    int right = r.x + r.w - ctx.style.padding;

    if (ctx.focus == id)
    {
        // attach the caret when focus first lands here; keep it in range if the
        // buffer was changed by the application behind our back
        if (ctx.caret_id != id)
        {
            ctx.caret_id = id;
            ctx.caret = len;
            ctx.select_anchor = len;
        }
        if (ctx.caret > len)
            ctx.caret = len;
        if (ctx.select_anchor > len)
            ctx.select_anchor = len;

        int ctrl = ctx.key_down & MU_KEY_CTRL;
        int shift = ctx.key_down & MU_KEY_SHIFT;
        int password = opt & MU_OPT_PASSWORD;

        // mouse: click places the caret, drag extends the selection. Password
        // fields skip hit-testing (the mask is not a byte-for-byte view of buf).
        if (password == false && (ctx.mouse_pressed & MU_MOUSE_LEFT || ctx.mouse_down & MU_MOUSE_LEFT))
        {
            // reproduce the draw origin from the current caret so the hit maps
            // to the glyphs actually on screen
            int caretw = ctx.text_width(font, buf, cast(int) ctx.caret);
            int originx = left;
            if (originx + caretw > right)
                originx = right - caretw;
            size_t hit = mu_textbox_hit(ctx, font, buf, len, originx, ctx.mouse_pos.x);
            ctx.caret = hit;
            // a fresh press (without shift) drops the anchor; dragging keeps it
            if (ctx.mouse_pressed & MU_MOUSE_LEFT && shift == false)
                ctx.select_anchor = hit;
        }

        // handle text input, replacing any selection first
        size_t inlen = strlen(ctx.input_text.ptr);
        if (inlen > 0)
        {
            mu_textbox_erase_selection(ctx, buf, &len);
            if (mu_textbox_insert(ctx, buf, bufsz, &len, ctx.input_text.ptr, inlen))
                res |= MU_RES_CHANGE;
        }

        // clipboard: copy / cut / paste / select-all. These are only honored
        // while ctrl is held, so a backend can safely map c/x/v/a directly.
        if (ctrl && ctx.key_pressed & MU_KEY_SELECTALL)
        {
            ctx.select_anchor = 0;
            ctx.caret = len;
        }
        if (ctrl && ctx.key_pressed & (MU_KEY_COPY | MU_KEY_CUT) &&
            ctx.caret != ctx.select_anchor &&
            ctx.set_clipboard && password == false)
        {
            size_t lo = mu_min(ctx.caret, ctx.select_anchor);
            size_t hi = mu_max(ctx.caret, ctx.select_anchor);
            // hand over a nul-terminated view without disturbing buf permanently
            char saved = buf[hi];
            buf[hi] = '\0';
            ctx.set_clipboard(ctx, buf + lo);
            buf[hi] = saved;
            if (ctx.key_pressed & MU_KEY_CUT)
            {
                mu_textbox_erase_selection(ctx, buf, &len);
                res |= MU_RES_CHANGE;
            }
        }
        if (ctrl && ctx.key_pressed & MU_KEY_PASTE && ctx.get_clipboard)
        {
            const(char)* clip = ctx.get_clipboard(ctx);
            if (clip)
            {
                mu_textbox_erase_selection(ctx, buf, &len);
                if (mu_textbox_insert(ctx, buf, bufsz, &len, clip, strlen(clip)))
                    res |= MU_RES_CHANGE;
            }
        }

        // handle backspace: erase the selection, or the codepoint/word before the caret
        if (ctx.key_pressed & MU_KEY_BACKSPACE)
        {
            if (ctx.caret != ctx.select_anchor)
            {
                mu_textbox_erase_selection(ctx, buf, &len);
                res |= MU_RES_CHANGE;
            }
            else if (ctx.caret > 0)
            {
                size_t start = ctrl ? mu_word_prev(buf, ctx.caret)
                                    : mu_utf8_prev(buf, ctx.caret);
                memmove(buf + start, buf + ctx.caret, len - ctx.caret);
                len -= ctx.caret - start;
                ctx.caret = start;
                ctx.select_anchor = start;
                buf[len] = '\0';
                res |= MU_RES_CHANGE;
            }
        }

        // handle delete: erase the selection, or the codepoint/word after the caret
        if (ctx.key_pressed & MU_KEY_DELETE)
        {
            if (ctx.caret != ctx.select_anchor)
            {
                mu_textbox_erase_selection(ctx, buf, &len);
                res |= MU_RES_CHANGE;
            }
            else if (ctx.caret < len)
            {
                size_t end = ctrl ? mu_word_next(buf, ctx.caret, len)
                                  : mu_utf8_next(buf, ctx.caret, len);
                memmove(buf + ctx.caret, buf + end, len - end);
                len -= end - ctx.caret;
                buf[len] = '\0';
                res |= MU_RES_CHANGE;
            }
        }

        // caret movement. Without shift an existing selection collapses to the
        // edge we move toward; with shift the anchor stays put to extend it.
        if (ctx.key_pressed & MU_KEY_LEFT)
        {
            if (ctx.caret != ctx.select_anchor && shift == false)
                ctx.caret = mu_min(ctx.caret, ctx.select_anchor);
            else
                ctx.caret = ctrl ? mu_word_prev(buf, ctx.caret)
                                 : mu_utf8_prev(buf, ctx.caret);
        }
        if (ctx.key_pressed & MU_KEY_RIGHT)
        {
            if (ctx.caret != ctx.select_anchor && shift == false)
                ctx.caret = mu_max(ctx.caret, ctx.select_anchor);
            else
                ctx.caret = ctrl ? mu_word_next(buf, ctx.caret, len)
                                 : mu_utf8_next(buf, ctx.caret, len);
        }
        if (ctx.key_pressed & MU_KEY_HOME)
            ctx.caret = 0;
        if (ctx.key_pressed & MU_KEY_END)
            ctx.caret = len;
        // collapse the selection onto the caret unless it is being extended
        if (ctx.key_pressed & (MU_KEY_LEFT | MU_KEY_RIGHT | MU_KEY_HOME | MU_KEY_END) &&
            shift == false)
            ctx.select_anchor = ctx.caret;

        // handle return
        if (ctx.key_pressed & MU_KEY_RETURN)
        {
            mu_set_focus(ctx, 0);
            res |= MU_RES_SUBMIT;
        }
    }

    // mask the displayed text for password fields, without touching buf itself
    char[128] mask_buf = void;
    const(char)* draw_buf = buf;
    size_t draw_len = len;
    if (opt & MU_OPT_PASSWORD)
    {
        draw_len = mu_min(len, mask_buf.sizeof);
        memset(mask_buf.ptr, '*', draw_len);
        draw_buf = mask_buf.ptr;
    }

    // draw
    mu_draw_control_frame(ctx, id, r, MU_COLOR_BASE, opt);
    if (ctx.focus == id)
    {
        mu_Color color = ctx.style.colors[MU_COLOR_TEXT];
        int texth = ctx.text_height(font);
        // width from the start of the drawn text up to the caret; in password
        // mode the mask is one byte per source byte, so clamp into that range
        size_t caret_draw = opt & MU_OPT_PASSWORD ? mu_min(ctx.caret, draw_len) : ctx.caret;
        int caretw = ctx.text_width(font, draw_buf, cast(int) caret_draw);
        // rest at the left padding; scroll left only as far as needed to keep
        // the caret inside the box when the text overflows
        int textx = left;
        if (textx + caretw > right)
            textx = right - caretw;
        int texty = r.y + (r.h - texth) / 2;
        mu_push_clip_rect(ctx, r);
        // selection highlight, painted behind the text
        if (ctx.caret != ctx.select_anchor)
        {
            size_t lo = mu_min(ctx.caret, ctx.select_anchor);
            size_t hi = mu_max(ctx.caret, ctx.select_anchor);
            if (opt & MU_OPT_PASSWORD)
            {
                lo = mu_min(lo, draw_len);
                hi = mu_min(hi, draw_len);
            }
            int xlo = textx + ctx.text_width(font, draw_buf, cast(int) lo);
            int xhi = textx + ctx.text_width(font, draw_buf, cast(int) hi);
            mu_draw_rect(ctx, mu_Rect(xlo, texty, xhi - xlo, texth),
                ctx.style.colors[MU_COLOR_SELECTION]);
        }
        mu_draw_text(ctx, font, draw_buf, cast(int) draw_len, mu_Vec2(textx, texty), color);
        mu_draw_rect(ctx, mu_Rect(textx + caretw, texty, 1, texth), color);
        mu_pop_clip_rect(ctx);
    }
    else
    {
        mu_draw_control_text(ctx, draw_buf, r, MU_COLOR_TEXT, opt, cast(int) draw_len);
    }

    return res;
}

/// Place a shift-click text editing for number controls. 1 while value is being edited
/// as text.
int mu_number_textbox(mu_Context* ctx, mu_Real* value, mu_Rect r, mu_Id id)
{
    if (ctx.mouse_pressed == MU_MOUSE_LEFT &&
        ctx.key_down & MU_KEY_SHIFT &&
        ctx.hover == id)
    {
        ctx.number_edit = id;
        sprintf(ctx.number_edit_buf.ptr, MU_REAL_FMT, *value);
    }
    
    if (ctx.number_edit == id)
    {
        int res = mu_textbox_raw(
            ctx, ctx.number_edit_buf.ptr, (ctx.number_edit_buf).sizeof, id, r, 0);
        if (res & MU_RES_SUBMIT || ctx.focus != id)
        {
            *value = strtod(ctx.number_edit_buf.ptr, null);
            ctx.number_edit = 0;
        }
        else
        {
            return 1;
        }
    }
    
    return 0;
}

/// Place text box in the next cell, identified by the buf pointer. See
/// `mu_textbox_raw`.
int mu_textbox_ex(mu_Context* ctx, char* buf, int bufsz, int opt, int length = -1)
{
    mu_Id id = mu_get_id(ctx, &buf, buf.sizeof);
    mu_Rect r = mu_layout_next(ctx);
    return mu_textbox_raw(ctx, buf, bufsz, id, r, opt, length);
}

/// Place a slider for value in low to high, snapped to step unless 0, labeled with
/// printf fmt. `MU_RES_CHANGE` on change.
int mu_slider_ex(mu_Context* ctx, mu_Real* value, mu_Real low, mu_Real high,
    mu_Real step, const(char)* fmt, int opt)
{
    int res = 0;
    mu_Real last = *value, v = last;
    mu_Id id = mu_get_id(ctx, &value, value.sizeof); // out of a pointer? not mu_Real.sizeof?
    mu_Rect base = mu_layout_next(ctx);

    // handle text input mode
    if (mu_number_textbox(ctx, &v, base, id))
    {
        return res;
    }

    // handle normal mode
    mu_update_control(ctx, id, base, opt);

    // handle input
    if (ctx.focus == id &&
        (ctx.mouse_down | ctx.mouse_pressed) == MU_MOUSE_LEFT)
    {
        v = low + (ctx.mouse_pos.x - base.x) * (high - low) / base.w;
        if (step)
        {
            import core.stdc.math : floorf;
            v = floorf((v / step) + 0.5f) * step;
        }
    }
    
    // clamp and store value, update res
    *value = v = mu_clamp(v, low, high);
    if (last != v)
    {
        res |= MU_RES_CHANGE;
    }

    // draw base
    mu_draw_control_frame(ctx, id, base, MU_COLOR_BASE, opt);

    // draw thumb
    int w = ctx.style.thumb_size;
    int x = cast(int)((v - low) * (base.w - w) / (high - low));
    mu_Rect thumb = mu_Rect(base.x + x, base.y, w, base.h);
    mu_draw_control_frame(ctx, id, thumb, MU_COLOR_BUTTON, opt);

    // draw text
    char[MU_MAX_FMT] buf = void;
    sprintf(buf.ptr, fmt, v);
    mu_draw_control_text(ctx, buf.ptr, base, MU_COLOR_TEXT, opt);

    return res;
}

/// Creates a progress bar (extended version).
/// Pass a non-null color pointer to override the default fill color.
void mu_progress_ex(mu_Context* ctx, mu_Real value, mu_Real low, mu_Real high,
    const(char)* fmt, int opt, const(mu_Color)* color)
{
    mu_Real v = mu_clamp(value, low, high);
    mu_Rect base = mu_layout_next(ctx);

    // draw base
    if (!(opt & MU_OPT_NOFRAME))
    {
        mu_draw_frame(ctx, base, MU_COLOR_SCROLLBASE);
    }

    // draw fill
    int fill_w = cast(int)((v - low) * base.w / (high - low));
    if (fill_w > 0)
    {
        mu_Color fill = color ? *color : ctx.style.colors[MU_COLOR_SCROLLTHUMB];
        mu_draw_rect(ctx, mu_Rect(base.x, base.y, fill_w, base.h), fill);
    }

    // draw text
    if (fmt)
    {
        char[MU_MAX_FMT] buf = void;
        sprintf(buf.ptr, fmt, v);
        mu_draw_control_text(ctx, buf.ptr, base, MU_COLOR_TEXT, opt);
    }
}

/// Place a number field, dragging changes value by step per pixel, labeled with printf
/// fmt. `MU_RES_CHANGE` on change.
int mu_number_ex(mu_Context* ctx, mu_Real* value, mu_Real step,
    const(char)* fmt, int opt)
{
    char[MU_MAX_FMT] buf = void;
    int res = 0;
    mu_Id id = mu_get_id(ctx, &value, value.sizeof); // sizeof(value)
    mu_Rect base = mu_layout_next(ctx);
    mu_Real last = *value;

    // handle text input mode
    if (mu_number_textbox(ctx, value, base, id))
    {
        return res;
    }

    // handle normal mode
    mu_update_control(ctx, id, base, opt);

    // handle input
    if (ctx.focus == id && ctx.mouse_down == MU_MOUSE_LEFT)
    {
        *value += ctx.mouse_delta.x * step;
    }
    // set flag if value changed
    if (*value != last)
    {
        res |= MU_RES_CHANGE;
    }

    // draw base
    mu_draw_control_frame(ctx, id, base, MU_COLOR_BASE, opt);
    // draw text
    sprintf(buf.ptr, fmt, *value);
    mu_draw_control_text(ctx, buf.ptr, base, MU_COLOR_TEXT, opt);

    return res;
}

/// Place a dropdown picking one of item_count items into selected. `MU_RES_CHANGE` on
/// selection.
int mu_dropdown_ex(mu_Context* ctx, int* selected, const(char*)* items,
    int item_count, int opt)
{
    int res;
    mu_Id id = mu_get_id(ctx, &selected, selected.sizeof);
    mu_Rect r = mu_layout_next(ctx);
    mu_update_control(ctx, id, r, MU_OPT_TABSTOP);

    // draw trigger
    mu_draw_control_frame(ctx, id, r, MU_COLOR_BUTTON, opt);
    if (*selected >= 0 && *selected < item_count)
    {
        mu_Rect textr = mu_Rect(r.x, r.y, r.w - r.h, r.h);
        mu_draw_control_text(ctx, items[*selected], textr, MU_COLOR_TEXT, 0);
    }
    // dropdown arrow icon on right side
    mu_draw_icon(ctx, MU_ICON_EXPANDED,
        mu_Rect(r.x + r.w - r.h, r.y, r.h, r.h),
        ctx.style.colors[MU_COLOR_TEXT]);

    // scope the popup name to this widget
    mu_push_id(ctx, &selected, selected.sizeof);

    // handle click - open popup
    if (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id)
    {
        mu_Container* cnt = mu_get_container(ctx, "!dropdown");
        // position below the trigger
        cnt.rect = mu_Rect(r.x, r.y + r.h, r.w, 1);
        cnt.open = 1;
        ctx.hover_root = ctx.next_hover_root = cnt;
        mu_bring_to_front(ctx, cnt);
    }
    // keep it below the trigger every frame, since autosize gives it a zero
    // width on its first frame and mu_begin_window_ex then resets it to 0,0
    mu_Id pid = mu_get_id(ctx, cast(const(char)*) "!dropdown", 9);
    mu_Container* pcnt = mu_get_container2(ctx, pid, MU_OPT_CLOSED);
    if (pcnt && pcnt.open)
    {
        pcnt.rect.x = r.x;
        pcnt.rect.y = r.y + r.h;
        pcnt.rect.w = r.w;
    }

    // popup content, items flush with the popup edges and each other
    int padding = ctx.style.padding;
    ctx.style.padding = 0;
    int open = mu_begin_popup(ctx, "!dropdown");
    ctx.style.padding = padding;
    if (open)
    {
        int spacing = ctx.style.spacing;
        ctx.style.spacing = 0;
        mu_layout_row(ctx, 1, &r.w, 0);
        for (int i; i < item_count; i++)
        {
            if (mu_button(ctx, items[i]))
            {
                *selected = i;
                res |= MU_RES_CHANGE;
                // close the popup
                mu_get_current_container(ctx).open = 0;
            }
        }
        ctx.style.spacing = spacing;
        mu_end_popup(ctx);
    }

    mu_pop_id(ctx);
    return res;
}

/// Place a shared header and tree node control. `MU_RES_ACTIVE` while expanded.
int mu_header2(mu_Context* ctx, const(char)* label, int istreenode, int opt, int len = -1)
{
    if (len < 0) len = cast(int) strlen(label);
    mu_Rect r;
    int active, expanded;
    mu_Id id = mu_get_id(ctx, label, len);
    int idx = mu_pool_get(ctx, ctx.treenode_pool.ptr, MU_TREENODEPOOL_SIZE, id);
    int width = -1;
    mu_layout_row(ctx, 1, &width, 0);

    active = (idx >= 0);
    expanded = (opt & MU_OPT_EXPANDED) ? !active : active;
    r = mu_layout_next(ctx);
    mu_update_control(ctx, id, r, 0);

    // handle click
    active ^= (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id);

    // update pool ref
    if (idx >= 0)
    {
        if (active)
        {
            mu_pool_update(ctx, ctx.treenode_pool.ptr, idx);
        }
        else
        {
            memset(&ctx.treenode_pool[idx], 0, mu_PoolItem.sizeof);
        }
    }
    else if (active)
    {
        mu_pool_init(ctx, ctx.treenode_pool.ptr, MU_TREENODEPOOL_SIZE, id);
    }

    // draw
    if (istreenode)
    {
        if (ctx.hover == id)
        {
            ctx.mu_draw_frame(ctx, r, MU_COLOR_BUTTONHOVER);
        }
    }
    else
    {
        mu_draw_control_frame(ctx, id, r, MU_COLOR_BUTTON, 0);
    }
    mu_draw_icon(
        ctx, expanded ? MU_ICON_EXPANDED : MU_ICON_COLLAPSED,
        mu_Rect(r.x, r.y, r.h, r.h), ctx.style.colors[MU_COLOR_TEXT]);
    r.x += r.h - ctx.style.padding;
    r.w -= r.h - ctx.style.padding;
    mu_draw_control_text(ctx, label, r, MU_COLOR_TEXT, 0, len);

    return expanded ? MU_RES_ACTIVE : 0;
}

/// Place a collapsible header. `MU_RES_ACTIVE` while expanded, `MU_OPT_EXPANDED` starts
/// it expanded.
int mu_header_ex(mu_Context* ctx, const(char)* label, int opt, int len = -1)
{
    return mu_header2(ctx, label, 0, opt, len);
}

/// Start a tree node. While `MU_RES_ACTIVE`, emit children then call `mu_end_treenode`.
int mu_begin_treenode_ex(mu_Context* ctx, const(char)* label, int opt, int len = -1)
{
    int res = mu_header2(ctx, label, 1, opt, len);
    if (res & MU_RES_ACTIVE)
    {
        mu_get_layout(ctx).indent += ctx.style.indent;
        ctx.id_stack.push(ctx.last_id);
    }
    return res;
}

/// End a tree node begun with `mu_begin_treenode_ex`.
void mu_end_treenode(mu_Context* ctx)
{
    mu_get_layout(ctx).indent -= ctx.style.indent;
    mu_pop_id(ctx);
}

/// Rectangle r with x/y and w/h exchanged.
private mu_Rect mu_swap_rect(mu_Rect r)
{
    return mu_Rect(r.y, r.x, r.h, r.w);
}

/// Vector v with x and y exchanged.
private mu_Vec2 mu_swap_vec2(mu_Vec2 v)
{
    return mu_Vec2(v.y, v.x);
}

/// Draw and handle the scrollbar for cnt along one axis when content cs
/// overflows body b. Vertical bar goes right of b, horizontal bar below it.
private
void mu_scrollbar(mu_Context* ctx, mu_Container* cnt,
    mu_Rect b, mu_Vec2 cs, bool horizontal)
{
    // computed as a vertical bar, the horizontal one runs on swapped axes
    mu_Rect body_ = b;
    mu_Vec2 delta = ctx.mouse_delta;
    int* scroll = &cnt.scroll.y;
    if (horizontal)
    {
        b = mu_swap_rect(b);
        cs = mu_swap_vec2(cs);
        delta = mu_swap_vec2(delta);
        scroll = &cnt.scroll.x;
    }

    // only add scrollbar if content size is larger than body
    int maxscroll = cs.y - b.h;
    if (maxscroll <= 0 || b.h <= 0)
    {
        *scroll = 0;
        return;
    }

    mu_Id id = horizontal ?
        mu_get_id(ctx, cast(const(char)*) "!scrollbarx", 11) :
        mu_get_id(ctx, cast(const(char)*) "!scrollbary", 11);

    mu_Rect base = b;
    base.x = b.x + b.w;
    base.w = ctx.style.scrollbar_size;
    mu_Rect thumb = base;
    thumb.h = mu_max(ctx.style.thumb_size, base.h * b.h / cs.y);

    // handle input
    mu_update_control(ctx, id, horizontal ? mu_swap_rect(base) : base, 0);
    if (ctx.focus == id && ctx.mouse_down == MU_MOUSE_LEFT && base.h > thumb.h)
    {
        *scroll += delta.y * maxscroll / (base.h - thumb.h);
    }
    *scroll = mu_clamp(*scroll, 0, maxscroll);

    // draw base and thumb
    thumb.y += *scroll * (base.h - thumb.h) / maxscroll;
    if (horizontal)
    {
        base = mu_swap_rect(base);
        thumb = mu_swap_rect(thumb);
    }
    ctx.mu_draw_frame(ctx, base, MU_COLOR_SCROLLBASE);
    ctx.mu_draw_frame(ctx, thumb, MU_COLOR_SCROLLTHUMB);

    // mouse wheel scrolls this container while hovering its body
    if (mu_mouse_over(ctx, body_))
    {
        ctx.scroll_target = cnt;
    }
}

/// Add scrollbars to container as needed, shrinking body_ to fit them.
void mu_scrollbars(mu_Context* ctx, mu_Container* cnt, mu_Rect* body_)
{
    int sz = ctx.style.scrollbar_size;
    mu_Vec2 cs = cnt.content_size;
    cs.x += ctx.style.padding * 2;
    cs.y += ctx.style.padding * 2;
    mu_push_clip_rect(ctx, *body_);
    // resize body_ to make room for scrollbars
    if (cs.y > cnt.body_.h)
    {
        body_.w -= sz;
    }
    if (cs.x > cnt.body_.w)
    {
        body_.h -= sz;
    }
    mu_scrollbar(ctx, cnt, *body_, cs, false);
    mu_scrollbar(ctx, cnt, *body_, cs, true);
    mu_pop_clip_rect(ctx);
}
unittest
{
    extern(C) static int fake_width(mu_Font, const(char)*, int len) { return len < 0 ? 0 : len * 8; }
    extern(C) static int fake_height(mu_Font) { return 16; }

    mu_Context* ctx = new mu_Context;
    mu_init(ctx);
    ctx.text_width = &fake_width;
    ctx.text_height = &fake_height;

    // one frame of a 100x100 window holding a single w x h cell
    static mu_Container* frame(mu_Context* ctx, const(char)* name, int w, int h)
    {
        mu_begin(ctx);
        enum int OPT = MU_OPT_NOTITLE | MU_OPT_NORESIZE | MU_OPT_NOFRAME;
        assert(mu_begin_window_ex(ctx, name, mu_Rect(0, 0, 100, 100), OPT));
        mu_Container* cnt = mu_get_current_container(ctx);
        mu_layout_row(ctx, 1, &w, h);
        mu_layout_next(ctx);
        mu_end_window(ctx);
        mu_end(ctx);
        return cnt;
    }

    // content size comes from the previous frame, so settle first
    int pad2 = ctx.style.padding * 2;

    // wide content: x scroll clamps to the overflow, y stays 0
    frame(ctx, "wide", 300, 10);
    mu_Container* cnt = frame(ctx, "wide", 300, 10);
    cnt.scroll = mu_Vec2(1000, 1000);
    frame(ctx, "wide", 300, 10);
    assert(cnt.scroll.x == 300 + pad2 - 100);
    assert(cnt.scroll.y == 0);

    // tall content: y scroll clamps to the overflow, x stays 0
    frame(ctx, "tall", 50, 300);
    cnt = frame(ctx, "tall", 50, 300);
    cnt.scroll = mu_Vec2(1000, 1000);
    frame(ctx, "tall", 50, 300);
    assert(cnt.scroll.x == 0);
    assert(cnt.scroll.y == 300 + pad2 - 100);
}

/// Set up container's body with scrollbars (unless `MU_OPT_NOSCROLL`) and a padded
/// layout.
void mu_push_container_body(mu_Context* ctx, mu_Container* cnt, mu_Rect body_, int opt)
{
    if (~opt & MU_OPT_NOSCROLL)
    {
        mu_scrollbars(ctx, cnt, &body_);
    }
    mu_push_layout(ctx, mu_expand_rect(body_, -ctx.style.padding), cnt.scroll);
    cnt.body_ = body_;
}

//
// menubar ABI
//

/// Begins a horizontal menu bar, reserving a full-width row in the current
/// layout. Place `mu_begin_menu` titles between this and `mu_end_menubar`.
void mu_begin_menubar(mu_Context* ctx)
{
    int fill = -1;
    mu_layout_row(ctx, 1, &fill, mu_row_height(ctx));
    mu_Rect bar = mu_layout_next(ctx);
    ctx.mu_draw_frame(ctx, bar, MU_COLOR_TITLEBG);
    ctx.menubar_x = bar.x;
    ctx.menubar_y = bar.y;
    ctx.menubar_h = bar.h;
    ctx.in_menubar = 1;
}

/// Ends the menu bar started by `mu_begin_menubar`.
void mu_end_menubar(mu_Context* ctx)
{
    ctx.in_menubar = 0;
}

/// Shared `mu_begin_menu` (in_bar) and `mu_begin_submenu`. `MU_RES_ACTIVE`
/// while open, then emit items and call the matching end.
private
int mu_menu_begin(mu_Context* ctx, const(char)* label, int len, int in_bar)
{
    if (len < 0) len = cast(int) strlen(label);
    mu_Font font = ctx.style.font;
    int depth = ctx.menu_depth;
    mu_Id id = mu_get_id(ctx, label, len);
    mu_Rect r;

    if (in_bar)
    {
        // pack titles left-to-right, each sized to its text
        int tw = ctx.text_width(font, label, len);
        r = mu_Rect(ctx.menubar_x, ctx.menubar_y, tw + ctx.style.padding * 2, ctx.menubar_h);
        ctx.menubar_x += r.w;
    }
    else
    {
        // full-width row inside the parent menu
        int fill = -1;
        mu_layout_row(ctx, 1, &fill, 0);
        r = mu_layout_next(ctx);
    }

    mu_update_control(ctx, id, r, 0);

    int open = (ctx.menu_stack_len > depth && ctx.menu_stack[depth] == id);

    if (in_bar)
    {
        // click toggles this menu; hovering another title switches while open
        if (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id)
        {
            ctx.menu_consumed = 1;
            if (open)
            {
                ctx.menu_stack_len = 0;
                open = 0;
            }
            else
            {
                ctx.menu_stack[0] = id;
                ctx.menu_stack_len = 1;
                open = 1;
            }
        }
        else if (ctx.menu_stack_len > 0 && ctx.hover == id && open == false)
        {
            // switch top-level menu; applied next frame to avoid overlap
            ctx.menu_stack[0] = id;
            ctx.menu_stack_len = 1;
        }
    }
    else
    {
        // a press on a submenu title keeps the chain open
        if (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id)
        {
            ctx.menu_consumed = 1;
        }
        if (ctx.hover == id)
        {
            if (ctx.menu_stack_len > depth)
            {
                if (ctx.menu_stack[depth] == id)
                {
                    open = 1;
                }
                else
                {
                    // switch from a sibling submenu; applied next frame
                    ctx.menu_stack[depth] = id;
                    ctx.menu_stack_len = depth + 1;
                }
            }
            else
            {
                // nothing open at this depth yet: open immediately
                ctx.menu_stack[depth] = id;
                ctx.menu_stack_len = depth + 1;
                open = 1;
            }
        }
    }

    // draw the title / item
    if (open || ctx.hover == id || ctx.focus == id)
    {
        ctx.mu_draw_frame(ctx, r, MU_COLOR_BUTTONHOVER);
    }
    if (in_bar)
    {
        mu_draw_control_text(ctx, label, r, MU_COLOR_TEXT, MU_OPT_ALIGNCENTER, len);
    }
    else
    {
        mu_Rect textr = mu_Rect(r.x, r.y, r.w - r.h, r.h);
        mu_draw_control_text(ctx, label, textr, MU_COLOR_TEXT, 0, len);
        // right-pointing arrow marks a submenu
        mu_draw_icon(ctx, MU_ICON_COLLAPSED,
            mu_Rect(r.x + r.w - r.h, r.y, r.h, r.h),
            ctx.style.colors[MU_COLOR_TEXT]);
    }

    if (open == false)
    {
        return 0;
    }

    // open the popup container, scoped uniquely to this controller id
    mu_push_id(ctx, &id, id.sizeof);
    mu_Container* cnt = mu_get_container(ctx, cast(const(char)*) "!menu", 5);
    // update position and width every frame, but preserve the height computed by
    // MU_OPT_AUTOSIZE: mu_begin_root_container's hover test runs before autosize,
    // so forcing a fixed height here would break item hovering
    if (in_bar)
    {
        // drop down below the title
        cnt.rect.x = r.x;
        cnt.rect.y = r.y + r.h;
    }
    else
    {
        // cascade out to the right of the item, clear of the parent frame
        cnt.rect.x = r.x + r.w + ctx.style.padding;
        cnt.rect.y = r.y;
    }
    cnt.rect.w = ctx.style.menu_width;
    cnt.open = 1;
    mu_bring_to_front(ctx, cnt);

    enum int MENU_OPT = MU_OPT_AUTOSIZE | MU_OPT_NORESIZE |
        MU_OPT_NOSCROLL | MU_OPT_NOTITLE | MU_OPT_CLOSED;
    if (mu_begin_window_ex(ctx, cast(const(char)*) "!menu", cnt.rect, MENU_OPT, 5) == 0)
    {
        mu_pop_id(ctx);
        return 0;
    }

    // a press on empty popup space keeps the chain open
    if (ctx.mouse_pressed && ctx.hover_root == cnt)
    {
        ctx.menu_consumed = 1;
    }

    ctx.menu_depth = depth + 1;
    return MU_RES_ACTIVE;
}

/// Shared end of `mu_end_menu` and `mu_end_submenu`.
private
void mu_menu_end(mu_Context* ctx)
{
    ctx.menu_depth--;
    mu_end_window(ctx);
    mu_pop_id(ctx);
}

/// Begins a top-level menu in the menu bar. Returns nonzero while the menu is
/// open; emit items/submenus and finish with `mu_end_menu`.
int mu_begin_menu(mu_Context* ctx, const(char)* label, int len = -1)
{
    return mu_menu_begin(ctx, label, len, 1);
}

/// Ends the menu started by `mu_begin_menu`.
void mu_end_menu(mu_Context* ctx)
{
    mu_menu_end(ctx);
}

/// Begins a nested submenu inside an open menu. Same contract as `mu_begin_menu`.
int mu_begin_submenu(mu_Context* ctx, const(char)* label, int len = -1)
{
    return mu_menu_begin(ctx, label, len, 0);
}

/// Ends the submenu started by `mu_begin_submenu`.
void mu_end_submenu(mu_Context* ctx)
{
    mu_menu_end(ctx);
}

/// A clickable menu entry with an optional right-aligned shortcut label and
/// leading icon. Pass `MU_OPT_NOINTERACT` in `opt` to disable it. Returns
/// `MU_RES_SUBMIT` when activated by mouse or the return key.
int mu_menu_item_ex(mu_Context* ctx, const(char)* label,
    const(char)* shortcut, int icon, int opt, int len = -1)
{
    if (len < 0 && label) len = cast(int) strlen(label);
    int depth = ctx.menu_depth;
    int res = 0;
    mu_Id id = label ?
        mu_get_id(ctx, label, len) :
        mu_get_id(ctx, &icon, icon.sizeof);
    int fill = -1;
    mu_layout_row(ctx, 1, &fill, 0);
    mu_Rect r = mu_layout_next(ctx);
    mu_update_control(ctx, id, r, opt);

    // moving onto a plain item collapses any submenu opened from this menu
    if (ctx.hover == id && ctx.menu_stack_len > depth)
    {
        ctx.menu_stack_len = depth;
    }

    // handle activation
    if (ctx.mouse_pressed == MU_MOUSE_LEFT && ctx.focus == id)
    {
        res |= MU_RES_SUBMIT;
    }
    if (ctx.focus == id && ctx.key_pressed & MU_KEY_RETURN)
    {
        res |= MU_RES_SUBMIT;
    }
    if (res & MU_RES_SUBMIT)
    {
        ctx.menu_consumed = 1;
        ctx.menu_stack_len = 0;   // activating an item closes the whole chain
    }

    // draw
    if (ctx.hover == id || ctx.focus == id)
    {
        ctx.mu_draw_frame(ctx, r, MU_COLOR_BUTTONHOVER);
    }
    mu_Rect textr = r;
    if (icon)
    {
        mu_draw_icon(ctx, icon, mu_Rect(r.x, r.y, r.h, r.h),
            ctx.style.colors[MU_COLOR_TEXT]);
        textr.x += r.h;
        textr.w -= r.h;
    }
    if (label)
    {
        mu_draw_control_text(ctx, label, textr, MU_COLOR_TEXT, opt, len);
    }
    if (shortcut)
    {
        mu_draw_control_text(ctx, shortcut, r, MU_COLOR_TITLETEXT, MU_OPT_ALIGNRIGHT);
    }
    return res;
}

/// A plain clickable menu entry. Returns `MU_RES_SUBMIT` when activated.
int mu_menu_item(mu_Context* ctx, const(char)* label, int len = -1)
{
    return mu_menu_item_ex(ctx, label, null, 0, 0, len);
}

/// Draws a horizontal separator line across the current menu.
void mu_menu_separator(mu_Context* ctx)
{
    int fill = -1;
    mu_layout_row(ctx, 1, &fill, ctx.style.padding * 2);
    mu_Rect r = mu_layout_next(ctx);
    mu_draw_rect(ctx, mu_Rect(r.x, r.y + r.h / 2, r.w, 1),
        ctx.style.colors[MU_COLOR_BORDER]);
}

/// Begin a root container container, emitting its head JUMP, tracking hover and
/// resetting clipping.
void mu_begin_root_container(mu_Context* ctx, mu_Container* cnt)
{
    ctx.container_stack.push(cnt);
    // push container to roots list and push head command
    ctx.root_list.push(cnt);
    cnt.head_idx = mu_push_jump(ctx, -1);
    // set as hover root if the mouse is overlapping this container and it has a
    // higher zindex than the current hover root
    if (rect_overlaps_vec2(cnt.rect, ctx.mouse_pos) &&
        (!ctx.next_hover_root || cnt.zindex > ctx.next_hover_root.zindex))
    {
        ctx.next_hover_root = cnt;
    }
    // clipping is reset here in case a root-container is made within
    // another root-containers's begin/end block; this prevents the inner
    // root-container being clipped to the outer
    ctx.clip_stack.push(unclipped_rect);
}

/// End the current root container, emitting its tail JUMP.
void mu_end_root_container(mu_Context* ctx)
{
    // push tail 'goto' jump command and set head 'skip' command. the final steps
    // on initing these are done in mu_end()
    mu_Container* cnt = mu_get_current_container(ctx);
    cnt.tail_idx = mu_push_jump(ctx, -1);
    ctx.command_list.items[cnt.head_idx].jump.dst_idx = cast(int)ctx.command_list.idx;
    // pop base clip rect and container
    mu_pop_clip_rect(ctx);
    mu_pop_container(ctx);
}

/// Window titled title, placed at rect on first use. `MU_RES_ACTIVE` while
/// open, then call `mu_end_window`.
int mu_begin_window_ex(mu_Context* ctx, const(char)* title, mu_Rect rect, int opt, int len = -1)
{
    if (len < 0) len = cast(int) strlen(title);
    mu_Rect body_;
    mu_Id id = mu_get_id(ctx, title, len);
    mu_Container* cnt = mu_get_container2(ctx, id, opt);
    if (!cnt || !cnt.open)
    {
        return 0;
    }
    ctx.id_stack.push(id);

    if (cnt.rect.w == 0)
    {
        cnt.rect = rect;
    }
    mu_begin_root_container(ctx, cnt);
    rect = body_ = cnt.rect;

    // draw frame
    if (~opt & MU_OPT_NOFRAME)
    {
        ctx.mu_draw_frame(ctx, rect, MU_COLOR_WINDOWBG);
    }

    // do title bar
    if (~opt & MU_OPT_NOTITLE)
    {
        mu_Rect tr = rect;
        tr.h = mu_title_height(ctx);
        ctx.mu_draw_frame(ctx, tr, MU_COLOR_TITLEBG);

        // do title text
        if (~opt & MU_OPT_NOTITLE)
        {
            mu_Id id3 = mu_get_id(ctx, cast(const(char)*)"!title", 6);
            mu_update_control(ctx, id3, tr, opt);
            mu_draw_control_text(ctx, title, tr, MU_COLOR_TITLETEXT, opt, len);
            if (id3 == ctx.focus && ctx.mouse_down == MU_MOUSE_LEFT)
            {
                cnt.rect.x += ctx.mouse_delta.x;
                cnt.rect.y += ctx.mouse_delta.y;
            }
            body_.y += tr.h;
            body_.h -= tr.h;
        }

        // do `close` button
        if (~opt & MU_OPT_NOCLOSE)
        {
            mu_Id id1 = mu_get_id(ctx, cast(const(char)*)"!close", 6);
            mu_Rect r = mu_Rect(tr.x + tr.w - tr.h, tr.y, tr.h, tr.h);
            tr.w -= r.w;
            mu_draw_icon(ctx, MU_ICON_CLOSE, r, ctx.style.colors[MU_COLOR_TITLETEXT]);
            mu_update_control(ctx, id1, r, opt);
            if (ctx.mouse_pressed == MU_MOUSE_LEFT && id1 == ctx.focus)
            {
                cnt.open = 0;
            }
        }
    }

    mu_push_container_body(ctx, cnt, body_, opt);

    // do `resize` handle
    if (~opt & MU_OPT_NORESIZE)
    {
        int sz = mu_title_height(ctx);
        mu_Id id2 = mu_get_id(ctx, cast(const(char)*)"!resize", 7);
        mu_Rect r = mu_Rect(rect.x + rect.w - sz, rect.y + rect.h - sz, sz, sz);
        mu_update_control(ctx, id2, r, opt);
        if (id2 == ctx.focus && ctx.mouse_down == MU_MOUSE_LEFT)
        {
            cnt.rect.w = mu_max(96, cnt.rect.w + ctx.mouse_delta.x);
            cnt.rect.h = mu_max(64, cnt.rect.h + ctx.mouse_delta.y);
        }
    }

    // resize to content size
    if (opt & MU_OPT_AUTOSIZE)
    {
        mu_Rect r = mu_get_layout(ctx).body_;
        cnt.rect.w = cnt.content_size.x + (cnt.rect.w - r.w);
        cnt.rect.h = cnt.content_size.y + (cnt.rect.h - r.h);
    }

    // close if this is a popup window and elsewhere was clicked
    if (opt & MU_OPT_POPUP && ctx.mouse_pressed && ctx.hover_root != cnt)
    {
        cnt.open = 0;
    }

    mu_push_clip_rect(ctx, cnt.body_);
    return MU_RES_ACTIVE;
}

/// End a window begun with `mu_begin_window_ex`.
void mu_end_window(mu_Context* ctx)
{
    mu_pop_clip_rect(ctx);
    mu_end_root_container(ctx);
}

/// Open popup name at the mouse cursor.
void mu_open_popup(mu_Context* ctx, const(char)* name, int len = -1)
{
    mu_Container* cnt = mu_get_container(ctx, name, len);  // len default propagates
    // set as hover root so popup isn't closed in begin_window_ex()
    ctx.hover_root = ctx.next_hover_root = cnt;
    // position at mouse cursor, open and bring-to-front
    cnt.rect = mu_Rect(ctx.mouse_pos.x, ctx.mouse_pos.y, 1, 1);
    cnt.open = 1;
    mu_bring_to_front(ctx, cnt);
}

/// Autosized popup name, closed by clicking elsewhere. Nonzero while open, then
/// call `mu_end_popup`.
int mu_begin_popup(mu_Context* ctx, const(char)* name, int len = -1)
{
    return mu_begin_window_ex(ctx, name, mu_Rect(0, 0, 0, 0),
        MU_OPT_POPUP | MU_OPT_AUTOSIZE | MU_OPT_NORESIZE |
        MU_OPT_NOSCROLL | MU_OPT_NOTITLE | MU_OPT_CLOSED, len);
}

/// End a popup begun with `mu_begin_popup`.
void mu_end_popup(mu_Context* ctx)
{
    mu_end_window(ctx);
}

/// Place scrollable panel name in the next cell. Returns its container, finish with
/// `mu_end_panel`.
mu_Container* mu_begin_panel_ex(mu_Context* ctx, const(char)* name, int opt, int len = -1)
{
    if (len < 0) len = cast(int) strlen(name);
    mu_Container* cnt;
    mu_push_id(ctx, name, len);
    cnt = mu_get_container2(ctx, ctx.last_id, opt);
    cnt.rect = mu_layout_next(ctx);
    if (~opt & MU_OPT_NOFRAME)
    {
        ctx.mu_draw_frame(ctx, cnt.rect, MU_COLOR_PANELBG);
    }
    ctx.container_stack.push(cnt);
    mu_push_container_body(ctx, cnt, cnt.rect, opt);
    mu_push_clip_rect(ctx, cnt.body_);
    return cnt;
}

/// End a panel begun with `mu_begin_panel_ex`.
void mu_end_panel(mu_Context* ctx)
{
    mu_pop_clip_rect(ctx);
    mu_pop_container(ctx);
}

//
// D string overloads
//
// These are extern(D) and allocation-free: they just forward a pointer and a
// length to the C API, so they are available in BetterC too.

extern (D):

private int slen(string s) { return cast(int) s.length; }
private const(char)* sptr(string s) { return s.length ? s.ptr : "".ptr; }

/// Center a text button. `MU_RES_SUBMIT` on click or Return.
int mu_button(mu_Context* ctx, string label)
{
    return mu_button_ex(ctx, sptr(label), 0, MU_OPT_ALIGNCENTER, slen(label));
}

/// D string overload of `mu_button_ex`.
int mu_button_ex(mu_Context* ctx, string label, int icon, int opt)
{
    return mu_button_ex(ctx, sptr(label), icon, opt, slen(label));
}

/// D string overload of `mu_checkbox`.
int mu_checkbox(mu_Context* ctx, string label, int* state)
{
    return mu_checkbox(ctx, sptr(label), state, slen(label));
}

/// D string overload of `mu_text`.
void mu_text(mu_Context* ctx, string text)
{
    mu_text(ctx, sptr(text), slen(text));
}

/// D string overload of `mu_label`.
void mu_label(mu_Context* ctx, string text)
{
    mu_label(ctx, sptr(text), slen(text));
}

/// Collapsible header, collapsed at start. `MU_RES_ACTIVE` while expanded.
int mu_header(mu_Context* ctx, string label)
{
    return mu_header_ex(ctx, sptr(label), 0, slen(label));
}

/// D string overload of `mu_header_ex`.
int mu_header_ex(mu_Context* ctx, string label, int opt)
{
    return mu_header_ex(ctx, sptr(label), opt, slen(label));
}

/// Tree node, collapsed at start. While `MU_RES_ACTIVE`, emit children then
/// call `mu_end_treenode`.
int mu_begin_treenode(mu_Context* ctx, string label)
{
    return mu_begin_treenode_ex(ctx, sptr(label), 0, slen(label));
}

/// D string overload of `mu_begin_treenode_ex`.
int mu_begin_treenode_ex(mu_Context* ctx, string label, int opt)
{
    return mu_begin_treenode_ex(ctx, sptr(label), opt, slen(label));
}

/// Window titled title with default options. See `mu_begin_window_ex`.
int mu_begin_window(mu_Context* ctx, string title, mu_Rect rect)
{
    return mu_begin_window_ex(ctx, sptr(title), rect, 0, slen(title));
}

/// D string overload of `mu_begin_window_ex`.
int mu_begin_window_ex(mu_Context* ctx, string title, mu_Rect rect, int opt)
{
    return mu_begin_window_ex(ctx, sptr(title), rect, opt, slen(title));
}

/// Panel name with default options. See `mu_begin_panel_ex`.
mu_Container* mu_begin_panel(mu_Context* ctx, string name)
{
    return mu_begin_panel_ex(ctx, sptr(name), 0, slen(name));
}

/// D string overload of `mu_begin_panel_ex`.
mu_Container* mu_begin_panel_ex(mu_Context* ctx, string name, int opt)
{
    return mu_begin_panel_ex(ctx, sptr(name), opt, slen(name));
}

/// D string overload of `mu_get_container`.
mu_Container* mu_get_container(mu_Context* ctx, string name)
{
    return mu_get_container(ctx, sptr(name), slen(name));
}

/// D string overload of `mu_open_popup`.
void mu_open_popup(mu_Context* ctx, string name)
{
    mu_open_popup(ctx, sptr(name), slen(name));
}

/// D string overload of `mu_begin_popup`.
int mu_begin_popup(mu_Context* ctx, string name)
{
    return mu_begin_popup(ctx, sptr(name), slen(name));
}

/// D string overload of `mu_begin_menu`.
int mu_begin_menu(mu_Context* ctx, string label)
{
    return mu_begin_menu(ctx, sptr(label), slen(label));
}

/// D string overload of `mu_begin_submenu`.
int mu_begin_submenu(mu_Context* ctx, string label)
{
    return mu_begin_submenu(ctx, sptr(label), slen(label));
}

/// D string overload of `mu_menu_item`.
int mu_menu_item(mu_Context* ctx, string label)
{
    return mu_menu_item(ctx, sptr(label), slen(label));
}

/// D string overload of `mu_menu_item_ex`, empty shortcut for none.
int mu_menu_item_ex(mu_Context* ctx, string label, string shortcut, int icon, int opt)
{
    return mu_menu_item_ex(ctx, sptr(label), shortcut.length ? sptr(shortcut) : null,
        icon, opt, slen(label));
}

/// D string overload of `mu_input_text`.
void mu_input_text(mu_Context* ctx, string text)
{
    mu_input_text(ctx, sptr(text), slen(text));
}

/// D string overload of `mu_draw_text`.
void mu_draw_text(mu_Context* ctx, mu_Font font, string str,
    mu_Vec2 pos, mu_Color color)
{
    mu_draw_text(ctx, font, sptr(str), slen(str), pos, color);
}

/// D string overload of `mu_draw_control_text`.
void mu_draw_control_text(mu_Context* ctx, string str, mu_Rect rect,
    int colorid, int opt)
{
    mu_draw_control_text(ctx, sptr(str), rect, colorid, opt, slen(str));
}

//
// Format-string overloads: fmt is forwarded to C sprintf, so it needs a
// nul-terminated copy. We have the length, so a bounded stack copy avoids the
// GC (toStringz) and keeps these available in BetterC. The underlying calls
// consume fmt synchronously (straight into sprintf), so the caller's buffer
// outlives the use.
//

/// Copies a D string into a caller-owned buffer and nul-terminates it,
/// truncating if it doesn't fit. Returns the buffer pointer.
private const(char)* sfmt(string fmt, char[] buf)
{
    if (buf.length == 0) return "".ptr;            // nowhere to write, incl. nul
    size_t n = mu_min(fmt.length, buf.length - 1); // guarded: buf.length >= 1
    if (n > 0) memcpy(buf.ptr, fmt.ptr, n);        // skip: fmt.ptr may be null
    buf[n] = '\0';
    return buf.ptr;
}

unittest
{
    import core.stdc.string : strcmp, strlen;

    char[8] buf = void;
    assert(strcmp(sfmt("%.2f", buf), "%.2f") == 0); // fits, verbatim
    assert(strlen(sfmt("aaaaaaaaaa", buf)) == buf.length - 1); // truncated + nul

    // empty and null formats yield an empty string, not a crash
    assert(strcmp(sfmt("", buf), "") == 0);
    string z;
    assert(strcmp(sfmt(z, buf), "") == 0);

    // a zero-length buffer is handled without underflowing buf.length - 1
    char[0] none;
    assert(strlen(sfmt("x", none)) == 0);
}

/// D string overload of `mu_slider_ex`, fmt cut to `MU_MAX_FMT` bytes.
int mu_slider_ex(mu_Context* ctx, mu_Real* value, mu_Real low, mu_Real high,
    mu_Real step, string fmt, int opt)
{
    char[MU_MAX_FMT] fbuf = void;
    return mu_slider_ex(ctx, value, low, high, step, sfmt(fmt, fbuf), opt);
}

/// D string overload of `mu_number_ex`, fmt cut to `MU_MAX_FMT` bytes.
int mu_number_ex(mu_Context* ctx, mu_Real* value, mu_Real step,
    string fmt, int opt)
{
    char[MU_MAX_FMT] fbuf = void;
    return mu_number_ex(ctx, value, step, sfmt(fmt, fbuf), opt);
}

/// D string overload of `mu_progress_ex`, fmt cut to `MU_MAX_FMT` bytes.
void mu_progress_ex(mu_Context* ctx, mu_Real value, mu_Real low, mu_Real high,
    string fmt, int opt, const(mu_Color)* color)
{
    char[MU_MAX_FMT] fbuf = void;
    mu_progress_ex(ctx, value, low, high, sfmt(fmt, fbuf), opt, color);
}
