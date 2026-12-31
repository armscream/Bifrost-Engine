<p align="center">
  <img src="../../assets/Bifrost_Engine_Emblem.png" alt="Bifrost Engine emblem" width="180">
</p>

# BF_GUI_Editor

[![CI](https://github.com/armscream/Ymir-Engine/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/armscream/Ymir-Engine/actions/workflows/ci.yml)
[![Version](https://img.shields.io/badge/BF__GUI__Editor-v0.1.0-informational)](BF_GUI_Editor.toml)
[![Language](https://img.shields.io/badge/language-Odin-blue)](https://odin-lang.org/)
[![Editor](https://img.shields.io/badge/editor-UI%20authoring-blueviolet)](../../../../README.md)
[![License](https://img.shields.io/badge/license-CEL%20%7C%20OCGL-orange)](../../../../LICENSE)
[![Status](https://img.shields.io/badge/status-work%20in%20progress-yellow)](../../../../README.md)

`BF_GUI_Editor` is Bifrost Engine’s editor-only CalcUI scene authoring panel for `BF_Editor`.

It edits a canonical `BF_UI`/CalcUI `Scene_Doc` through the scene-document service, with a WYSIWYG stage preview, hierarchy tree, data-driven inspector, declarative signal connections, host-backed undo/redo, and a Play mode that enables live preview input and logs scene signals.

> `BF_GUI_Editor` is under active development. Scene property coverage, panel interactions, and the `.scene` format follow the evolving `BF_UI` scene-document service.

## Design principles

- **The `Scene_Doc` is the document.** The editor stores no second scene model; hierarchy, inspector, canvas overlay, and preview all read and write the same CalcUI scene document.
- **Preview is a zoomed private copy.** The stage instantiates a copy of the scene with pixel-valued properties scaled by zoom, giving a crisp preview without a separate layout or render transform.
- **Edits go through the document service.** Property changes, rename, reparent, duplicate, delete, and widget creation use scene-document calls; `Model.odin` only holds pure helpers for presets, formatting, snapping, and the widget catalogue.
- **One undo stack.** Scene edits are pushed to the host editor’s external command stack as before/after scene text plus selection paths; drags and field edits coalesce into one command.
- **Descriptors drive the inspector.** Fields are generated from `UI_Scene_Property_Desc` metadata, with raw custom properties preserved for keys outside the descriptor set.
- **Signals are declarative data.** Signal connections (`signal`, source path, target path, method) are part of the scene document and are previewed live in Play mode.

## Architecture

### Data flow

```text
BF_UI scene service (Scene_Doc)
        │
        ├── hierarchy tree / inspector / widget catalogue
        ├── zoom-scaled preview copy -> CalcUI instantiate into stage
        └── canvas overlay -> move/resize/snap/align -> Scene_Doc property edits
        │
        ├── host undo stack <- before/after scene text snapshots
        └── Play mode -> preview input enabled + scene signal handler -> event log
```

### Panels and surfaces

| Surface | Key | Host / role |
| --- | --- | --- |
| UI Editor | `gui_editor` | `.Center` tool panel with toolbar, stage, and status/event rows |
| UI Hierarchy | `gui_editor_hierarchy` | Tab of the `level_editor` host |
| UI Inspector | `gui_editor` | `inspector` host tab titled `UI` |

### Subsystem map

| Area | Primary files |
| --- | --- |
| Module lifecycle, tools, hotkeys, dialogs, workspaces, asset open | `Mod.odin` |
| Panel build, document/file state, undo, toolbar actions, diagnostics | `UI.odin` |
| Widget catalogue, layout presets, number/rect helpers, snapping | `Model.odin` |
| Preview document, stage placement, zoom, canvas drag/resize/align, overlay | `Preview.odin` |
| Inspector fields, alignment, properties, signal connections | `Inspector.odin` |
| Hierarchy tree, selection sync, context menu, drag-reparent | `Tree.odin` |
| Rulers, origin axes, zoom widget, scrollbar chrome | `Viewport_Chrome.odin` |
| Tests | `tests_model.odin` |

## Capabilities

### Scene document and files

- New Scene creates a blank scene document with a root `Panel` (`anchors`, `offsets`, `bg`) and the default 960×540 stage viewport.
- Open parses `.scene` or `.txt` text through the `BF_UI` scene parser; Save serializes the canonical document back to text and writes atomically, appending `.scene` when no extension is given.
- File dialogs default to `assets/ui`; the panel tracks the current path, saved text, dirty state, and updates its title.
- The Asset Browser can open `.scene`/`.txt` files through the extension’s asset-open handler, revealing the UI Editor tool and loading the scene.
- Stage device presets cover 960×540, 1280×720, 1920×1080, 768×1024, 1280×800, and 390×844; the chosen preset is stored in the scene `[dock]` viewport and is undoable.

### Canvas editing and layout

- The stage viewport draws Godot-style rulers, origin axes, a zoom widget, and scrollbars; zoom ranges from 0.1x to 4x with fit-to-view that never magnifies past 100%.
- Pointer interaction supports left-click selection (Ctrl toggle, Shift range), hover outlines, multi-selection, and pan via middle mouse/right-drag or scrollbar drag. Escape cancels drags, reparents, panning, open context menus, and selection.
- Positionable widgets support move drags and an eight-handle resize box; drags snap left/center/right and top/center/bottom lines to sibling, parent, and stage guides within 6 px and draw snap guide lines. Resize enforces a minimum node size.
- Layout presets expose 16 anchor presets (`Top Left` through `Full Rect`, plus `Custom`) and convert existing anchors/offsets while preserving the widget’s screen rectangle.
- Alignment actions align selected widgets left/center/right or top/middle/bottom against the selection bounds.
- The hierarchy tree mirrors the canvas selection and supports drag-reparenting (with self/cycle rejection and undo), range/toggle selection, and a right-click menu for Duplicate, Delete, Move Up, Move Down, Add Panel, Add Label, and Add Button.
- The Add popup lists the widget catalogue in collapsible categories: Containers, Basic Controls, Input, Display, Lists & Data, and Menus & Popups. Each catalogued widget type appears exactly once, which `tests_model.odin` verifies.

### Inspector and properties

- The inspector reads the selected widget’s type, name, and path; single selection edits the name and layout preset, and multi-selection applies shared properties to every selected widget that accepts them.
- Descriptor-driven fields cover bool, int, float, text, enum options, colour/vector values, and multiline strings, with value validation before commit and reset/remove actions.
- Raw custom properties outside the descriptor set are listed and editable as exact scene text, and new custom properties can be added by key/value.
- Declarative signal connections are listed with signal, source path, target path (`.` for the scene root), and handler method, with add and remove actions.
- Property, name, preset, alignment, connection, and widget actions all commit through the host undo stack and rebuild the preview, tree, inspector, and diagnostics as needed.

### Preview and Play mode

- The live preview is built from a private copy of the scene; pixel properties (`offsets`, sizes, font sizes, borders, padding, radii, blur, shadows, and float positions/sizes) scale with zoom while non-numeric values are preserved.
- Skipped scene nodes are omitted from the preview while their children attach at the nearest live ancestor, matching CalcUI instantiation semantics.
- The preview maps document node UIDs to live widgets for hit testing, outlines, handles, and tree-hover highlighting.
- Play mode enables input on the preview root and installs a scene signal handler that writes events such as `pressed: Button -> .on_pressed(value)` to the panel’s event label; leaving Play removes the handler.

### Undo, diagnostics, and hotkeys

- Undo commands capture before/after scene text and selection paths, so undo/redo restores both the document and selection. Drags, field edits, and other interactions coalesce to one command per gesture.
- Diagnostics run `scene_doc_validate` after edits and display the count and most severe issue with its message and node; the row hides when there are no issues.
- Hotkeys: `F5` toggles Play; `Ctrl+Alt+N/O/S/Shift+S` handle New, Open, Save, Save As; `Ctrl+Alt+Z/Y` undo/redo; `Ctrl+Alt+D` duplicates, `Ctrl+Alt+Delete` deletes, and `Ctrl+Alt+F` fits the stage.
- The panel provides a status line, event log line, and issue line, plus the New/Open/Save/Save As/Undo/Redo/Play toolbar and device combo.

### Editor integration

- Registers the UI Editor tool, hierarchy and inspector dock pages, a workspace that groups them, dialogs for open/save, cancel and asset-open handlers, hotkeys, and an editor step for interaction/drag/preview updates.
- Uses host services for widgets, UI, file dialogs, scene-document operations, and extension-point calls; releases all widget/document state during deactivate while the shared UI context is still alive.

## Configuration and build

`BF_GUI_Editor` is enabled in `Project/config/project.toml` as an extension entry:

```toml
[[extensions]]
name = "BF_GUI_Editor"
enabled = true
version = { major = 0, minor = 1, patch = 0 }
```

`BF_GUI_Editor.toml` declares an `Editor` extension with `Editor_Only`, capability `Editor`, target `BF_Editor` (minimum 0.2.0), and non-optional dependencies on `BF_Editor` (0.2.0) and `BF_UI` (0.2.0).

Build and run through the Rune project profiles from `Project`:

```sh
cd Project
odin build ./rbs -out:rune.exe
./rune run EDITOR    # editor profile includes this extension
```

Run the extension tests directly:

```sh
odin test Engine/src/Extensions/BF_GUI_Editor -define:ODIN_TEST_THREADS=1
odin check Engine/src/Extensions/BF_GUI_Editor -no-entry-point
```

The extension is editor-only; headless project profiles disable `BF_Editor` and the editor extensions.

## Planned features

**Now**

- Keep the scene-document bindings aligned with the `BF_UI` scene property descriptors and widget catalogue, and grow headless coverage beyond the pure model helpers in `tests_model.odin`.
- Tighten canvas and tree edge cases around multi-select drag/resize, snapping guides, reparent cycles, undo coalescing, and validation reporting.

**Next**

- Extend inspector coverage automatically as additional CalcUI scene properties and widget constructors become descriptor-backed.
- Add authoring conveniences around layout presets, device stages, and scene reuse from the Asset Browser.

**Then**

- Align editor preview and Play semantics with runtime scene loading so a `.scene` authored here is parsed and instantiated identically by the game.

## Related documents

| Document | Description |
| --- | --- |
| [`README.md`](../../../../README.md) | Root project overview, module/extension layout, and test commands |
| [`Engine/src/Modules/BF_UI/README.md`](../../Modules/BF_UI/README.md) | CalcUI adapter, scene documents, signal connections, and widget facade |
| [`Engine/src/Core/UI/ui_widgets.odin`](../../Core/UI/ui_widgets.odin) | `UI_Widget_Service` ABI including scene document and diagnostic calls |
| [`Engine/src/Core/UI/ui_service.odin`](../../Core/UI/ui_service.odin) | `UI_Service` ABI and UI events |
| [`Engine/src/Core/Editor/editor_extension.odin`](../../Core/Editor/editor_extension.odin) | Editor extension point, tools, tabs, dialogs, and undo bridge |
| [`Engine/src/Core/Editor/file_dialog.odin`](../../Core/Editor/file_dialog.odin) | Editor file-dialog service |
| [`Engine/src/Modules/BF_GPU/README.md`](../../Modules/BF_GPU/README.md) | UI overlay rendering integration |
| [`Engine/src/Extensions/BF_Editor_Level/README.md`](../BF_Editor_Level/README.md) | Level authoring extension and shared editor integrations |
| [`Engine/src/Extensions/BF_Editor_Anim/README.md`](../BF_Editor_Anim/README.md) | Animation and Rig graph authoring panels |

## License

`BF_GUI_Editor` inherits Bifrost Engine’s license selection agreement. See the root [`LICENSE`](../../../../LICENSE) for the **Commercial Engine License (CEL)** and **Open Community Game License (OCGL)** options, with full texts under [`LICENSES/`](../../../../LICENSES).
