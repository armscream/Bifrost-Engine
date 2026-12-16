# BF_UI · CalcUI integration review and hardening plan

Status of the `Engine/src/Modules/BF_UI` adapter (CalcUI-backed retained UI)
and the `BF_GPU` overlay it feeds, plus the work being done to close the
largest gaps.

See also: `Plans/Bifrost_GPU_Renderer_Plan.md` (renderer), `Engine/src/Modules/BF_UI/README.md`.

---

## Architecture at a glance

```
BF_GPU.Window (SDL3 pump)
  ├─ BF_Input raw ring        ← keyboard / buttons / quit
  └─ BF_GPU.UIInput ring      ← pointer / wheel / text / keys / resize

BF_UI.Input   .PreUpdate   drain UIInput → CalcUI Handle_Events
BF_UI.Frame   .PreRender   CalcUI GUI.Frame → pack vertices → BF_GPU.UI.submit
BF_GPU Render_Extract/Upload/Submit → UI overlay pass
```

- CalcUI owns the retained tree, layout, text, atlas and draw list.
- `BF_UI/Backend.odin` converts CalcUI's draw list to the fixed ABI in
  `Engine/src/Core/ui_draw.odin` and calls the `BF_GPU.UI` service.
- `BF_GPU/UI_Draw.odin` retains the frame; `BF_GPU/UI_Render.odin` records
  the Vulkan overlay pass.
- `BF_Editor` is the first consumer.

---

## Performance findings

1. **Idle UI is not idle.**
   `bf_ui_context_frame` calls `GUI.Frame` every render frame. CalcUI offers
   `GUI_Needs_Frame` but BF_UI never uses it, so the update/layout/access
   passes run even when nothing changed. `bf_ui_backend_submit` also
   re-packs every vertex with `pack_vertex` and copies indices/commands
   unconditionally, even when `dl.revision` is unchanged; BF_GPU's revision
   fast path then discards that work.

2. **Three copies of the draw list.**
   CalcUI `Draw_List` (unpacked) → BF_UI packed buffer → BF_GPU retained
   buffer. At least one copy can be removed by caching the packed buffer by
   `(revision, viewport)` and skipping the re-pack.

3. **Full-buffer re-upload on every visual change.**
   `vulkan_ui_upload_frame` re-copies the whole vertex/index buffer whenever
   the revision changes. Hover, caret blink, animations and scrolling all
   bump the revision. CalcUI computes `partial` and `dirty_rect`; the overlay
   now uses them for a scissor, but CalcUI disables `partial` for a transparent
   root, so the full re-upload remains. A retained offscreen UI layer would be
   needed to make partial repaint useful.

4. **Separate Vulkan pass + transitions.**
   `render_pass_ui` is appended after the composite pass and does LOAD/STORE
   plus colour-attachment transitions in and out. It could be folded into a
   later pass. `gpu_ui_frame_valid()` stays true forever after the first
   submit, so an empty UI still records a pass.

5. **Synchronous texture uploads.**
   `ui_upload_texture` submits and waits per texture create, stalling the
   render thread. `vma.FlushAllocation(..., 0, WHOLE_SIZE)` flushes the whole
   allocation rather than the written range.

6. **Duplicate CPU texture memory.**
   CalcUI's atlas keeps its page pixels and `GPU_UI_State.textures` keeps a
   second full copy for partial updates.

7. **Smaller costs.**
   - `bf_ui_context_get_stats` scans every widget slot.
   - `system_input` drains at most 64 events per frame into a stack array.
   - `ui_ensure_buffer` grows by 1.5× and reallocates/destroys.

**Status (after Wave 5):** 1 and 2 are fixed by idle gating plus the pack
cache (§2); 5 and 6 by the queued/batched upload path (§11); 4 by the
composite merge and the `gpu_ui_frame_drawable` gate (§12); 3 by the retained
offscreen layer (§14) with partial repaint enabled by CalcUI's transparent-root
opt-in (§17). **Status (after Wave 8):** the item-7 costs are fixed in §25 and
the frame-buffer flushes now cover only the written range.

---

## Implementation / architecture gaps

1. **No input arbitration.**
   Keyboard events go to both the UI ring and BF_Input. There is no
   "UI consumed this" signal, so typing in a text box or pressing a key can
   still trigger game actions. Every context sees the same event stream, so
   with two contexts both react to one click.

2. **Floating / detached panels are dropped.**
   `bf_ui_backend_submit_target` warns once and returns, and
   `bf_ui_context_frame` only submits `gui.draw`, never `gui.floats`. CalcUI's
   docking/floating system is based on floats, so detached panels and panel
   tear-off cannot render.

3. **Missing platform services.**
   BF_UI implements the `GUI.Backend` vtable but not `App_Platform`:
   no cursor changes, no clipboard copy/paste, no IME editing events,
   no `open_url`, no accessibility (`Access_Register`).

4. **Event-model gaps.**
   - Key repeats are dropped by the window pump, and CalcUI does not
     synthesise them, so holding Backspace/arrows in a text box stops after
     one key.
   - No focus-lost or mouse-leave handling: a drag released outside the
     window can leave a widget active, and held modifiers are not cleared.
   - No pixel-size / DPI-change handling; BF_Editor hard-codes `scale = 1`.
   - `bf_ui_key` maps only A–Z, 0–9 and a few keys; no function keys/Insert.

5. **Multi-context semantics are undefined.**
   Contexts live in a module-global list with no window association and no
   targeted input. `bf_ui_context_resize` does not update
   `ctx.settings.width/height`.

6. **BF_Editor duplicates BF_UI/CalcUI.**
   `BF_Editor` imports the whole `BF_UI` package (and CalcUI), so the adapter
   is compiled into both DLLs. The service-only boundary is broken.

7. **ABI robustness / lifecycle.**
   - The `#assert`s check size/align but not field offsets.
   - `frame_begin` / `frame_end` are not a real begin/end pair.
   - A missing `BF_GPU.UI` service is only logged once.
   - `UI_MAX_TEXTURES = 64` is a hard cap.
   - **Status (after Wave 8):** fixed in §23–§24.

8. **Stale docs / dependency.**
   The BF_UI README describes the overlay pass as "the next step"; `BF_Input`
   is listed as a dependency but input comes from `BF_GPU.UIInput`.

9. **Backdrop blur is unsupported.**
   `supports_backdrop_blur = false`, so CalcUI glass panels degrade to a flat
   fill.

---

## Usability findings

**End-user**

- No cursor feedback over interactive widgets or resize handles.
- No clipboard or IME; text editing is second-class.
- No accessibility tree.
- No floating/docked windows.
- UI interactions can leak into gameplay.
- Key repeat does not work; drags can get stuck on pointer leave; focus loss
  does not reset modifier state.
- No DPI awareness; UI is small/blurry on scaled displays.
- Links do nothing; glass/blur panels look wrong.

**Developer**

- Editors must hand-place widgets with `Offset`s; no higher-level form helper
  is exposed. (Wave 17 adds `make_form` / `form_row` for rows of labelled
  controls.)
- No service-level widget API, so consumers link CalcUI types directly.
- No query for "does the UI want this pointer/keyboard event".
- No debug surface for frame stats.
- Multi-context use is effectively single-context.

---

## Prioritised fixes (this wave)

| # | Item | Status |
|---|------|--------|
| 1 | Input capture: `UI_Wants_Pointer` / `UI_Wants_Keyboard`; BF_Input honours it | done |
| 2 | Idle gating (`GUI_Needs_Frame`) + packed-buffer cache | done |
| 3 | Forward key repeats; handle focus-lost and mouse-leave; mouse capture on drag | done |
| 4 | Cursor, clipboard, and real DPI/scale wiring | done |
| 5 | Service-only BF_Editor; render CalcUI floats into the main overlay | done |

### 1. Input capture

- `Core.UI_Input_Source_ABI` gains `set_capture(instance, wants_pointer, wants_keyboard)`.
- BF_UI computes the state after each `.PreUpdate` from `g.hot` (not the root),
  `g.active`, `g.drag.active`, `g.resize.active`, `g.slider_active` and
  `g.focused`, ORs it across contexts, and publishes it to BF_GPU.
- BF_GPU suppresses `Raw_Input_Event` keyboard delivery to BF_Input while the
  keyboard is captured. (Mouse buttons/motion are not currently routed to
  BF_Input by the window pump; the flag is published for future use.)

### 2. Idle gating + pack cache

- `bf_ui_context_frame` still ticks time, then skips `GUI.Frame` and submission
  when `submitted_once && !GUI_Needs_Frame && !clipboard.dirty`.
- `BF_UI_Backend` remembers `(revision, width, height, scale, float_count)` and
  reuses the packed buffers when nothing changed.

### 3. Repeats, focus, mouse leave

- The window pump forwards `Key_Down` repeats to the UI ring (BF_Input still
  filters them), so text-box editing repeats.
- `WINDOW_FOCUS_LOST` produces a UI `Focus_Lost`: held buttons are released,
  modifiers cleared, hover cleared. `WINDOW_MOUSE_LEAVE` produces a `Mouse_Leave`
  that clears hover when no button is held.
- `SDL_CaptureMouse(true/false)` around button down/up keeps drags alive outside
  the window (matching CalcUI's SDL platform).

### 4. Cursor, clipboard, scale

- `Core.UI_Input_Source_ABI` gains `display_scale`, `window_size`, `set_cursor`,
  `get_clipboard`, `set_clipboard`.
- BF_GPU implements them with SDL (`GetWindowPixelDensity`, `GetWindowSize`,
  `CreateSystemCursor`/`SetCursor`, `Get/SetClipboardText`).
- BF_UI syncs the GUI clipboard both ways around event handling (pull on a key
  event, push when `clipboard.dirty`), applies the cursor after each frame, and
  re-applies the scale when the pixel density changes. A context with an
  explicit `scale > 0` keeps that scale; `scale <= 0` follows the window.

### 5. Service-only editor + floats

- The BF_UI service ABI moved to `Core/ui_service.odin` (`UI_Service`,
  `UI_Context_Settings`, `UI_Stats`, `UI_SERVICE_NAME`) so consumers do not
  import the BF_UI package. A `get_gui` entry returns the `^GUI.GUI` as `rawptr`.
- `BF_Editor` now uses `Core.UI_Service` + `get_gui`; it no longer compiles the
  BF_UI adapter into its DLL. (It still imports CalcUI's `GUI` to build widgets;
  a widget-facade service remains future work.)
- `bf_ui_backend_submit_composite` packs `gui.draw` followed by every
  `gui.floats[i].draw`, offsetting positions/bounds and rebasing index offsets,
  so detached/docked panels render in the main overlay instead of being dropped.

## Wave 2 (next items)

| # | Item | Status |
|---|------|--------|
| 6 | IME editing events and candidate area | done |
| 7 | Accessibility bridge (`Access_Register` / `Access_Install`) | done |
| 8 | `open_url` for link buttons | done |
| 9 | Key mapping for Insert and F1–F12 | done |
| 10 | Partial redraw from `dl.partial` / `dl.dirty_rect` | investigated — not applicable to the transparent overlay |

### 6. IME

- `Core.UI_Input_Event` gains `Ime_Editing` plus `ime_start` / `ime_length`.
- BF_GPU forwards `SDL_EVENT_TEXT_EDITING` to the UI ring; BF_UI turns it into
  CalcUI's `Ime_Editing_Event` (and CalcUI frees the cloned text).
- `UI_Input_Source_ABI` gains `set_text_input_area`; BF_UI positions the
  candidate window under the focused text widget (`SDL_SetTextInputArea`) and
  clears it when nothing accepts text.

### 7. Accessibility

- BF_UI calls `GUI.Access_Register()` once at module registration and
  `GUI.Access_Install(g, window)` after each context's GUI is created; the
  window comes from the new `window_handle` entry on `UI_Input_Source_ABI`.
- `GUI.Access_Apply_Actions(g)` runs after each event dispatch so screen-reader
  actions apply to the tree.

### 8. `open_url`

- The BF_UI backend now sets `GUI.Backend.open_url`, which calls the
  `open_url` entry on `UI_Input_Source_ABI`; BF_GPU implements it with
  `SDL_OpenURL`.

### 9. Keys

- CalcUI's `Key` enum gains `Insert` and `F1`–`F12`; its SDL platform mapping
  is updated to match. BF_UI maps SDL scancodes 73 and 58–69 onto them.

### 10. Partial redraw (investigated)

- The overlay is transparent and the 3D scene is re-rendered into the swapchain
  every frame. Leaving the UI outside `dirty_rect` untouched would therefore
  erase it, so CalcUI disables `partial` for a transparent root. The plumbing
  (`UI_Draw_Frame.partial` → `GPU_UI_State.frame_partial` → a Vulkan scissor)
  is in place and is now consumed by the retained layer (item 14); it still
  reads as inactive because CalcUI never reports a dirty rect for an overlay.

---

# Wave 3 — renderer and integration items

### 11. Async / batched texture uploads

- `GPU_UI_Texture` no longer keeps a CPU copy; it is `{width, height,
  revision}`. Uploads wait in `GPU_UI_State.pending`
  (`GPU_UI_Pending_Upload`), with a later upload for the same id replacing an
  earlier one.
- `vulkan_ui_prepare_frame` drains the queue: on a dedicated transfer queue the
  batch is recorded on the transfer timeline (`vulkan_asset_transfer_begin/end`
  + `vulkan_asset_staging_defer`); otherwise every copy goes into a single
  blocking graphics submit. The frame never does one submit per texture.

### 12. UI folded into the composite pass

- `vulkan_ui_draw` now owns only the drawing; `vulkan_ui_record` wraps it with
  the standalone overlay's swapchain transitions.
- When the post chain's composite writes the swapchain directly (no LDR / FXAA
  round trip), it calls `vulkan_ui_draw` right after its own `CmdEndRendering`
  and sets `UI_RENDER.ui_consumed`, so both writes share the composite's single
  present transition and the UI pass no longer opens a second render scope.
- The standalone pass stays for the LDR / FXAA path and when the meshlet pass
  re-targets the swapchain after the post chain; it is now gated on
  `gpu_ui_frame_drawable()` so an empty UI does not record an empty pass.
- Measured rationale: on a desktop GPU the merge removes one render-scope
  begin/end and one `COLOR_ATTACHMENT → PRESENT` transition per frame. It does
  not remove a tile store (dynamic rendering has no resolve), so the win is
  small; the larger gain is that a frame with no UI no longer records a pass.

### 13. Per-window input routing

- `UI_Input_Source_ABI` (v4) carries `window_id` on every event and a
  `window_id` query. `bf_ui_context_set_window` / `bf_ui_context_set_input_focus`
  let a consumer scope a context to one OS window and hand keyboard focus
  between contexts; contexts that are not focused get no events.

### 14. Retained offscreen UI layer

- `UI_Render.odin` owns an offscreen RGBA target at the swapchain extent
  (`UI_Layer`) plus a fullscreen composite pipeline
  (`Passes/UI/ui_layer.vert/.frag`).
- A frame is replayed into the layer only when its revision changed (or after a
  resize); idle frames skip the geometry entirely. Partial frames clear and
  repaint just `dirty_rect` and keep the rest of the layer.
- Every frame then blends the layer over the scene with one textured quad,
  scissored to the union of everything the layer has drawn (plus 2 px), so a
  small panel does not pay for a full-window blend.
- `BF_UI_LAYER=0` forces the direct path for A/B comparison; a creation failure
  also falls back to it.
- Glass frames bypass the layer: a frosted shape has to sample the live scene,
  and baking it into a retained layer would freeze the backdrop.

### 15. Backdrop blur / glass

- `ui.frag` implements CalcUI's glass branch against set 1 binding 0: a mip
  chained capture of the framebuffer where level 0 is half the window size, so a
  screen pixel maps to the same backdrop position at every level. The push
  constant carries the mip count instead of CalcUI's `Glass_UBO`.
- `ui_record_backdrop_capture` blits the swapchain into level 0 and then halves
  level by level with `CmdBlitImage`, all inside the pass that has just written
  the scene. It only runs on frames whose commands actually contain glass
  (`gpu_ui_frame_has_glass`), so a normal UI pays nothing.
- `BF_UI` advertises `supports_backdrop_blur = true`; `UI_Widget_Style` gained
  `backdrop_blur` so consumers can ask for a frosted panel without touching
  CalcUI. The editor builds a small glass panel to exercise the path.

## Wave 4 — pointer capture gating

### 16. Window pump consumes `ui_capture_pointer`

- `bf_ui_context_wants_pointer` now claims the pointer only for controls that
  react to it (`interactive`, focusable, or a widget type with pointer/click
  handling). Passive panels such as the editor's blank viewport cell no longer
  capture while hot or active, so clicks on empty panel space still reach the
  game or the editor viewport.
- The BF_GPU window pump withholds game-facing `Mouse_Motion`,
  `Mouse_Button_Down` and `Mouse_Wheel` while `ui_capture_pointer` is set.
  Presses that reached BF_Input are tracked in `Window_State.game_mouse_buttons`
  so their matching release still goes through if capture begins mid-drag, and
  focus loss clears the mask. Relative mouse mode bypasses the gate so camera
  look keeps receiving motion.
- `tests_multi_window.odin` checks that a hot or active passive panel does not
  capture the pointer.

## Wave 5 — partial redraw and dependency cleanup

### 17. Partial redraw for the transparent overlay

- CalcUI gained `GUI_Options.partial_transparent_root` (stored on `GUI`), so a
  host that retains the framebuffer outside the dirty rectangle — BF_GPU's
  offscreen UI layer — still receives `dl.partial` when the root panel is
  transparent. The default stays off for ordinary transparent windows.
- BF_UI creates its context through `Init_GUI_With_Options_Checked` with that
  option set, so visual-only changes (hover, caret, opacity, text) now carry a
  dirty rect. Layout/theme/hit changes, floats and glass still request a full
  frame.
- `vulkan_ui_draw`'s direct overlay path ignores `frame_partial` and always
  replays the whole frame: the scene overwrote the swapchain. Only the retained
  layer uses the dirty rect, clearing and replaying just that rectangle.
- A glass frame bypasses the layer and draws directly; it now marks the layer
  `needs_full`, so the next non-glass frame full-clears instead of applying a
  stale partial repaint.
- CalcUI tests cover the default refusal and the opt-in; the layer path is
  driver-dependent and was not run interactively.

### 18. Duplicate Runa dependency removed

- Runa is a dependency of CalcUI (`CalcUI/src/GUI/dependencies/Runa`), and the
  engine-level `Engine/src/dependencies/Runa` gitlink was unused. Removed it
  and its `.gitmodules` entry so text shaping lives only inside CalcUI.

## Wave 6 — tables and menus in the widget facade

### 19. Data table facade

- `Core.UI_Widget_Service` (v23) exposes CalcUI's data table: `make_data_table`
  (row/header heights, style, selection callback), `data_table_add_column`
  (fixed or stretch, owned title clone), `data_table_add_row`,
  `data_table_set_row`, `data_table_clear_rows`, `data_table_refresh`,
  `data_table_row_count`, `data_table_cell`, row selection, sort directions
  (`UI_TABLE_SORT_*`) and vertical scroll queries.
- CalcUI's public API re-exports the table operations the facade needs and gains
  `data_table_clear_rows`, which frees the table's own rows and resets its
  selection and scroll. Selectable widgets report picks through a shared
  `UI_Widget_Selected` callback trampoline instead of per-widget actions.

### 20. Context and popup menu facade

- `UI_Menu_Item` carries text plus separator/disabled/checked flags; the facade
  clones context menu labels and popup menu items per widget and frees them when
  replaced or on context destroy.
- `make_context_menu` opens in logical window coordinates (attached under the
  root), supports set/add/clear items, open/close/is-open/selected, and delivers
  the picked item index through `UI_Widget_Selected`.
- `make_popup_menu` creates a root-attached checkable popup menu with
  set-items/open/close/select/is-open/selected; it opens at the pointer and
  shares the same selection callback.

## Wave 7 — menu bar and menu buttons

### 21. CalcUI menu bar layout and menu button controls

- `Make_Menu_Bar` now registers the `.MenuBar` kind with its theme name, and
  `.MenuBar` takes part in the horizontal box layout and measurement passes, so
  its `Menu_Button` children flow left to right with the bar's separation. The
  menu bar also reports the `.Menu_Bar` accessibility role.
- `Menu_Button` popups inherit the button's `use_theme` flag. CalcUI exports
  `Menu_Button_Popup`, `Menu_Button_Set_Items` (rich `Popup_Item` rows with
  separator/disabled/checked flags, enabling the check gutter when a row is
  checked), `Menu_Button_Open`, `Menu_Button_Close`, `Menu_Button_Select`,
  `Menu_Button_Is_Open` and `Menu_Button_Selected`. Picking a row still fires
  `on_item_selected` on the owning menu button.
- `docs/widgets.md` documents the menu bar and menu button operations, and
  `menu_bar_test.odin` covers the row layout and the popup flag/selection path.

### 22. Menu bar and menu button facade

- `Core.UI_Widget_Service` (v24) gains `make_menu_bar`, `make_menu_button`,
  `menu_button_set_items`, `menu_button_open`, `menu_button_close`,
  `menu_button_select`, `menu_button_is_open` and `menu_button_selected`.
- `BF_UI.Widgets` clones menu titles and item labels, binds the selected-index
  callback to the menu button (the popup selection bubbles to its owner), and
  lays menu buttons out with fill height inside the bar. Menu item ownership
  reuses the context's `menu_texts` table.
- `tests_widgets.odin` adds menu bar/menu button facade coverage.

## Wave 8 — ABI, lifecycle and hot-path hardening

### 23. ABI and lifecycle checks

- `BF_UI/Backend.odin` now asserts every `Packed_Vertex` field offset against
  the ABI `UI_Draw_Vertex`, not just size and alignment, so a CalcUI layout edit
  fails the build at the exact field.
- `UI_Service.frame_begin` / `frame_end` form a real bracket around the frame
  work. Begin ticks time, flushes the clipboard, retries the `BF_GPU.UI`
  lookup and decides whether the retained tree needs a rebuild; end submits
  only the frame that begin opened. A second begin inside an open frame returns
  the same generation, and an end without a begin is a no-op. The DAG
  `bf_ui_context_frame` is now begin plus end.
- A missing `BF_GPU.UI` service is still warned about once per context, but the
  lookup retries each frame, so a renderer registered after the UI context is
  attached and CalcUI's pending atlas pages upload on the next frame.
- `tests_multi_window.odin` adds frame-pair, 150-event drain and stats-count
  cases.

### 24. Dynamic UI texture descriptor pool

- The `UI_MAX_TEXTURES = 64` hard cap is gone. The overlay starts with a pool
  for 64 atlas textures plus the backdrop, layer and placeholder sets and
  doubles it when an allocation runs out, rebinding every live set (layer,
  backdrop, placeholder and atlas) against the same images and samplers before
  dropping the old pool. Texture, layer, backdrop and placeholder allocation
  sites all retry once through the grow path.

### 25. Hot paths and flush ranges

- `bf_ui_context_get_stats` reports alive widgets as slot count minus the free
  list instead of scanning every slot.
- `system_input` drains the UI ring in 64-event batches until it is empty, so
  a burst larger than the stack batch no longer drops its tail.
- `ui_ensure_buffer` doubles capacity and rounds up to fit on growth instead of
  1.5×; frame-buffer and popup target uploads flush only the written byte range
  instead of the whole allocation.

## Wave 9 — menu icons and remaining control facade

### 26. Menu icons

- CalcUI now draws `Popup_Item.icon` and `Context_Menu_Item.icon` as
  standalone backend textures (full UV). A popup menu with any icon reserves
  `POPUP_ICON_GUTTER` on the left after the check column, and a context menu
  uses its leading gutter for the icon instead of the check tick. Both icon
  fields were already on the CalcUI item structs but unused.
- `UI_Menu_Item` gains an `icon` field; menu bars, menu buttons, popup menus and
  context menus (including `context_menu_add_item`) copy it through.
- `UI_Widget_Service` (v25) gains `create_texture` / `destroy_texture` for
  facade-owned RGBA textures. BF_UI allocates ids from
  `BF_UI_TEXTURE_BASE = 0x4000_0000` (above the CalcUI atlas page range),
  uploads them through the CalcUI backend and frees any remaining textures on
  context destroy. `UI_ICON_NONE` (0) clears an icon.

### 27. Control facade coverage

- `Core.UI_Widget_Service` adds the remaining form and feedback controls:
  toggle switches, progress bars, spin boxes, number inputs, ratings, option
  buttons, item lists, segmented controls, accordions, toasts and link buttons.
  `get_checked`/`set_checked` now cover toggle switches as well as check boxes;
  `get_selected`/`set_selected` dispatch over combo boxes, option buttons, item
  lists and segmented controls; `get_text` covers the selected option/list/
  segmented row plus toggle, menu button, link button and toast text.
- The facade owns cloned labels, links, item rows and toast text, reusing the
  existing widget text/item maps and a new item-list map, and frees the owned
  textures, links and list rows on context destroy. Link buttons bind an
  optional pressed callback through `Widget_Signals.on_link_activated` that
  suppresses the default `open_url`.
- CalcUI exports the missing queries its new facade paths need:
  `progress_bar_value`, `spin_box_value`, `number_input_set`,
  `option_button_selected`/`_Text`/`_Select`, `item_list_count`/`_Text`/`_Add`/
  `_Remove`/`_Selected`, `segmented_selected`, `accordion_open`/`_set_open`/
  `_open_section`, and the popup icon constants.
- Tests: CalcUI's `menu_bar_test` checks the icon gutter and field round-trip;
  BF_UI's `tests_widgets` exercises the new controls, texture lifecycle (with a
  fake draw service) and menu-item icon propagation.

## Wave 10 — layout containers and image rects

### 28. Layout container facade

- `Core.UI_Widget_Service` (v26) exposes the remaining layout containers:
  `make_grid_container` (columns, separations, margin, lines and line colour),
  `grid_set_columns`, `make_margin_container`, `make_center_container`,
  `make_panel_container`, `make_flow_container`, `make_aspect_container`,
  `aspect_set_ratio`, `make_reference_rect`, `make_separator` and
  `make_tab_bar`.
- CalcUI gains `Make_Separator_Opts` (with `Separator_Opts.vertical`) so the
  facade can position and style a separator like any other widget;
  `Make_Separator` is now a wrapper around it. Grid and flow containers take
  their separation from the style when the explicit separation is zero.

### 29. Image rect facade with standalone textures

- `UI_Widget_Service` adds `make_texture_rect`,
  `texture_rect_set_texture`, `make_nine_patch_rect` and the
  `nine_patch_set_texture`, `_set_patch`, `_set_source`, `_set_tint` and
  `_set_modes` setters, using `UI_NINE_PATCH_EDGE_*` and
  `UI_NINE_PATCH_CENTRE_*` constants.
- CalcUI's `Texture` can now name a standalone backend texture
  (`texture_from_backend`), and the texture rect and nine-patch paths draw it
  with full-texture UV mapping instead of an atlas region. The facade records
  each facade-owned texture's size alongside its id, so both image widgets use
  the same `create_texture` lifecycle as menu icons.
- Tests: CalcUI's `texture_rect_test.odin` checks both widgets draw a backend
  texture; BF_UI's `tests_widgets` covers the new container constructors,
  setters and image texture propagation.

## Wave 11 — pickers, palette, chat and dialogs

### 30. Picker facade

- `Core.UI_Widget_Service` (v27) exposes the colour, date, time and emoji
  pickers: `make_color_picker`, `get_color_picker`, `set_color_picker`,
  `set_color_picker_hsv`, `color_picker_is_open`/`_set_open`;
  `make_date_picker`, `get_date_picker`, `set_date_picker`,
  `date_picker_is_open`/`_set_open`; `make_time_picker`, `get_time_picker`,
  `set_time_picker`, `time_picker_add_minutes`,
  `time_picker_is_open`/`_set_open`; and `make_emoji_picker`,
  `get_emoji_picker`, `set_emoji_picker`, `get_emoji_picker_group`,
  `set_emoji_picker_group`, `emoji_picker_is_open`/`_set_open`.
- Facade-owned picker text (the emoji value) is cloned on create and replace,
  and `get_text` now returns the colour hex, ISO date, time text, emoji, chat
  input, palette, dialog and file-dialog path text.
- CalcUI re-exports the picker queries and open setters its facade paths need.

### 31. Command palette and chat input

- `UI_Widget_Service` adds `make_command_palette` (with a selected callback),
  `command_palette_add_command`, `command_palette_open`/`_close`,
  `command_palette_is_open`, `command_palette_count` and
  `command_palette_match_index`. The palette attaches under the root.
- CalcUI's `command_palette_run` now emits `on_item_selected` with the
  command's original index before running its action, so the facade routes a
  picked command through `UI_Widget_Selected`; labels and keywords stay owned by
  the context.
- The chat input adds `make_chat_input` (Enter signals the pressed callback),
  `chat_input_add_line`, `chat_input_line_count`, `chat_input_line_text`,
  `chat_input_clear_lines`, `chat_input_scroll` and `chat_input_submit`; its
  generic `set_text` clones its own text.

### 32. Dialogs and file dialog

- `UI_Widget_Service` adds `make_accept_dialog`,
  `make_confirmation_dialog`, `dialog_open`/`_close`/`_accept`/`_was_accepted`
  and `dialog_is_open`, plus `make_file_dialog` with `UI_File_Dialog_Mode`,
  `file_dialog_open`/`_close`, `file_dialog_is_open`, `file_dialog_path` and
  `file_dialog_set_path`. All three attach under the root so their offsets are
  root-relative; dialog text and the file path are cloned by the context.
- Tests: BF_UI's `tests_widgets` exercises the pickers, palette command
  callback, chat input submit callback, dialogs and file dialog.

## Wave 12 — remaining heavy widgets

### 33. Rich text label and editor

- `UI_Widget_Service` (v28) adds `make_rich_text_label` and
  `make_rich_text_editor` (text, wrap, max/min length, allowed characters and
  pattern), plus `rich_text_editor_is_wrapped`/`_set_wrap`, cursor
  count/add/remove/query, `_set_caret`, `_move_caret`, `_select_all`,
  `_insert_text`, `_backspace`, `_delete` and `_scroll`.
- `get_text`/`set_text` handle both rich text kinds; the label's borrowed text
  is cloned by the facade, while the editor clones its own text and rules are
  owned per widget.

### 34. Chart facade

- `make_chart` takes a `UI_Chart_Kind` and a selected callback.
  `chart_set_kind`, `chart_add_series` (values pointer/count and colour),
  `chart_series_count`, `chart_set_labels`, `chart_value_at` and
  `chart_point_at` wrap CalcUI, and `chart_selected` is a new CalcUI query for
  the picked point. Series names and labels are cloned by the facade and the
  picked index flows through `UI_Widget_Selected`.

### 35. Canvas facade

- `make_canvas` takes a repaint rate and an optional `UI_Widget_Canvas_Paint`
  callback; `canvas_set_paint`, `_set_repaint_rate`, `_clear`, `_item_count`
  and `canvas_add_rect`/`_circle`/`_line`/`_text`/`_texture` cover item mode
  and callback mode. Canvas text is cloned per widget and refreshed per paint,
  and texture items accept the facade's standalone texture ids. CalcUI's
  canvas draw now handles `texture_from_backend` textures.

### 36. Vector drawing facade

- `make_vector_drawing` takes a selected callback; the facade exposes
  `vector_drawing_clear` (new CalcUI helper), `shape_count`, `selected`,
  `shape_at`, `move_shape`, `zoom`, `set_zoom` and the line/rect/ellipse/
  polygon adders. Shape hits route the selected index through
  `UI_Widget_Selected`.

### 37. Virtual list facade

- `make_virtual_list` takes a row height and selected callback. The facade owns
  cloned string rows with stable keys (`virtual_list_clear`, `_add`, `_count`,
  `_text`, `_refresh`) and exposes selection, scroll, row height and visible
  row queries (`_selected`, `_is_selected`, `_select`, `_toggle`, `_clear_selection`,
  `_scroll`, `_set_scroll`, `_row_height`, `_set_row_height`, `_first_row`,
  `_set_first_row`, `_visible_rows`, `_key`).

### 38. 2D gizmo facade

- `UI_Gizmo_State`/`UI_Gizmo_Mode`/`UI_Gizmo_Handle` mirror CalcUI's 2D
  gizmo. `make_gizmo` creates it with callbacks, `set_gizmo_state`/
  `get_gizmo_state` round-trip transform, mode and snaps, and `gizmo_set_mode`,
  `gizmo_mode` and `gizmo_handle_at` complete the surface. Callbacks follow the
  3D gizmo pattern (the handler queries the state through the facade). The 3D
  gizmo already had its own facade from the earlier viewport work.

### 39. File viewer facade

- `make_file_viewer` takes selected and load callbacks; the facade owns the
  path and entry names and exposes path set/get, `file_viewer_clear`,
  `file_viewer_add_entry`, entry count/name/size/directory queries,
  `file_viewer_selected` and `file_viewer_select`. The load callback lets the
  host populate entries when CalcUI reports a path change.

### 40. Audio player and binding bridge

- `make_audio_player` takes path, volume and loops; the facade owns the path
  and exposes `audio_player_path`/`_set_path`, `_is_playing`, `_position`,
  `_length`, `_play`, `_stop` and `_set_loops`.
- `set_audio_binding` bridges a C `UI_Audio_Binding` (play/stop/position/volume
  plus user pointer) onto CalcUI's `Audio_Binding`, and `audio_volume`/
  `set_audio_volume` expose the GUI-wide volume. `get_text`/`set_text` also map
  to the player path.
- Tests: BF_UI's `tests_widgets` exercises every Wave 12 facade widget,
  including the canvas paint and file-viewer load callbacks and the audio
  binding bridge.

## Wave 13 — node graph and custom widget facade

### 41. Node graph facade

- `Core.UI_Widget_Service` (v29) exposes the NodeGraph package: `make_node_graph`,
  typed node/kind registration with configure callbacks, node/port creation and
  queries (`node_graph_add_node`, `_add_typed_node`, `_add_port`,
  `_add_typed_port`, `_port_at`, `_node_title`, `_port_name`/`_type`), config
  value get/set, connections and a connection policy with C callbacks, selection,
  clipboard, undo/redo, regions, view controls, alignment, metadata,
  text/file serialization and double-click/connect-failed callbacks.
- `UI_Graph_Node_ID`/`Port_ID`/`Wire_ID`/`Region_ID` and the value, port, type,
  kind, policy, options and selection structs mirror CalcUI's NodeGraph shapes;
  strings are borrowed on input and copied into caller buffers on output.
- CalcUI's `node_graph_set_node_title` now frees the previous title clone, fixing
  a leak the facade title round-trip uncovered.

### 42. Node graph inspector facade

- `make_node_graph_inspector` takes `UI_Graph_Inspector_Opts` (graph handle,
  header/tabs, label and content width), `node_graph_inspector_refresh` wraps the
  live refresh, `node_graph_selection`/`_title` read the selection summary and
  `node_graph_inspector_action_invoke` runs built-in actions such as `comment`.

### 43. Custom widget class facade

- `register_custom_class` takes `UI_Custom_Widget_Class_Desc` with a
  `UI_Custom_Widget_Hooks` table (construct, destroy, draw, layout, measure,
  measure_width, content_size, update, post_update, click, pointer, key,
  text_input, hit_test), class style and class flags. `make_custom_widget` binds
  a consumer user pointer and focus mode to the packed widget handle.
- Hook wrappers look up the context and per-widget binding from the CalcUI GUI;
  a class re-registration preserves hooks it leaves unset. Destroy hooks run on
  widget free and for widgets left alive when the context is destroyed.
- Drawing and widget helpers are exposed as `custom_draw_rect`, `_draw_line`,
  `_draw_polygon`, `_draw_text`, `_measure_text`, `_invalidate`, `_content_rect`,
  `_event_handled`, `_capture_pointer` and `_release_pointer`.
- Tests: BF_UI's `tests_widgets` covers node graph registration/editing/config/
  callbacks/policy/inspector/serialization and custom widget construct, measure,
  click, key, text, content rect and destroy lifecycles.

## Wave 14 — remaining facade surfaces

### 44. Node graph previews, style overrides and inspector actions

- `UI_Graph_Node_Type_Desc` carries a `preview` callback and `preview_user`
  pointer; the facade routes previews through a per-graph, per-type binding and
  passes the node handle, body rect and zoom. Re-registering a type with a nil
  preview clears the binding.
- `node_graph_set_style` / `node_graph_get_style` map `UI_Graph_Style` onto
  CalcUI's per-graph metric overrides (zero fields keep the theme value).
- `node_graph_register_inspector_action` takes a `UI_Graph_Inspector_Action_Desc`
  with name/label/description, optional applies and invoke C callbacks and one
  user pointer. CalcUI's `Graph_Inspector_Action` now carries `user_data` into
  its `applies` and `invoke` callbacks, so built-in and facade actions share the
  same path. The facade owns and replaces action strings per graph.

### 45. Custom widget class extensions

- `UI_Custom_Widget_Class_Desc` gains `base_type` (`UI_Widget_Type`),
  `signals`/`signal_count`, `access_role` (`UI_Access_Role`), and a scene
  constructor hook with a user pointer; `UI_Custom_Widget_Hooks` gains an
  `access` metadata hook receiving a `UI_Access_Info` mirror.
- CalcUI's `Widget_Class_Desc` supports a data-carrying `constructor_data` /
  `constructor_user` pair; scene loading and saving use it like `constructor`.
- `custom_connect_signal`, `custom_disconnect_signal` and `custom_emit_signal`
  expose named class signals to C hooks. CalcUI's `Widget_Connect_User` binds a
  user pointer to a signal callback; payloads marshal bool/int/float/vec2/vec3,
  colour and string values. Bindings are freed on disconnect, widget destroy and
  context destroy.
- Tests: BF_UI's `tests_widgets` covers node previews, style round-trips and
  custom inspector actions, plus class base types, signal connect/emit/
  disconnect, accessibility role/metadata and a scene constructor round-trip.

## Wave 15 — remaining facade constructors, data sources and binding cleanup

### 46. Tabs, ScrollArea, PopupPanel and Tooltip

- `UI_Widget_Service` (v31) gains `make_tabs`, `make_scroll_area`,
  `make_popup_panel` (`popup_panel_open`/`_close`/`_is_open`) and
  `make_tooltip` (`tooltip_show`/`_hide`/`_is_visible`, `set_tooltip_enabled`,
  `tooltip_enabled`). `set_tab_active`/`get_tab_active` and the scroll queries
  already work for the new widget kinds; the popup panel attaches under the
  root. Tooltip text is cloned into the facade's tooltip-text ownership map.

### 47. Custom table and list sources

- `UI_Table_Source` (`count`, `values`, `key`) and `UI_List_Source` (`count`,
  `text`, `key`, `height`) mirror CalcUI's table/list sources with C callbacks;
  returned text is borrowed until the frame ends.
- `data_table_set_source`, `data_table_clear_source`,
  `data_table_source_row_count` and `virtual_list_set_source` manage per-widget
  bindings. Clearing a source restores the facade-owned rows (or CalcUI's own
  table rows). `virtual_list_text` now reads through CalcUI so it sees the
  active source. CalcUI exports `data_table_set_source`,
  `data_table_clear_source`, `virtual_list_set_source` and `virtual_list_text`.

### 48. Item-list clear and lifecycle cleanup

- CalcUI gains `item_list_clear`; the facade frees its cloned rows and clears
  the item list.
- Chart label replacement frees the previous label clones (tracked separately
  from chart series names).
- `bf_ui_widgets_prune` runs once per frame and frees graph action bindings,
  table/list source bindings and chart labels whose widget has been freed.
- `UI_Service` (v6) adds `wants_pointer` mirroring `wants_keyboard`, with an
  `engine_ui_wants_pointer` Core wrapper.
- Tests: CalcUI's `data_source_test.odin` covers the table/list sources and
  item-list clear; BF_UI's `tests_widgets` covers the constructors, sources,
  item list, tooltip lifecycle, chart label replacement and graph-action
  pruning; `tests_multi_window` checks `wants_pointer`.

## Wave 16 — widget state, focus/pointer, accessibility and animation facade

### 49. Widget properties and lifecycle

- `UI_Widget_Service` (v32) exposes the remaining per-widget state controls:
  `set_max_size`, `set_anchors`, `set_absolute`, `set_opacity`, `set_z_index`,
  `set_mouse_filter`, `set_focus_mode`, `set_tab_index`, `set_clip_contents`,
  `set_draggable`, `set_interactive`, `set_variation`, `set_use_theme`,
  `set_layout_direction`, `set_separation`, `set_stretch_ratio`,
  `set_shrink_weight`, `set_name`, `set_parent`, `set_style` and
  `set_text_rules`. `UI_Mouse_Filter`, `UI_Focus_Mode`, `UI_Clip_Contents`,
  `UI_Layout_Direction`, `UI_Dirty_Kind` and `UI_Text_Rules` mirror CalcUI's
  enums and struct without exposing its core package.
- `widget_free` releases the facade-owned text, item, source, callback and
  graph bindings for the whole subtree before CalcUI destroys it; custom
  widget destroy hooks still run through CalcUI. `widget_alive`,
  `widget_enabled`, `widget_child_count`, `widget_child`, `widget_rect`,
  `widget_content_rect`, `widget_measure_at_width`, `widget_is_dirty` and
  `widget_hit_test` cover the matching lifecycle and geometry queries.

### 50. Focus, pointer and event control

- `set_focus`, `clear_focus` and `widget_has_focus` wrap CalcUI's focus API;
  `capture_pointer`, `release_pointer`, `captured_pointer` and `event_handled`
  expose pointer capture and event consumption to facade-only consumers.

### 51. Accessibility widget setters

- `set_access_role`, `set_access_name`, `set_access_description`,
  `set_access_value`, `set_access_state`, `set_access_relation` and
  `clear_access_relation` write the per-widget accessibility metadata that
  Wave 14 previously only exposed through custom-class hooks.

### 52. Animation facade

- `UI_Animation_Property`, `UI_Animation_Easing`, `UI_Animation_State`,
  `UI_Animation_Value`, `UI_Animation_Desc` and `UI_Animation_Info` mirror
  CalcUI's tween system. `animation_start`, `_stop`, `_cancel`,
  `_stop_target`, `_pause`, `_resume`, `_reverse`, `_clear`, `_count`,
  `_any_active`, `_is_active`, `_info`, `_value`, `_state` and `_ease` cover
  the animation surface.
- Completion callbacks are routed through one binding per animation stored on
  the context. A binding is freed when the animation completes, is stopped,
  cleared, its target is freed, or when the per-frame prune sees it gone;
  context destroy frees anything left.
- Tests: BF_UI's `tests_widgets` adds widget-state/query/focus/pointer/
  accessibility/free coverage and animation lifecycle/callback/easing
  coverage.

## Wave 17 — theme authoring, scene files and form helpers

### 53. Theme authoring facade

- `UI_Widget_Service` (v33) exposes the CalcUI theme surface without leaking
  its core types: `theme_make`, `theme_set_size`, `theme_set_family`,
  `theme_set_type`, `theme_set_state`, `theme_set_class`,
  `theme_set_class_state`, `theme_set_color`, `theme_set_class_color`,
  `theme_set_constant`, `theme_set_class_constant`, `theme_set_font_size`,
  `theme_set_stylebox`, `theme_set_class_stylebox`, `theme_get_stylebox`,
  `theme_get_constant`, `theme_add_variation`, `theme_set_variation_state`,
  `theme_set_variation_color` and `theme_set_variation_constant`.
- `UI_Theme_Style`, `UI_Theme_Text_Style` and `UI_Style_Box` mirror CalcUI's
  paint style, text style and stylebox. `UI_STYLE_FIELD_*` and `UI_TEXT_FIELD_*`
  masks select explicit fields; a zero mask infers fields from non-zero values
  like CalcUI. `UI_Theme_State` mirrors CalcUI's style states.
- Theme map keys are cloned onto the context's `widget_names` lifetime list,
  because CalcUI's theme maps borrow their string keys. `theme_make` installs
  a fresh empty `Theme_Make()` theme on the context.

### 54. Scene-file facade

- `scene_load`, `scene_load_file`, `scene_save`, `scene_save_file` and
  `scene_find` expose CalcUI's scene loader, writer and path lookup. Scene
  save takes a `dock_layout` flag and fills a caller buffer; the file variant
  writes to a path.
- The last load report is kept on the context as text, readable through
  `scene_report`, with `scene_report_has_errors` for the error flag. A read
  failure in `scene_load_file` is stored in the same report slot.
- Scene parse/instantiate reuse and built-in constructor override
  registration were CalcUI-only until Wave 18; custom widget class scene
  constructors are exposed from Wave 14.

### 55. Form helper

- `make_form` creates a `VBox` with a configurable separation (default 6) and
  returns its handle. `form_row` adds an `HBox` row under a form with a label
  child (named `<row>Label`, optional label width and label style, default row
  separation 8) and returns the row handle; callers create their control under
  that row with zero offsets.
- The helper is layout-only: it does not auto-create fields or choose control
  styles, so existing make_* entries stay the single path for widget creation.

## Wave 18 — scene documents, constructor overrides and diagnostics

### 56. Reusable scene documents and constructor overrides

- CalcUI's per-GUI scene constructor table stores a `Scene_Constructor_Entry`
  (plain, data-carrying or nil). `Scene_Register_Constructor_Data` registers a
  `Scene_Constructor_Data` plus user pointer and replaces any existing
  constructor; `Scene_Constructor_Data_Of` queries it. `Scene_Register_Constructor`,
  `Scene_Constructor_Of`, built-in defaults and `scene_save_can_be_made` use the
  same table, so data-carrying overrides of built-in widget types round-trip
  through scene save and load.
- `UI_Widget_Service` (v34) exposes `scene_parse` / `scene_doc_destroy` /
  `scene_instantiate` for parsing a scene once and instantiating it repeatedly,
  `scene_register_constructor` with a C `UI_Scene_Constructor` callback and user
  pointer, and read-only document queries (`scene_doc_node_count`,
  `scene_doc_node_info`, `scene_doc_node_property`, `scene_doc_dock`).
  Documents live on the context allocator under opaque handles and are released
  by `scene_doc_destroy` or context destroy; node strings are borrowed from the
  document until it is destroyed.
- `UI_Scene_Node_Info`, `UI_Scene_Property`, `UI_Scene_Dock`,
  `UI_Scene_Diagnostic` and `UI_Scene_Severity` mirror the CalcUI scene shapes
  without leaking its core package. Constructor bindings are owned per context
  and replaced/freed on re-registration or context destroy.

### 57. Structured scene diagnostics

- The last scene operation's report is stored twice: as text through
  `scene_report` / `scene_report_has_errors`, and as cloned diagnostic entries
  readable through `scene_report_count` / `scene_report_entry`. Strings in
  `UI_Scene_Diagnostic` are borrowed from the context until the next scene
  operation or context destroy.
- CalcUI's `Scene_Parse` / `Scene_Instantiate` reports are cloned into the
  facade before being destroyed, so parse and instantiate diagnostics use the
  same report surface as `scene_load` and `scene_load_file`.
- Tests: CalcUI's `scene_reuse_test.odin` covers document reuse and a
  data-carrying constructor override; BF_UI's `tests_widgets` covers facade
  parsing, node/property/dock queries, constructor override, re-instantiation
  and structured diagnostics.

## Wave 19 — built-in widget signals, remaining queries and layout controls

### 58. Built-in widget signals facade

- `UI_Widget_Service` (v35) exposes CalcUI's built-in signals through one
  `connect_signal` / `disconnect_signal` / `signal_connected` surface.
  `UI_Widget_Signal` names the pressed, toggled, value, colour, text, item,
  submitted, focus, dragged, resized and link signals; callbacks receive one
  `UI_Widget_Signal_Data` payload with the text borrowed until the callback
  returns.
- The facade installs one trampoline per signal on `Widget_Signals` and stores
  per-widget bindings on the context. A connected signal takes precedence over
  the constructor callback for that signal; disconnecting restores the legacy
  trampoline when a constructor callback exists. Bindings free on widget free,
  the per-frame prune and context destroy. Link activation connected through
  the signal surface suppresses the default `open_url` like the constructor
  callback.
- Tests: BF_UI's `tests_widgets` covers connect/disconnect/query, button press,
  toggle, slider value, combo selection, text change, search submit, link
  activation and focus enter/exit payloads.

### 59. Remaining widget operations and queries

- `UI_Widget_Service` adds `asset_grid_count`, `color_rect_set_colour`,
  `tree_item_count` / `_text`, `combo_box_add_item` / `_set_open` / `_popup`,
  `split_button_set_open`, `number_input_step_by`, `color_picker_is_editing` /
  `_edit_text`, text-edit `can_undo` / `can_redo` / `undo` / `redo`, and the
  global audio surface (`audio_is_playing`, `audio_play`, `audio_stop`,
  `audio_set_loops`, `audio_position`, `audio_length`, `audio_path`).
- Data tables gain `data_table_clear_selection`, `_column_count`, `_column`,
  `_set_column`, `_sort_by`, `_set_filter` / `_filter_text`, `_select_cell`,
  `_selected_source` / `_key` / `_column` and horizontal scroll
  `_h_scroll` / `_set_h_scroll`. `UI_Table_Column` and
  `UI_Table_Column_Desc` mirror CalcUI's column fields; filter text is owned in
  the widget text slot and column titles in the context name arena.
- Scroll containers gain content/viewport sizes, visible rect and bar side
  (`UI_Scroll_Bar_Side`).
- CalcUI re-exports its new table, picker and text-edit helpers;
  `destroy_split_button` frees its item slice so split buttons do not leak
  when destroyed.

### 60. Layout, grid and generic widget controls

- `set_custom_min_size`, `set_grow` (`UI_Grow`), `set_margin`,
  `set_split_direction` (`UI_Split_Direction`), grid column/row track and
  placement setters (`UI_Grid_Track`, `UI_Grid_Placement`,
  `UI_Grid_Track_Kind`) and focus-neighbour/next/previous setters complete the
  layout writer surface.
- `widget_activate`, `widget_name`, `widget_type`, `widget_index`,
  `widget_subtree_is_dirty`, `widget_background` and `widget_text_colour`
  expose the matching generic queries.
- Tests: BF_UI's `tests_widgets` covers the operations, layout setters and
  generic widget queries.

## Wave 20 — node graph reroute, geometry and colour facade

### 61. Node graph reroute and dynamic port helpers

- `UI_Widget_Service` (v36) exposes the remaining NodeGraph editing helpers:
  `node_graph_add_reroute`, `node_graph_insert_reroute_on_wire`,
  `node_graph_set_reroute_conversion`, `node_graph_set_reroute_conversion_types`,
  `node_graph_clear_reroute_conversion`, `node_graph_rebuild_ports`,
  `node_graph_toggle_port_components`, dynamic-port helpers
  (`node_graph_can_add_port`, `_add_node_port`, `_remove_last_port`,
  `_can_remove_port`) and `node_graph_set_derived_value`.
- Reroute conversion input lists use `UI_Widget_String` entries; strings are
  borrowed for the call. `node_graph_toggle_port_components` folds vector pins
  once their type components are registered in CalcUI.

### 62. Node graph geometry queries

- `node_graph_screen_pos` / `node_graph_graph_pos` convert between graph and
  window coordinates using the widget's content rect,
  `node_graph_node_rect` / `node_graph_port_pos` / `node_graph_region_rect`
  return graph-space rects and positions, and `node_graph_node_at`,
  `node_graph_wire_at` and `node_graph_port_at_position` hit-test window
  coordinates (the existing index-based `node_graph_port_at` is unchanged).
- Region queries `node_graph_region_title`, `_region_colour` and
  `_region_move_contained` complete the region surface.

### 63. Node graph colour and type queries

- `node_graph_set_type_colour`, `node_graph_type_colour`,
  `node_graph_port_colour`, `node_graph_wire_colour` and
  `node_graph_effective_port_type` expose CalcUI's type-colour overrides and
  resolved port/wire colours/reroute effective type. Colour outputs use
  `[4]f32`; invalid nodes, ports, wires or regions return false.
- CalcUI's node-graph parser no longer clones and discards a saved reroute
  title or synthesises a `Node N` title for reroute nodes, fixing a leak when
  a graph containing reroutes is saved and loaded.
- Tests: BF_UI's `tests_widgets` covers reroute insertion and conversion
  round-trips, conversion validation, dynamic ports, component folding,
  derived values, geometry transforms/hit-testing, region queries and colour
  resolution.

## Wave 21 — node graph inspector description, actions and creation menu

### 64. Inspector description

- `UI_Widget_Service` (v37) exposes CalcUI's inspector description through an
  opaque handle: `node_graph_inspector_desc` builds it on the context allocator
  and `node_graph_inspector_desc_free` releases it; context destroy frees any
  handles left open.
- `node_graph_inspector_desc_tab_count`, `node_graph_inspector_tab_info`,
  `_section_info`, `_field_info`, `_field_option` and `_field_swatch` walk the
  tabs, sections and fields. `UI_Graph_Inspector_Field_Info` mirrors key/label/
  kind/source/value/enabled/tooltip/counts and node/port/region/wire handles;
  `UI_Graph_Inspector_Field_Kind` and `UI_Graph_Inspector_Source` mirror
  CalcUI's enum order. Strings and string values are borrowed from the
  description until it is freed.
- Option text copies into the caller buffer; swatches return `[4]f32` and
  reject out-of-range indices.

### 65. Inspector action enumeration

- `node_graph_inspector_action_count` and `node_graph_inspector_action_info`
  enumerate either all registered actions or only those whose `applies`
  predicate accepts the current selection. `UI_Graph_Inspector_Action_Info`
  borrows name/label/description text from the graph or the facade's action
  binding.

### 66. Creation-menu helpers

- `node_graph_begin_pending_connection` starts the wire-completion filter for a
  port, `node_graph_open_create_menu` opens the unfiltered creation menu at a
  graph-space position and clears pending state, and `node_graph_drop_on_empty`
  opens it at a graph-space position while keeping the pending filter so the
  picked type auto-connects.
- Tests: BF_UI's `tests_widgets` covers inspector tabs/sections/fields
  including choice options and region colour swatches, action enumeration
  (all and applicable), and the creation-menu helpers' pending state and
  filtered/unfiltered command counts.

## Wave 22 — node graph model, identity and enumeration facade

### 67. Node graph model, enumeration and identity

- `UI_Widget_Service` (v38) exposes `node_graph_model_info`
  (`UI_Graph_Model_Info`) with the revision, node/wire/region/type counts,
  zoom limits, pan, grid and snap settings.
- `node_graph_node_at_index`, `node_graph_wire_at_index` and
  `node_graph_region_at_index` enumerate live entities by their alive-only
  ordinal, matching the existing counts and index-based `node_graph_port_at`.
  `node_graph_node_exists`, `_port_exists`, `_wire_exists` and `_region_exists`
  expose CalcUI's `node_graph_*_of` identity checks without leaking model
  pointers.
- `node_graph_type_count`, `node_graph_type_name` and
  `node_graph_create_node_by_type_index` expose the registered type table and
  indexed node creation; `node_graph_inspector_graph` maps an inspector widget
  back to its packed graph handle (0 when unbound or invalid).

### 68. Node, port, wire and region model queries

- Node queries add `node_graph_node_kind`
  (`UI_Graph_Node_Kind`: normal, reroute dot, reroute convert), selected,
  collapsed/collapsible/resizable flags, size and size limits, colour and
  short title.
- Port queries add direction, kind, capacity, default value, tooltip, visible,
  connection count, component parent/channel, component expansion and
  `node_graph_set_port_components_expanded` (committed as an undo step like the
  toggle). `node_graph_wire_from` / `_to` expose endpoints, and
  `node_graph_wire_selected` / `node_graph_region_selected` expose selection
  flags.

### 69. Component-type registration facade

- `node_graph_register_type_components` and `node_graph_set_component_colours`
  expose CalcUI's vector type splitting and channel colours; component names
  use `UI_Widget_String` entries borrowed for the call.
- Tests: BF_UI's `tests_widgets` covers model info, indexed enumeration,
  existence checks, registered type names and indexed creation, node/port/wire/
  region queries, component registration with channel pins and colours,
  expansion setting and inspector-to-graph lookup.

## Wave 23 — remaining widget operations and panel lifecycle facade

### 70. Text editing, menus and rich text operations

- `UI_Widget_Service` (v39) adds `UI_Undo_Kind`, mirroring CalcUI's text
  undo kinds, and exposes `search_field_type`, `chat_input_type`,
  `rich_text_editor_insert` and `color_picker_type` with an explicit kind.
- The remaining public read/write helpers are on the facade:
  `command_palette_text` / `_set_text`, `search_field_text`,
  `chat_input_text`, `rich_text_editor_text`, `rich_text_label_text` /
  `_set_text`, `combo_box_text` and `popup_menu_add_item` (rich items with
  separator/disabled/checked/icon flags, with owned label storage).
  Generic `get_text` now also returns a combo box's selected item text.
  `rich_text_label_set_text` mirrors CalcUI's text-changed signal while
  keeping its text clone on the context allocator.

### 71. Picker, number-input and table queries

- `color_picker_begin_edit` and `_type` drive the hex-code edit flow that
  `color_picker_is_editing` / `_edit_text` inspect. `number_input_is_editing`
  reports the number field's edit state.
- `data_table_column_width` returns the displayed layout width of a column
  after the table's own layout pass.

### 72. Panel lifecycle

- `float_raise` raises a torn-out panel and `widget_close_panel` unfloats
  and hides a panel while leaving the widget alive, matching CalcUI.
- Tests: BF_UI's `tests_widgets` covers command-palette/search/chat text
  and typing, rich-text label/editor text, combo text, colour-picker
  editing, popup-menu append flags, table column width, number-input edit
  state and float raise/close.

## Files touched (Wave 23)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v39 facade ABI: undo kind, remaining text/menu/query/panel entries |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 23 widget operation, query and panel lifecycle implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 23 text, menu, query and panel tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 23 facade coverage status |

## Files touched (Wave 22)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v38 facade ABI: model info, enumeration/identity, entity queries, component registration and inspector graph |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 22 NodeGraph model, identity and enumeration implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 22 model, enumeration, identity and query tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 22 facade coverage status |

## Files touched (Wave 21)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v37 facade ABI: inspector description, action enumeration and creation-menu entries |
| `Engine/src/Modules/BF_UI/Context.odin` | inspector description handle map and cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 21 inspector description, action and creation-menu implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 21 inspector description, action enumeration and creation-menu tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 21 facade coverage status |

## Files touched (Wave 20)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v36 facade ABI: NodeGraph reroute, geometry, dynamic-port and colour query entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/NodeGraph/serialize.odin` | keep reroute nodes titleless and avoid leaking parsed reroute titles |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 20 NodeGraph helper implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 20 node graph reroute, geometry and colour tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 20 facade coverage status |

## Files touched (Wave 19)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v35 facade ABI: signal types, remaining widget operations, layout and generic query entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export table, picker and text-edit helpers |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_split_button.odin` | free item slice on destroy |
| `Engine/src/Modules/BF_UI/Context.odin` | signal binding ownership and cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 19 signal trampolines, operations, layout controls and queries |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 19 signal, operation and layout tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 19 facade coverage status |

## Files touched (Wave 18)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v34 facade ABI: scene documents, constructor override and structured diagnostics entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/class.odin` | `Scene_Constructor_Entry` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/types.odin` | `scene_constructors` stores entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/scene.odin` | data-carrying constructor registration/query and entry-based instantiation |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/scene_save.odin` | constructor presence check includes data constructors |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/deps.odin` | `Scene_Constructor_Entry` alias |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export data constructor registration/query |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/scene_reuse_test.odin` (new) | document reuse and data constructor coverage |
| `Engine/src/Modules/BF_UI/CalcUI/docs/scene-format.md` | document data-carrying constructors |
| `Engine/src/Modules/BF_UI/CalcUI/docs/architecture.md` | constructor registry note |
| `Engine/src/Modules/BF_UI/Context.odin` | scene document/constructor/diagnostic ownership and cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 18 facade implementation and constructor trampoline |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 18 scene document and diagnostics tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 18 facade coverage status |

## Files touched (Wave 17)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v33 facade ABI: theme authoring, scene load/save/find/report and form helper entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export theme constant, font-size and variation color/constant setters |
| `Engine/src/Modules/BF_UI/Context.odin` | last scene report storage and cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 17 theme, scene and form implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 17 theme-authoring, scene-file and form-helper tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 17 facade coverage status |

## Files touched (Wave 16)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v32 facade ABI: widget state/queries/focus/pointer, accessibility setters and animation entries |
| `Engine/src/Modules/BF_UI/Context.odin` | animation completion bindings and context cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 16 implementation, animation trampoline and per-frame binding prune |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 16 widget-state and animation tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 16 facade coverage status |

## Files touched (Wave 15)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v31 facade ABI: remaining constructors, table/list sources, item-list clear |
| `Engine/src/Core/UI/ui_service.odin` | v6 service ABI: `wants_pointer` |
| `Engine/src/Core/sdk_core.odin` | `engine_ui_wants_pointer` wrapper |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_simple.odin` | `item_list_clear` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_data_table.odin` | `data_table_clear_source` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_virtual_list.odin` | `virtual_list_set_source`, `virtual_list_text` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export source and item-list operations |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/data_source_test.odin` (new) | source and item-list clear coverage |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document source setters and `item_list_clear` |
| `Engine/src/Modules/BF_UI/Context.odin` | source/chart-label maps, cleanup, per-frame prune |
| `Engine/src/Modules/BF_UI/Service.odin` | `wants_pointer` implementation |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 15 facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 15 constructor, source and cleanup tests |
| `Engine/src/Modules/BF_UI/tests_multi_window.odin` | `wants_pointer` assertions |
| `Engine/src/Modules/BF_UI/README.md` | Wave 15 facade coverage status |

## Files touched (Wave 14)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v30 facade ABI: node preview/style/action entries and custom widget class, signal, access and constructor entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/class.odin` | data-carrying scene constructors and `Widget_Connect_User` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/scene.odin` | call `constructor_data` when present |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/scene_save.odin` | recognise `constructor_data` as a class constructor |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/NodeGraph/api.odin` | inspector action `user_data` for applies/invoke |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/NodeGraph/widget.odin` | built-in inspector action signatures |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export scene constructor data and user signal connection |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/deps.odin` | re-export the new class/signal names |
| `Engine/src/Modules/BF_UI/CalcUI/docs/extending.md` | document class type, access role, user signals and data-carrying constructors |
| `Engine/src/Modules/BF_UI/CalcUI/docs/accessibility.md` | document class `access_role` |
| `Engine/src/Modules/BF_UI/CalcUI/docs/node-graph.md` | document previews, graph style and action user data |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document user signal connections and class signals |
| `Engine/src/Modules/BF_UI/Context.odin` | preview/action/signal bindings and class constructor/access/signal ownership |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 14 facade implementation and vtable entries |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 14 node graph and custom widget tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 14 facade coverage status |

## Files touched (Wave 13)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v29 facade ABI: NodeGraph, inspector and custom widget entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/NodeGraph/api.odin` | free the previous node title when setting a title |
| `Engine/src/Modules/BF_UI/Context.odin` | graph callback/policy/configure bindings and custom widget class/widget ownership and cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 13 NodeGraph and custom widget facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 13 node graph and custom widget tests |
| `Engine/src/Modules/BF_UI/README.md` | Wave 13 facade coverage status |

## Files touched (Wave 12)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v28 facade ABI: rich text, chart, canvas, vector drawing, virtual list, 2D gizmo, file viewer and audio player |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export the new chart, canvas, vector, virtual-list, rich-text, file-viewer and audio queries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_chart.odin` | `chart_selected` query |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_vector_drawing.odin` | `vector_drawing_clear` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_canvas.odin` | draw standalone backend textures in texture items |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document chart/vector queries and canvas backend textures |
| `Engine/src/Modules/BF_UI/Context.odin` | gizmo/canvas/file-viewer callbacks, virtual-list storage and audio binding lifetime |
| `Engine/src/Modules/BF_UI/Widgets.odin` | Wave 12 facade implementation and text ownership |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | Wave 12 facade and callback tests |
| `Engine/src/Modules/BF_UI/README.md` | facade coverage status |

## Files touched (Wave 11)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v27 facade ABI: pickers, palette, chat input, dialogs and file dialog |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export picker and chat input queries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_command_palette.odin` | signal selected command index on run |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document the palette selection signal |
| `Engine/src/Modules/BF_UI/Widgets.odin` | picker, palette, chat and dialog facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | picker, palette, chat and dialog facade test |
| `Engine/src/Modules/BF_UI/README.md` | facade coverage status |

## Files touched (Wave 10)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v26 facade ABI: container, separator, tab bar and image entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/texture.odin` | standalone backend texture field and draw/UV helpers |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/widget_data.odin` | `Separator_Opts.vertical` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_simple.odin` | standalone texture drawing, `Texture_Rect_Set_Texture`, `Make_Separator_Opts` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/deps.odin` | re-export the texture helpers |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export separator opts, texture rect setter and backend texture constructor |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/texture_rect_test.odin` (new) | standalone texture draw coverage |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document standalone textures and separator opts |
| `Engine/src/Modules/BF_UI/Context.odin` | record owned texture sizes |
| `Engine/src/Modules/BF_UI/Widgets.odin` | container and image facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | container and image facade test |
| `Engine/src/Modules/BF_UI/README.md` | facade coverage status |

## Files touched (Wave 9)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v25 facade ABI: menu icons, textures and control entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_popups.odin` | draw popup item icons and reserve their gutter |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_context_menu.odin` | draw context menu item icons |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_range.odin` | `progress_bar_value` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_buttons.odin` | `option_button_selected` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_simple.odin` | `item_list_selected` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_segmented.odin` | `segmented_selected` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_accordion.odin` | `accordion_set_open` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export the new queries and popup icon constants |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/menu_bar_test.odin` | icon gutter and field test |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document menu icons and new queries |
| `Engine/src/Modules/BF_UI/Context.odin` | owned textures, links and item-list ownership/cleanup |
| `Engine/src/Modules/BF_UI/Widgets.odin` | texture lifecycle and new control/menu-icon facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | control, texture and menu-icon facade tests |
| `Engine/src/Modules/BF_UI/README.md` | facade coverage and menu icon status |

## Files touched (Wave 8)

| File | Change |
| --- | --- |
| `Engine/src/Modules/BF_UI/Backend.odin` | packed-vertex field-offset ABI asserts |
| `Engine/src/Modules/BF_UI/Context.odin` | frame begin/end bracket, draw-service retry, cached alive count |
| `Engine/src/Modules/BF_UI/Service.odin` | `frame_begin` / `frame_end` call the bracket |
| `Engine/src/Modules/BF_UI/Systems.odin` | drain the input ring past the 64-event stack batch |
| `Engine/src/Modules/BF_UI/tests_multi_window.odin` | frame-pair, large-burst and stats tests |
| `Engine/src/Modules/BF_UI/README.md` | hardening status |
| `Engine/src/Modules/BF_GPU/UI_Render.odin` | growing descriptor pool, doubling UI buffers, ranged flushes |
| `Engine/src/Modules/BF_GPU/UI_Targets.odin` | ranged popup-buffer flushes |

## Files touched (Wave 7)

| File | Change |
| --- | --- |
| `Engine/src/Core/ui_widgets.odin` | v24 widget ABI: menu bar and menu button entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/layout.odin` | `.MenuBar` uses the horizontal box layout and content size |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/measure_width.odin` | `.MenuBar` box child measurement |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/accessibility.odin` | `.MenuBar` accessibility role |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_simple.odin` | menu bar kind registration |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_buttons.odin` | themed menu popups, item/flag controls and selection queries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export menu button operations |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/menu_bar_test.odin` (new) | menu bar layout and menu button popup/selection tests |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document menu bar layout and menu button operations |
| `Engine/src/Modules/BF_UI/Widgets.odin` | menu bar and menu button facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` | facade menu bar/button tests |
| `Engine/src/Modules/BF_UI/README.md` | facade coverage status |

## Files touched (Wave 6)

| File | Change |
| --- | --- |
| `Engine/src/Core/UI/ui_widgets.odin` | v23 widget ABI: `UI_Menu_Item`, `UI_Widget_Selected`, `UI_TABLE_SORT_*`, data table and menu entries |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/api.odin` | re-export table operations and `data_table_clear_rows` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Widgets/widget_data_table.odin` | `data_table_clear_rows` |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/data_table_test.odin` (new) | row clear resets selection and scroll |
| `Engine/src/Modules/BF_UI/CalcUI/docs/widgets.md` | document `data_table_clear_rows` |
| `Engine/src/Modules/BF_UI/Context.odin` | menu text ownership and selected-callback map lifetime |
| `Engine/src/Modules/BF_UI/Widgets.odin` | data table and context/popup menu facade implementation |
| `Engine/src/Modules/BF_UI/tests_widgets.odin` (new) | facade data table and menu tests |
| `Engine/src/Modules/BF_UI/README.md` | facade coverage status |

## Files touched (Wave 5)

| File | Change |
| --- | --- |
| `.gitmodules` | remove the duplicate `Engine/src/dependencies/Runa` submodule |
| `Engine/src/dependencies/Runa` (deleted) | Runa remains vendored under `CalcUI/src/GUI/dependencies/Runa` |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/types.odin` | `GUI_Options.partial_transparent_root` + `GUI` field |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/gui.odin` | apply the option at init |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/draw_build.odin` | allow partial with a transparent root when opted in |
| `Engine/src/Modules/BF_UI/CalcUI/src/Tests/partial_test.odin` (new) | default refusal + opt-in coverage |
| `Engine/src/Modules/BF_UI/CalcUI/docs/architecture.md` | document the opt-in |
| `Engine/src/Modules/BF_UI/Context.odin` | create the GUI with `partial_transparent_root` |
| `Engine/src/Modules/BF_UI/README.md` | partial-redraw status |
| `Engine/src/Modules/BF_GPU/UI_Render.odin` | direct path ignores partial; glass forces a full layer repaint |
| `Engine/src/Modules/BF_GPU/UI_Draw.odin` | comment updated |

## Files touched (Wave 4)

| File | Change |
| --- | --- |
| `Engine/src/Modules/BF_UI/Context.odin` | pointer capture limited to pointer-handling controls, not passive panels |
| `Engine/src/Modules/BF_UI/tests_multi_window.odin` | passive-panel capture assertion |
| `Engine/src/Modules/BF_UI/README.md` | pointer-capture status |
| `Engine/src/Modules/BF_GPU/Window.odin` | gate game mouse motion/buttons/wheel on `ui_capture_pointer`, release tracking, relative-mode bypass |
| `Engine/src/Modules/BF_Input/Mod.odin` | comment updated for pump-side pointer capture |

## Files touched (Wave 3)

| File | Change |
| --- | --- |
| `Engine/src/Core/ui_widgets.odin` (new) | `UI_Widget_Service` facade: `root`, panels, labels, buttons, check boxes, text boxes, text/enabled edits, `backdrop_blur` in `UI_Widget_Style` |
| `Engine/src/Modules/BF_UI/Widgets.odin` (new) | facade implementation; owns cloned names/text, callback trampolines, `GUI_TO_CONTEXT` |
| `Engine/src/Modules/BF_UI/Context.odin` | widget table lifetime, `window_id` / `input_focus` |
| `Engine/src/Modules/BF_UI/Service.odin` | wires `context_set_window` / `context_set_input_focus` |
| `Engine/src/Modules/BF_UI/Backend.odin` | `supports_backdrop_blur = true` |
| `Engine/src/Modules/BF_GPU/UI_Draw.odin` | queue-based uploads, `frame_has_glass`, `gpu_ui_frame_drawable`, `gpu_ui_frame_has_glass` |
| `Engine/src/Modules/BF_GPU/UI_Render.odin` | async upload drain, `vulkan_ui_draw` split, retained layer + composite pipeline, backdrop capture + mip chain |
| `Engine/src/Modules/BF_GPU/Post_Chain.odin` | folds the overlay into the composite when it targets the swapchain |
| `Engine/src/Modules/BF_GPU/Vk_Frame.odin` | UI pass gated on `gpu_ui_frame_drawable()` |
| `Engine/src/Modules/BF_GPU/Shaders/Passes/UI/ui.frag` | glass branch sampling the backdrop |
| `Engine/src/Modules/BF_GPU/Shaders/Passes/UI/ui.vert` | push constant extended with the mip count |
| `Engine/src/Modules/BF_GPU/Shaders/Passes/UI/ui_layer.vert` (new) | fullscreen triangle for the layer blit |
| `Engine/src/Modules/BF_GPU/Shaders/Passes/UI/ui_layer.frag` (new) | layer sample |
| `Engine/src/Modules/BF_Editor/mod.odin` | rebuilt on `Core.UI_Service` + `Core.UI_Widget_Service` only; glass demo panel |

## Files touched (Waves 1–2)

| File | Change |
| --- | --- |
| `Engine/src/Core/ui_draw.odin` | capture/cursor/clipboard/scale/window/text-area/open-url entries on `UI_Input_Source_ABI`; `Mouse_Leave`, `Focus_Lost`, `Ime_Editing` kinds; IME fields; version 3 |
| `Engine/src/Core/ui_service.odin` (new) | `UI_Service`, `UI_Context_Settings`, `UI_Stats`, `UI_SERVICE_NAME` |
| `Engine/src/Modules/BF_UI/Service.odin` | Core service ABI aliases, `get_gui` vtable entry |
| `Engine/src/Modules/BF_UI/Backend.odin` | packed-buffer cache; float compositing; `open_url`; partial flag |
| `Engine/src/Modules/BF_UI/Context.odin` | window size/scale discovery, capture queries, cursor/clipboard/IME sync, accessibility, focus/leave handling, idle gating |
| `Engine/src/Modules/BF_UI/Systems.odin` | publishes `set_capture` after input |
| `Engine/src/Modules/BF_UI/Mod.odin` | `Access_Register`, UIInput version check |
| `Engine/src/Modules/BF_GPU/Window.odin` | capture suppression, key repeats, focus/leave/pixel-size events, cursor cache, clipboard, IME text + area, `open_url`, window handle, pixel density, mouse capture |
| `Engine/src/Modules/BF_GPU/UI_Draw.odin` | stores `partial` / `dirty_rect` |
| `Engine/src/Modules/BF_GPU/UI_Render.odin` | scissor to the dirty rect for a partial frame |
| `Engine/src/Modules/BF_UI/CalcUI/src/GUI/Core/input.odin` | `Insert`, `F1`–`F12` in `Key` |
| `Engine/src/Modules/BF_UI/CalcUI/src/Platform/events.odin` | SDL mapping for Insert/F-keys |
| `Engine/src/Modules/BF_Editor/mod.odin` | service-only (`Core.UI_Service` + `get_gui`), no `BF_UI` import |
| `Engine/src/Modules/BF_UI/README.md` | updated integration status |

---

## Validation

- Wave 23: `odin check Engine/src/Core -no-entry-point`,
  `odin check Engine/src/Modules/BF_UI -no-entry-point` and
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` pass (the editor
  check reports only the existing schema warnings);
  `odin check src/GUI -no-entry-point` passes in CalcUI;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 30
  tests including the new text, menu, picker, table and panel cases, with no
  leak or bad-free reports. No interactive editor run or GPU draw was
  performed.
- Wave 22: `odin check Engine/src/Core -no-entry-point`,
  `odin check Engine/src/Modules/BF_UI -no-entry-point`,
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` and
  `odin check Engine/src/Modules/BF_UI/CalcUI/src/GUI -no-entry-point` pass;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 29
  tests including the new model-info, enumeration, identity, entity-query and
  component-type cases, with no leak or bad-free reports. No interactive editor
  run or GPU draw was performed.
- Wave 21: `odin check src/GUI -no-entry-point` passes in CalcUI;
  `odin check Engine/src/Core -no-entry-point`,
  `odin check Engine/src/Modules/BF_UI -no-entry-point` and
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` pass (the editor
  check reports only the existing schema warnings);
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 29
  tests including the new inspector description, action enumeration and
  creation-menu cases, with no leak or bad-free reports. No interactive editor
  run or GPU draw was performed.
- Wave 20: `odin check src/GUI -no-entry-point` passes in CalcUI;
  `odin check Engine/src/Core -no-entry-point`,
  `odin check Engine/src/Modules/BF_UI -no-entry-point` and
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` pass (the editor
  check reports only the existing schema warnings);
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 29
  tests including the new NodeGraph reroute, geometry, region, colour and
  derived-value cases, with no leak or bad-free reports. No interactive editor
  run or GPU draw was performed.
- Wave 18: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI; `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes all 40 tests including the new
  scene-reuse/data-constructor case. `odin check Engine/src/Core -no-entry-point`
  and `odin check Engine/src/Modules/BF_UI -no-entry-point` pass;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all
  26 tests including the new scene-document, constructor-override and
  diagnostic cases, with no leak or bad-free reports. No interactive editor run
  or GPU draw was performed.
- Wave 17: `odin check src/GUI -no-entry-point` passes in CalcUI;
  `odin check Engine/src/Core -no-entry-point` and
  `odin check Engine/src/Modules/BF_UI -no-entry-point` pass;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all
  25 tests including the new theme-authoring, scene-file and form-helper cases,
  with no leak or bad-free reports. No interactive editor run or GPU draw was
  performed.
- Wave 16: `odin check Engine/src/Core -no-entry-point`,
  `odin check Engine/src/Modules/BF_UI -no-entry-point` and
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` pass (the editor
  check reports only the existing schema warnings);
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all
  22 tests including the new widget-state and animation cases, with no leak
  or bad-free reports. No interactive editor run or GPU draw was performed.
- Wave 15: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI; `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes all 39 tests including the new source and
  item-list clear cases. `odin check Engine/src/Core -no-entry-point`,
  `odin check Engine/src/Modules/BF_UI -no-entry-point` and
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` pass (the editor
  check reports only the existing schema warnings);
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 20
  tests including the Wave 15 constructor, source, tooltip, chart-label and
  graph-action cleanup cases, with no leak or bad-free reports. No interactive
  editor run or GPU draw was performed for these items.
- Wave 14: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI; `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes all 36 tests. `odin check
  Engine/src/Modules/BF_UI -no-entry-point` passes and `odin test
  Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 18 tests,
  including the Wave 14 preview, style, inspector action, custom signal,
  accessibility and scene constructor cases with no leak or bad-free reports.
  No interactive editor run or GPU draw was performed for these items.
- Wave 13: `odin check Engine/src/Modules/BF_UI -no-entry-point` passes and
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 17
  tests, including the new node graph and custom widget facade cases (no leak or
  bad-free reports in the node graph case). CalcUI's `odin check src/GUI
  -no-entry-point` passes and `odin test src/Tests -define:ODIN_TEST_THREADS=1`
  passes all 36 tests. No interactive editor run or GPU draw was performed for
  these items.
- Wave 12: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI, and `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes all 36 tests. `odin check
  Engine/src/Modules/BF_UI -no-entry-point` passes and `odin test
  Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes all 15 tests
  including the new heavy-widget/callback case. `odin check
  Engine/src/Modules/BF_Editor -no-entry-point` passes with only the existing
  schema warnings. No interactive editor run or GPU draw was performed for
  these items.
- Wave 11: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI, and `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes all 36 tests. BF_UI's new
  picker/palette/chat/dialog test and the 13 existing suites pass (14 total)
  in a temporary copy of the tree with the untracked `BF_UI/Hud.odin` and
  `Core/tests_map_service.odin` removed and BF_UI's `Mod.odin`/`Systems.odin`
  restored to HEAD, because the working tree's HUD refactor does not compile
  yet. No interactive editor run was performed for these items.
- Wave 10: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI; `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes 36 tests including the two new
  standalone-texture draw cases. BF_UI's new test passes in a temporary copy
  of the tree: the working tree's untracked `Engine/src/Core/hud_service.odin`
  fails to compile with the installed Odin nightly (`&desc` on a procedure
  parameter), so the copy was checked with that untracked file's local
  binding patched; `odin test Engine/src/Modules/BF_UI` passes all 13 tests in
  that copy. No interactive editor run or GPU texture draw was performed for
  these items.
- Wave 9: `odin check src/GUI -no-entry-point` and `odin check src/Tests
  -no-entry-point` pass in CalcUI; `odin test src/Tests
  -define:ODIN_TEST_THREADS=1` passes 34 tests including the new icon-gutter
  case. `odin check Engine/src/Modules/BF_UI -no-entry-point`,
  `odin check Engine/src/Modules/BF_Editor -no-entry-point` and
  `odin check Engine/src/Modules/BF_GPU -no-entry-point` pass;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes 12
  tests including the control, texture and menu-icon facade cases. No
  interactive editor run or GPU texture draw was performed for this item.
- Wave 8: `odin check Engine/src/Modules/BF_UI -no-entry-point` and
  `odin check Engine/src/Modules/BF_GPU -no-entry-point` pass;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes 10
  tests including the new frame-pair, 150-event drain and stats-count cases.
- `rune build EDITOR`, `rune build DEBUG` and `rune build ASSET_CONVERTER` all
  pass; each module was also built standalone as a DLL with `odin build
  -build-mode:dll` (BF_UI, BF_Editor, BF_GPU).
- `rune build DEBUG` builds the runtime profile.
- `rune build ASSET_CONVERTER` still builds the CalcUI-raw tool.
- `BF_GPU_CAPTURE=1 BF_GPU_CAPTURE_FRAME=20` on the editor renders the sidebar
  and the frosted glass panel over the 3D scene, with no validation errors,
  `SYNC-HAZARD` reports or `[BF_UI]` warnings in the run log.
- The widget facade was exercised through the rebuilt `BF_Editor`, which no
  longer imports `BF_UI` or CalcUI; the log shows the context created at
  `1000x800, scale 1.00` and the panel built through `Core.UI_Widget_Service`.
- The composite merge was verified by instrumenting the branch: 12 frames, every
  one took the merged path (`use_ldr=false`, meshlet off), and
  `vulkan_ui_draw` ran exactly once per frame (no duplicate draw).
- Wave 4: `odin check` passes for BF_UI, BF_GPU and BF_Input;
  `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes its 4
  tests (including the passive-panel capture assertion) and
  `odin test Engine/src/Modules/BF_GPU -define:ODIN_TEST_THREADS=1` passes 193
  tests. No interactive editor run was done for this item.
- Wave 5: `odin check` passes for CalcUI `src/GUI`, CalcUI `src/Tests`, BF_UI
  and BF_GPU; `odin test src/Tests -define:ODIN_TEST_THREADS=1` in CalcUI
  passes 30 tests including the two new transparent-root partial tests; BF_UI
  passes 4 tests and BF_GPU passes 193 tests. No interactive editor run was
  done for this item either.
- Wave 6: `odin check` passes for CalcUI `src/GUI` and BF_UI (v23 widget
  service). CalcUI tests pass 31 tests including the new clear-rows case (run
  from the CalcUI directory so the font asset resolves); BF_UI passes 6 tests
  (4 existing plus the data-table and menu facade coverage). BF_UI was checked
  against a clean `Core` tree because the workspace carried an unrelated
  in-flight Core package split.
- Wave 7: `odin check src/GUI -no-entry-point` passes and
  `odin test src/Tests -define:ODIN_TEST_THREADS=1` passes 33 tests including
  the two new menu bar/menu button cases. BF_UI passes 7 tests including the new
  menu bar facade case (checked in a temporary Core copy with a stub for an
  unrelated in-flight `sdk_mapdb.odin` helper).
- The retained layer was verified against a glass-free build of the same panel:
  output identical to the direct path, no validation errors. With glass present
  the editor uses the direct path by design.
- Wave 1/2: a temporary floating panel rendered through
  `bf_ui_backend_submit_composite` (test removed), and the editor reported the
  real window size with no accessibility or IME warnings.
- `odin test Engine/src/Modules/BF_UI -define:ODIN_TEST_THREADS=1` passes 4
  multi-window tests: window-id routing, `window_id = 0` broadcast, input
  focus handoff, popup-window ownership, and capture ORing across contexts.

## Caveats from this wave

- Wave 23 `rich_text_label_set_text` keeps the clone on the context's
  `widget_text` arena and skips unchanged text, while the other text setters
  (`command_palette_set_text`, `search_field_type`, `chat_input_type`,
  `rich_text_editor_insert`, `color_picker_type`) let CalcUI clone their
  input. `popup_menu_add_item` clones non-separator labels into the same
  per-widget item storage as `popup_menu_set_items`, so the two can be mixed
  and context destroy frees everything. `data_table_column_width` runs the
  table's layout for its current content rect and returns 0 for an invalid
  table or column. `widget_close_panel` hides the widget after unfloating it;
  it remains alive for later reuse. `UI_Widget_Service` v39 is an ABI bump,
  so consumers must be rebuilt.
- Wave 22 queries read the live model; no `^Node_Graph` pointer is exposed, so
  graph evaluators that traverse wires/ports directly still use CalcUI. Indexed
  enumeration is alive-only and matches `node_graph_node_count` /
  `node_graph_wire_count` / `node_graph_region_count`; `node_graph_port_at`
  remains the index-based port lookup while `node_graph_port_at_position`
  hit-tests. Ports created through typed facade descriptors carry the
  descriptor's zero/default value, so `node_graph_port_default_value` usually
  returns true (Bool false for an omitted descriptor value) unless a port was
  created without a descriptor default. `node_graph_set_component_colours`
  affects channel pins created afterwards, matching CalcUI, and
  `node_graph_create_node_by_type_index` follows the order of
  `node_graph_type_name`.
- Wave 21 inspector descriptions are snapshots: `node_graph_inspector_desc`
  rebuilds the description on every call, so later graph edits are not
  reflected in an existing handle. Strings, string values, tooltips, options
  and action metadata borrow memory owned by the description, graph or action
  binding until the handle is freed, an action is re-registered, or the context
  is destroyed; the context also frees handles a caller leaves open.
  `applicable_only` action queries re-run each action's `applies` predicate, so
  the predicate should stay side-effect free. Both creation-menu helpers take
  graph-space coordinates; `node_graph_open_create_menu` clears the pending
  connection while `node_graph_drop_on_empty` preserves it for a filtered menu
  started by `node_graph_begin_pending_connection`. `UI_Widget_Service` v37 is
  an ABI bump, so consumers must be rebuilt.
- Wave 20 node graph geometry and hit-test helpers follow CalcUI's coordinate
  conventions: `node_graph_node_rect`, `node_graph_port_pos` and
  `node_graph_region_rect` return graph-space geometry, while
  `node_graph_screen_pos` / `node_graph_graph_pos` and the hit tests
  (`_node_at`, `_wire_at`, `_port_at_position`) use window coordinates and the
  graph widget's content rect. `node_graph_set_reroute_conversion_types` takes
  `UI_Widget_String` inputs borrowed for the call. Colour queries return false
  for an invalid graph, node, port, wire or region; region title text is
  copied into the caller buffer. `node_graph_port_at` still reads a port by
  index; the position-based hit test is `node_graph_port_at_position`.
  `node_graph_inspector_desc` / inspector action enumeration and creation-menu
  helpers were CalcUI-only until Wave 21. `UI_Widget_Service` v36 is an ABI
  bump, so consumers must be rebuilt.
- Wave 19 built-in signals are keyed by widget and signal; connecting replaces
  any constructor callback already bound to the same signal for that widget,
  and disconnecting restores it where the constructor set one. Signal data text
  is borrowed for the callback. `data_table_set_filter` stores its text in the
  widget-text slot, so replacing the filter or freeing the widget releases it,
  while `data_table_column` titles are borrowed until the column is changed or
  the widget is freed. `set_grid_*_tracks` copies tracks through CalcUI's grid
  storage and an empty track list clears them. `widget_type` returns `.Panel`
  for an invalid handle. `UI_Widget_Service` v35 is an ABI bump, so consumers
  must be rebuilt.
- Wave 18 parsed scene documents live on the context allocator under opaque
  handles; `scene_doc_node_info`, `scene_doc_node_property` and
  `scene_report_entry` borrow string pointers from the document or context until
  the document is destroyed, the next scene operation replaces the report, or
  the context is destroyed. `scene_register_constructor` rejects a nil callback
  and out-of-range widget types, replaces any previous registration and frees
  its binding. CalcUI has no call to restore a built-in constructor except
  registering one directly; a direct `Scene_Register_Constructor` call after a
  facade override leaves the facade binding allocated until context destroy.
  `scene_parse` and `scene_instantiate` use the same last-report slot as
  `scene_load`. `UI_Widget_Service` v34 is an ABI bump, so consumers must be
  rebuilt.
- Wave 17 theme authoring mutates the context's current theme; `theme_make`
  installs a fresh empty `Theme_Make()` theme. Class, variation, color,
  constant, font-size and stylebox names are cloned onto the context's
  `widget_names` lifetime list until context destroy, so replacing a key leaves
  the previous clone allocated. A zero `UI_Theme_Style.fields` or
  `UI_Theme_Text_Style.fields` infers fields from non-zero values like CalcUI;
  set explicit `UI_STYLE_FIELD_*` / `UI_TEXT_FIELD_*` bits to write a zero
  value or select a zero enum value. `UI_Widget_Service` v33 is an ABI bump,
  so consumers must be rebuilt.
- Wave 17 scene loading uses CalcUI's loader, so scene-created widget names and
  text live in the GUI arena rather than the facade's text maps;
  `scene_save` writes CalcUI's supported properties and omits runtime content.
  `scene_report` returns the last load's diagnostics text and
  `scene_report_has_errors` its error flag; a failed `scene_load_file` stores a
  read-error message in the same slot. Scene parse/instantiate reuse and
  built-in constructor override registration were CalcUI-only until Wave 18.
- Wave 17 `make_form` / `form_row` are layout helpers only: the form is a VBox,
  each row is an HBox containing a generated label named `<row>Label`, and the
  caller creates the control under the returned row with zero offsets. They do
  not choose control styles or auto-create fields, and `form_row` allocates its
  temporary label name with the context allocator.
- Wave 16 string setters (`set_name`, `set_variation`, `set_text_rules`,
  `set_access_name`, `set_access_description`, `set_access_value`) clone
  their input into the context's `widget_names` arena; replacing a string
  leaves the previous clone allocated until context destroy. `set_style`
  maps `UI_Widget_Style`, not CalcUI's full `Style`, and replaces the
  widget's local style as-is. `widget_free` cannot destroy the root and
  releases facade-owned maps for the subtree; `widget_hit_test` uses window
  coordinates and returns 0 for no hit.
- Wave 16 animation values mirror scalar, vec2 and colour only; a mismatched
  pair or `.None` returns 0. Completion callbacks receive the packed widget
  and animation id; a stopped or completed animation is gone from CalcUI, so
  `animation_info`/`_value`/`_state` return false/-1 afterwards. Easing is
  context-free. `UI_Widget_Service` v32 is an ABI bump, so consumers must be
  rebuilt.
- Wave 15 source callbacks borrow their strings until the end of the frame;
  the facade copies only string headers into per-widget scratch storage and does
  not clone text. A custom source overrides the facade-owned rows; clearing it
  restores them, and `virtual_list_clear`/`_add` still edit the owned rows while
  a custom source is active. `make_tabs` is a layout child like
  `make_tab_container`, and a popup panel attaches under the root. The tooltip
  enable flag is GUI-wide. Chart series names remain owned until context destroy
  while replaced labels free early. Pruning runs in `frame_begin`, so a freed
  widget's bindings release on the next rendered frame; context destroy still
  frees anything left. `UI_Service` v6 and `UI_Widget_Service` v31 are ABI bumps,
  so consumers must be rebuilt.
- Wave 14 node previews are looked up by graph model and node type name; a
  re-registered type with a nil preview clears the callback. `UI_Graph_Style`
  exposes the override fields only, not CalcUI's resolved metrics, and a zero
  field keeps the theme value. Custom inspector action callbacks receive the
  selection kind and counts in `UI_Graph_Selection`, not the summary title and
  node type; action bindings and strings live until context destroy (replacing
  an action frees its previous strings), and Wave 15 prunes a graph widget's
  action bindings after the widget is freed. `UI_Widget_Type`,
  `UI_Access_Role` and access state bits mirror CalcUI's enum order and must be
  updated if CalcUI changes them.
- Wave 14 custom class signals are declared on the class and connected/emitted
  through the facade; signal payload types outside bool/int/float/vec2/vec3,
  colour and string arrive as `None`. Custom class access hooks borrow any name,
  description or value text pointers the hook writes, and CalcUI relations are
  not exposed through the ABI. A custom scene constructor callback returns the
  packed widget handle and should allocate through the active host context; an
  Odin `proc "c"` callback that calls facade methods must restore that context
  itself. CalcUI classes still describe hooks and user pointers only for
  facade-registered classes; the full CalcUI custom class surface remains
  available directly.
- Wave 13 NodeGraph callbacks (node/wire double-click, connect-failed), type
  configure hooks and connection-policy callbacks all carry a consumer user
  pointer and look up the facade context from the CalcUI GUI. Node-type previews,
  custom inspector action registration, custom scene constructors and graph
  style overrides were still CalcUI-only until Wave 14. `node_graph_set_callbacks`
  clears any callback not supplied in the current call.
- Wave 13 custom widget classes exposed the core hooks before Wave 14 added
  custom signals, the accessibility metadata hook, scene constructors and the
  class type override; custom widgets still default to the `.Panel` widget type
  unless `base_type` asks otherwise. Hook callbacks draw through the facade's
  `custom_draw_*` helpers, and a widget left alive at context destroy has its
  destroy hook run before CalcUI shuts the tree down.
- Partial repaint still requires a visual-only change. Layout, arrangement,
  theme, hit-test and float changes invalidate the draw list, so those frames
  repaint the whole layer. Direct-path frames (glass, `BF_UI_LAYER=0`) always
  draw the full list.
- The transparent-root opt-in is per-GUI and deliberate: using it with CalcUI's
  SDL/software backends would leave pixels outside the dirty rectangle stale.
- Removing the engine-level Runa submodule changes clone setup: Runa is now
  fetched only through CalcUI's recursive submodule.
- Capture is published once per `.PreUpdate`, so it applies to the next window
  pump: the click that focuses a UI control can still reach the game.
- Keyboard capture is limited to text-entry widgets (text boxes, search fields,
  number/spin inputs, combos and value pickers, rich-text/chat/command palette).
  A focused button does not capture the keyboard, so clicking a HUD button does
  not steal WASD from the game.
- Pointer capture withholds game mouse motion/buttons/wheel only while a
  pointer-handling control is hot or active. Passive panels do not capture and
  relative mouse mode bypasses the gate, so camera look over the viewport still
  works. The capture state is published after `.PreUpdate`, so it still lags the
  pump by one bank of events.
- DPI plumbing follows `SDL_GetWindowPixelDensity`; the window is still created
  without `HIGH_PIXEL_DENSITY`, so density is 1 until the renderer opts in.
- The accessibility bridge is installed on Windows, but its screen-reader
  behaviour was not exercised by an automated test.
- **Glass disables the retained layer.** A frosted shape samples the live
  scene, so a frame containing glass is drawn directly; baking it into a
  retained layer would freeze the backdrop. A UI that uses glass therefore
  gives up the layer's idle-frame savings.
- The retained layer costs one extra offscreen pass whenever the UI changes and
  a fullscreen-quad blend every frame, bounded to the UI's content rect. For a
  one-command HUD that is a wash; it pays off as the command count grows.
- The glass capture is one blit chain per glass frame (+~10 tiny blits); it is
  skipped entirely when no command has `glass` set.
- `BF_UI_LAYER=0` is the escape hatch if the layer misbehaves on a driver.
- The meshlet pass still re-targets the swapchain after the post chain, so a
  meshlet frame falls back to the standalone UI pass. That ordering predates
  this work.
- Context menus position in window coordinates because the facade attaches them
  under the root, and popup menus open at the pointer. Both deliver one
  selected-index callback per menu.
- `data_table_clear_rows` only clears the table's own rows; a table fed by a
  custom `Table_Source` keeps its source data.
- Menu bars now lay their `Menu_Button` children out through the box layout, so
  per-button `Top_Left` offsets that older examples used are ignored; give the
  button a `min_size` or style size flags instead. Menu button popups reserve
  the check gutter once any row has been checked, and menu icons remain
  CalcUI-only.
- Menu bar item labels and titles are cloned by the facade, but changing the top
  level menu list means creating another menu button; only the rows of an
  existing button are replaceable.
- Growing the UI descriptor pool waits for the render device before dropping
  the old pool; growth is rare and only happens once atlas pages exceed the
  initial 64-set budget. The UI service vtable version is unchanged because
  the ABI shape did not change; only `frame_begin`/`frame_end` semantics did.
- A host that drives one frame manually should call `frame_begin` then
  `frame_end`; calling begin twice inside an unclosed frame reuses that frame,
  and an end without its begin is ignored.
- Wave 9 menu icons are standalone textures uploaded through
  `create_texture` (RGBA8 pixels, full-texture UV), not CalcUI atlas regions.
  The facade owns ids from `0x4000_0000` upward and frees them on context
  destroy, so a destroyed icon must be recreated afterwards. A context menu row
  with an icon shows the icon instead of its check tick.
- The new controls fall back gracefully when the owning widget kind does not
  match: `get_checked`, `get_selected` and `get_text` return false/-1/empty.
  Item-list rows are owned by the facade and freed with the context; Wave 15
  exposes `item_list_clear` to clear them.
- Link button callbacks use the pressed callback signature and return true to
  suppress `open_url`; without a callback the link opens through the existing
  backend `open_url` path.
- Wave 10 image widgets draw facade-created standalone backend textures; an
  atlas `Texture` still works through CalcUI directly, but the facade only
  maps ids it owns from `create_texture`. `texture_update` and `texture_free`
  remain atlas-only; `destroy_texture` owns the standalone lifecycle.
- The new container constructors take offsets like panels, so layout children
  pass zero offsets while standalone containers can be placed like any other
  facade widget. A separator created through the facade uses
  `Make_Separator_Opts`; `Make_Separator` remains as the CalcUI-only wrapper.
- Wave 11 palette commands are registered with no CalcUI action; the facade
  routes the picked command index through the widget's `on_item_selected`
  signal. A chat input submit callback receives only the widget handle because
  the shared pressed trampoline drops the submitted text; read the last line or
  the text accessor when the text matters. Dialogs, the palette and the file
  dialog attach under the root, so their offsets are root-relative. The file
  dialog still browses with the host filesystem from its path field.
- Wave 12 virtual lists use facade-owned string rows with optional stable
  keys; Wave 15 adds custom `UI_List_Source` callbacks through the facade.
  Chart series names and rich-text rule strings are owned by the facade until
  context destroy; chart labels are owned separately and free their previous
  clones when replaced. Canvas paint callbacks run during CalcUI's update
  pass; text added from the callback is refreshed each paint, while text added
  without a paint callback lives until `canvas_clear` or context destroy.
- Wave 12 audio-player `is_playing`/`position`/`length` read the widget's
  mirrored fields, which CalcUI refreshes when the player draws; the binding
  and `audio_volume`/`set_audio_volume` operate on the GUI-wide audio state.
- Wave 12 `make_gizmo` uses its base size and scale limits only at creation;
  `set_gizmo_state` updates transform, mode and snaps. File-viewer selected and
  load callbacks share the single `user` pointer; the load callback receives
  the widget handle and populates entries through the facade.

---

## Remaining

- Multi-window routing is covered by `tests_multi_window.odin` (window-scoped
  events, `window_id = 0` broadcast, input focus handoff, popup-window
  ownership, capture ORing) and wired into `rune test` and CI.
- The widget facade now covers sliders, scroll containers, trees, asset grids,
  split buttons, tooltips, shortcuts, panel tear-off, data tables, menu bars,
  menu buttons, context menus, popup menus, menu icons, toggle switches,
  progress bars, spin boxes, number inputs, ratings, option buttons, item lists,
  segmented controls, accordions, toasts, link buttons, layout containers
  (grid, margin, center, panel, flow, aspect, reference, separator, tab bar),
  image widgets (texture rect and nine patch), the colour/date/time/emoji
  pickers, command palette, chat input, accept/confirmation dialogs, the file
  dialog, rich text editor/label, file viewer, chart, canvas, vector drawing,
  2D gizmo, virtual list and audio player.
- The original review's ABI/lifecycle gap (item 7) and hot-path finding (item 7)
  are closed by Wave 8, and the menu-icon, control-coverage, container and
  image-rect open surface is closed by Waves 9-10, with the pickers, palette,
  chat and dialog surface closed by Wave 11, the remaining heavy widgets closed by
  Wave 12, and the NodeGraph package/inspector plus custom-widget classes closed
  by Wave 13. Wave 14 closes the remaining CalcUI-only surfaces: NodeGraph
  node previews, graph style overrides, custom inspector action registration,
  and custom widget base types, named signals, accessibility metadata and scene
  constructors. Wave 15 closes the remaining facade gaps: Tabs, ScrollArea,
  PopupPanel and Tooltip constructors, custom `Table_Source`/`List_Source`
  callbacks, item-list clearing, chart-label and graph-action binding cleanup,
  and the `UI_Service.wants_pointer` query. Wave 16 closes the remaining
  per-widget state/property surface, focus/pointer/event controls,
  accessibility widget setters and the animation facade. Wave 17 closes the
  last open facade items: theme authoring (`theme_make` / `theme_set_*`,
  variations and queries), scene-file load/save/find/report access, and the
  `make_form` / `form_row` form helper. Wave 18 closes the remaining direct-API
  scene items: parsed-document reuse, node/property/dock queries, built-in
  constructor override registration and structured diagnostics. Wave 19 closes
  the built-in widget-signal gap and the remaining widget operations, layout
  controls and generic queries. Wave 20 closes the extra CalcUI NodeGraph
  reroute, dynamic-port, geometry and colour query helpers. Wave 21 closes the
  NodeGraph inspector description/action enumeration and creation-menu helpers,
  and Wave 22 closes the model/identity/enumeration surface: model info, indexed
  node/wire/region lookup, existence checks, entity field queries,
  component-type registration/colours and `node_graph_inspector_graph`.
  Consumers that evaluate a graph directly still need CalcUI's `^Node_Graph`
  for free-form traversal; the facade exposes the model values and identities
  it can mirror.
  Wave 23 closes the remaining public widget operations: command-palette and
  rich-text text access/typing, search/chat typing, colour-picker hex editing,
  combo-box and column-width queries, popup-menu append, number-input editing
  state and floating-panel raise/close. `data_table_clear_rows` still clears
  only the table's own rows; a table fed by a custom `Table_Source` keeps its
  source data until `data_table_clear_source` or `data_table_set_source`.
