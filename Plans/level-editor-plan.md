# Bifrost Level Editor — Repository-Aligned Plan

**Project:** Bifrost Engine
**Primary language:** Odin
**Owner:** `Engine/src/Extensions/BF_Editor_Level` (extension)
**Host:** `Engine/src/Modules/BF_Editor` (module)
**UI:** `Engine/src/Modules/BF_UI` (module) + vendored CalcUI
**Status:** complete for the non-PCG/non-foliage scope as of 2026-12-17. Remaining PCG, foliage and PCG-socket work is listed in §20 and is out of the current scope.

**Landed (2026-12-17, latest):** Spline-driven terrain completion and terrain-method cleanup - `LEVEL_SPLINE_TERRAIN_MODE` adds `Smooth` (3x3 neighbourhood average with corridor falloff) and `Restore` (blend deformation deltas back to the undeformed base) with terrain undo labels, and `level_spline_clear_splat` erases a selected splat layer along the spline corridor with the same deterministic dithering/falloff (splat undo label `Clear splat along spline`). The Splines section adds the two modes and `Clear Splat to Spline`, gated with the terrain/splat controls. The shelved `Voxel`, `Marching_Cubes` and `Dual_Contour` terrain mesh method placeholders were removed from `Document.odin`, the Terrain panel, graph generation gating, tiled generation and tests; `.blevel` keeps its reserved method byte (written zero, ignored on read) so existing levels load. Plan closures: the cook library stays in `Engine/src/Tools/asset_cook`, and the optional GPU icon billboard pass is closed as not planned at the 128-icon UI-overlay cap. Headless tests cover smooth, restore and splat clearing; `BF_Editor_Level` passes 292 tests.

**Landed (2026-12-17, earlier):** Per-region and textured terrain decals plus MapDB entity layers — Core `Renderer_Service_ABI` appends `terrain_decals_configure_at`, `terrain_decal_stamp_shaped_at`, `terrain_decal_stamp_textured_at` and `terrain_decals_clear_at`. `BF_GPU` gives every terrain instance its own micro-decal layer (one combined storage buffer per frame slot) and a bounded textured-decal list; `Terrain_Root` carries the list header, the prototype terrain pipeline uses the shared bindless layout, and `Terrain.frag` samples textured marks (albedo, aligned rotation, normal/depth perturbation) and the generated terrain shader mirrors the same path through `Shader_Graph/emit.odin`. `BF_Editor_Level` decal records add `region_id`, `rotation` and an owned `texture` source persisted in additive `.blevel` section 25 (`DECAL_EXTRAS`), replay to per-region renderer instances, and the Sculpt Inspector exposes texture/rotation fields. Editor-only layers now include MapDB entity members persisted in additive `.blevel` section 26 (`LAYER_ENTITIES`) with name snapshots for recycled-index detection, entity-flag visibility sync, Scene Hierarchy filtering and selection/reparent/lock gating, Layers section entity assignment/clear, and `layer_entity_*` validation codes. Headless tests cover per-instance/textured decal layers, decal extras round-trip, entity layer membership/visibility/lock, persistence and stale-entity validation; `BF_GPU` passes 209 tests, `Shader_Graph` 20 and `BF_Editor_Level` 293.

**Landed (2026-12-17, earlier):** Per-pane viewport extension hooks and authoring icons — Core `Editor_Extension_Point` advances to v28, appending `viewport_view_proj` (pane view-projection/camera pose), pane-aware `set_pick_provider_pane`, `set_viewport_press_handler_pane` and `set_gizmo_object_pane` callbacks, plus `set_icon_provider` (`Editor_Icon_Entry { position, glyph, kind, selected, id, label }` and click callback). `BF_Editor` routes pick, press, gizmo begin/update/end and icon clicks through the pane under the pointer/focused pane while keeping one shared selection/gizmo/undo state; `icons.odin` projects host and extension icons into every pane using that pane's camera and rect (`EDITOR_ICON_SLOTS = 128 × 4`), stores pane/extension metadata for hit routing and queries extension icons per pane. `BF_Editor_Level` adds `Viewport_Panes.odin` (pane rect lookup, pane view-projection unprojection and pointer rays) and `Viewport_Icons.odin` (spline `S` and generator `G` icons with layer visibility, selection state and click selection); terrain pick, viewport terrain pick, brush press/drag/handle projection and drag rays now use the pointer pane's rect and view-projection instead of the focused ECS camera, and the level extension registers the v28 pick/press/gizmo/icon hooks with old-host fallbacks. Headless tests cover pane index routing, pane view-projection/ray selection, icon projection, extension icon hit routing, pick-provider pane dispatch and the spline/generator icon provider/click selection; `BF_Editor` passes 46 tests and `BF_Editor_Level` 282.

**Landed (2026-12-17, earlier):** Blender-style split viewports — `BF_GPU/View_Panes.odin` adds the renderer multi-view pass: Core `Renderer_Service_ABI` appends `set_view_panes` with `Renderer_View_Pane { rect, camera, debug_view }`, the GPU scene appends up to four synthetic pane cameras past the real camera entity ids, panes render at the shared maximum pane extent through one post-chain target set, and `Vk_Frame` records a full cull/compaction/shadow/geometry/post chain per pane. Per-pane `render_record_view_begin`/`end` patch the shared frame-context GPU buffer (active/cull/main camera entities, Forward+ cluster range) and clip rect before each pane and restore the base context after; split frames disable HZB occlusion to avoid mixing pane cameras, and leaving split mode pushes the base upload again. `BF_Editor/view_panes.odin` adds Single/Vertical/Horizontal/Quad layouts, ratio-clamped draggable splitters, per-pane camera/projection/debug-view/gizmo state, focus-follows-press, context-menu Split Vertical/Split Horizontal/Close Pane, and per-frame pane publishing; viewport ray, picking, marquee, body drag, camera pan and overlay gizmo use the focused or pointer pane, and extension `viewport_count`/`viewport_info` report every pane's rect, focus and projection. `mat4_perspective` / `mat4_orthographic` move to `Core/BF_Math` (BF_GPU aliases them). Headless tests cover pane rect layouts, split clamping, rect sanitization and shared pane target extent. Per-pane pick/gizmo/icon provider routing landed in the entry above.

**Landed (2026-12-16, latest):** Blender-style viewport controls, sculpt brush set and panel split - `BF_Editor_Level/Viewport_UI.odin` adds a viewport-clamped overlay with a top-left mode icon bar and a left-side sculpt tool column owning generated pixel-icon textures (mode and sculpt buttons, active/disabled styling, tooltips, pointer occlusion for viewport picking and sculpt clicks). `LEVEL_SCULPT_TOOL` expands to 15 Blender-style brushes (`DrawSharp`, `Clay`, `ClayStrips`, `Layer`, `Inflate`, `Crease`, `Scrape`, `Fill`, `Pinch` alongside existing tools) with deterministic kernels in `Terrain_Deform.odin` and `B` / `Shift+B` cycling. Sculpt controls move to an Inspector `Sculpt` tab (`select_tool_tab` extension point v26 opens and focuses it from Sculpt mode) with compact tight rows; `Sockets` and `PCG` become standalone dock tools with the Level Tools panel keeping Layers/Validation/Prefabs. `BF_Editor` adds the v26 `select_tool_tab` facade, tool-tab selection, dock layout allowance for multiple top-left tools, and manually positioned Inspector resource slots. Headless tests cover the extended brush classes, `DrawSharp`/`Scrape`/`Fill` shapes; `BF_Editor_Level` passes 260 tests and `BF_Editor` 39.

**Landed (2026-12-16, earlier):** Debug-view row tooltips and icon occlusion fading — CalcUI `Popup_Item` rows accept tooltips (`Popup_Menu_Set_Item_Tooltip`, `split_button_set_item_tooltip`), BF_UI appends `split_button_set_item_tooltip` to `UI_Widget_Service` (now v44) with owned row tooltips cleaned up on widget release, and `BF_Editor` describes every debug view in the picker popup through the new facade. `BF_Editor/icons.odin` fades viewport billboards sitting behind the active terrain heightfield (bounded 16-sample camera-to-icon occlusion against the Level Authoring Service, `EDITOR_ICON_OCCLUDED_ALPHA`). Headless tests cover segment occlusion/fade alpha and full debug-view tooltip coverage; `BF_UI` passes 32 tests and `BF_Editor` 39.

**Landed (2026-12-16, earlier):** Level build pipeline — `BF_Editor_Level` adds `Build.odin`, `Nav_Bake.odin` and `tests_build.odin`: the Validation section gains a `Build Level` action that validates first (validation errors abort the build), cooks visible, layer-visible brushes into `levels/<level>/brushes.bmesh`, `brushes.bmodel` and `collisions.bcol` through the existing brush cook path, and bakes a deterministic nav grid (`nav.bnav`) from the active terrain heightfield with slope-limit walkability and brush AABB obstacles. `Shared/Asset_Formats/bnav.odin` plus `Tools/asset_cook/bnav_write.odin` define the `.bnav` container reader/writer, and `Build.odin` writes a deterministic `level.bbuild` manifest recording artifact paths/sizes, brush/collision/nav counts and terrain/entity/spline/prefab/socket/layer counts. Headless tests cover build outputs and manifest contents, deterministic repeat builds, hidden-brush skipping, validation-error gating and nav slope/missing-terrain behaviour; `BF_Editor_Level` passes 250 tests.

**Landed (2026-12-16, earlier):** Prefab bounds/light overrides and hierarchy drag-reparent - the Level Tools Prefabs section now edits instance-local Bounds (min/max axes) and Light (kind, colour, intensity, range, cones, casts shadow) overrides in addition to Transform/Name/Asset; Clear Node Overrides removes all five kinds and validation rejects invalid Bounds/Light override values (`prefab_override_bounds_invalid`, `prefab_override_light_invalid`). Scene Hierarchy entity rows can be dragged onto another entity row to reparent under one host undo command (Escape cancels; self/cycle/no-op drops are rejected), backed by a CalcUI `tree_item_at_point` hit query exposed through the UI facade. Headless tests cover Bounds/Light override apply/rebuild/persist/undo, entity parent undo/redo, validation codes and tree hit testing; `BF_Editor_Level` passes 240 tests and `BF_UI` 31.

**Landed (2026-12-16, earlier):** Scene Hierarchy entity multi-select — `Editor_Extension_Point` advances to v23 with `select_entity_mods` (host Shift-add/Ctrl-toggle semantics through the same path as viewport picking) and `selected_entities` (copies every selected root). `BF_Editor` exposes both through `editor_select_pick` / `editor_selected_entities_fill`, so hierarchy clicks share one multi-selection state, primary, gizmo and undo with viewport picks. `BF_Editor_Level/Hierarchy.odin` applies Shift-add/Ctrl-toggle on entity rows, mirrors the host selection roots into extension state, marks the other multi-selected entity rows with `* ` (rebuilding labels only when the multi-selection extent changes) and clears the tree row when a Ctrl-toggle removes the last entity. Headless tests cover Shift-add/Ctrl-toggle/primary promotion and the hierarchy selection signature/membership; `BF_Editor` passes 36 tests and `BF_Editor_Level` passes 238.

**Landed (2026-12-16, earlier):** Selection completion and entity flags — `Core.Map_DB_Service_ABI` appends `set_entity_flags` (visible/enabled/static backed by `Spatial_State` and `Render_Model` flags) and `pick_ray_all` (nearest-first visible candidates), with `Map_DB_Entity_Info.flags` exposed to the editor. `BF_MapDB` maps the flags into `Spatial_State.Visible/Active` and `Render_Model.Visible/Hidden/Static/Dynamic`, marks the chunk dirty and syncs those flags into resident ECS components so the renderer extraction drops hidden/inactive entities; imported lights now default `Visible`. `BF_Editor` adds the Inspector Visible/Enabled/Static checkboxes under undo, `H` / `Shift+H` / `Alt+H` hide, hide-unselected (isolate) and reveal-all commands, an empty-viewport marquee box selection (Shift add / Ctrl toggle, projected entity bounds), repeated-click overlap cycling through `pick_ray_all` and a right-click viewport context menu (Delete, Duplicate, Hide, Hide Unselected, Reveal All). `BF_MapDB` passes 45 tests, `BF_GPU` 202 and `BF_Editor` 35.

**Landed (2026-12-16, earlier):** Spline branch networks - `BF_Editor_Level` adds persisted `LEVEL_SPLINE_BRANCH` links in additive `.blevel` section 22 (`SPLINE_BRANCHES`), with stable branch IDs and two spline/point anchors that weld in world space across world/local splines. The Splines section exposes `Branch Spline from Point` (new spline attached to the selected point), `Connect Point to Nearest` (welds the selected point to the nearest other-spline point within a configurable connect radius), `Disconnect Point`, `Sync Branch Network` and a branch status label, all under atomic spline+branch snapshot undo. Point moves, transforms, offsets, terrain/mesh snaps, reverse, split, join and point/spline deletion propagate and remap or prune branch anchors; connected networks are traversable through `level_spline_branch_collect_network` and drawn with junction markers on overlay line layer 1. Validation checks branch IDs, missing owner splines, out-of-range points, self/duplicate links and unwelded endpoint gaps. Headless tests cover branch kernel/traversal/propagation, authoring/connect/disconnect undo, remap/join/split/delete undo, `.blevel` round-trip and validation; `BF_Editor_Level` passes 237 tests.

**Landed (2026-12-16, earlier):** Placement completion, spline offsets, socket gizmo snapping and Inspector units - `BF_Editor/browser.odin` adds an Asset Browser placement row: dropped `.bmodel` entries ray-march the active terrain through the Level Authoring Service (`editor_ray_terrain_sampled`, terrain-normal aligned rotation), array placement creates 1..64 copies along +X at a configurable spacing under one grouped add undo, and Replace swaps the selected entity's render model in place through the authored schema path while preserving its transform. `BF_Editor/selection.odin` labels transform rows with units (`Position (m)`, `Rotation (quat XYZW)` / `Rotation (deg)`, `Scale (x)`) and names LOD threshold units. `BF_Editor_Level` adds an `Offset Spline` field/button using the spline offset kernel under spline undo, and socket gizmo snapping (`level_socket_snap_point_adjust`, Sockets section toggle/radius) for spline point, prefab instance and PCG generator translation drags on the shared gizmo. Headless tests cover terrain ray marching, normal alignment, rotation labels and socket point snapping; `BF_Editor` passes 33 tests and `BF_Editor_Level` passes 232 tests.

**Landed (2026-12-16, earlier):** Spline terrain modes/splat painting and terrain lifecycle undo — `Spline_Terrain.odin` adds `LEVEL_SPLINE_TERRAIN_MODE` (`Flatten`/`Raise`/`Carve`) through `level_spline_apply_terrain` (one-way raise/carve toward the spline profile, preserving surface softness and delta invariants) and `level_spline_paint_splat` deterministic corridor splat painting with the same width falloff and dithering; the Splines section exposes a terrain mode combo, `Apply Spline to Terrain`, a splat layer id field and `Paint Splat to Spline` under terrain/splat undo. `Document.odin` adds deep region snapshots (`LEVEL_TERRAIN_DOC_SNAPSHOT`, bounded by `LEVEL_TERRAIN_UNDO_STATE_MAX_BYTES`, reusing matching MapDB nodes) and `Undo.odin` adds `LEVEL_UNDO_TERRAIN_STATE`; New Blank Terrain, Add/Remove/Duplicate/Resize Region and Delete Terrain now push grouped snapshot undo commands. Headless tests cover raise/carve one-way behavior, splat corridor painting and region duplicate/resize/delete/add undo-redo; `BF_Editor_Level` passes 231 tests.

**Landed (2026-12-16, earlier):** Spline/socket snapping, spline terrain, prefab instance overrides and hierarchy filter - `Brush_Snap.odin` adds closest-point queries from points to visible brush surfaces (Stairs via step boxes) and `level_spline_snap_point_to_mesh`; the Splines section adds `Snap Point to Brush Mesh` with a mesh snap radius. `Spline_Terrain.odin` adds deterministic corridor flattening (`level_spline_flatten_terrain`, width scale, strength, height offset, surface softness) and the Splines section exposes `Flatten Terrain to Spline` with one terrain undo command and a delta sidecar checkpoint. Socket snapping (`level_socket_snap_adjust`) aligns selected brush vertices to visible socket world positions in Geometry-mode viewport drags through new Geometry snap controls. Prefab instances now store sparse instance-local overrides (`PREFAB_OVERRIDE` kinds) in additive `.blevel` section 21 (`PREFAB_OVERRIDES`), applied on spawn/rebuild over `.bprefab` file overrides, undoable through the prefab edit command, checked by validation (`prefab_override_*` codes), and edited in the Level Tools Prefabs section for Name, Asset and Transform overrides. The Scene Hierarchy adds a case-insensitive search field that filters entity/authoring rows while preserving matching ancestors. Headless tests cover surface/spline/socket snapping, spline terrain blending and invariants, hierarchy filter matching, and prefab instance override apply/persistence/undo; `BF_Editor_Level` passes 229 tests.

**Landed (2026-12-16, earlier):** Socket authoring and layers — `BF_Editor_Level` gains `Sockets.odin`/`Sockets_UI.odin`: persisted `LEVEL_SOCKET` records (stable ID, owner authoring object, name, local position/rotation/scale, category, tags, accept/reject tags, max connections and angle/scale limits) in additive `.blevel` section 19 (`SOCKETS`), owner world-transform composition, self/connection compatibility checks, editing/selection/undo and an overlay on line layer 4. `Layers.odin`/`Layers_UI.odin`: editor-only persisted layers in section 20 (`LAYERS`) with visibility/lock flags and authoring-object membership, assign/clear controls and a Scene Hierarchy `Layers` group; hidden layers are skipped by overlays, brush raycasts/snaps, PCG previews and hierarchy rows, while hidden/locked objects reject selection and edits. Validation checks socket IDs/owners/scales/rules and layer IDs/membership; undo covers socket add/remove/edit and layer changes. Headless tests cover connection rules, owner transforms, persistence, layer gating and validation; `BF_Editor_Level` passes 222 tests.

**Landed (2026-12-16, earlier):** Brush edge split/bridge, gizmo size and icon tooltips — `Brush_Edit.odin` adds edge split (cut the selected brush through the edge midpoint perpendicular to that edge) and edge bridge (cut along the plane through two coplanar, non-adjacent edges), both replacing the brush with two convex pieces under grouped replace undo and preserving face metadata; the Geometry section gains an Edge B selector and `Split Edge` / `Bridge Edges` buttons. `UI_Gizmo3D_State` appends `size`, BF_UI scales the CalcUI axis/ring pixel sizes from it, and Editor Settings > Viewport adds a persisted `gizmo_size` multiplier (`editor.toml` `[viewport]`, 0.25..4). `BF_Editor/icons.odin` adds per-icon hover tooltips showing the object kind and entity name. Tests cover split/bridge geometry and diagnostics plus gizmo size clamping; `BF_Editor_Level` passes 212 tests, `BF_Editor` 19 and `BF_UI` 31.

**Landed (2026-12-16, earlier):** Prefab component overrides, brush mirror/array and PCG baked assets — `.bprefab` sparse overrides (`PREFAB_OVERRIDE_KIND`) now cover `Asset`, `Bounds` and `Light` in addition to `Transform`/`Name`; `prefab_set_override_*` helpers keep owned strings consistent, `prefab_unpack` applies every component override (mesh source, bounds, light) and the records round-trip in the overrides section. `Brush_Ops.odin` adds mirrored copies across a world axis plane (preserving primitive parameters and convex face metadata by reflecting local z and resyncing faces) and linear array copies; the Geometry panel adds Mirror Brushes and Array Brushes controls using grouped add-many undo (`LEVEL_UNDO_BRUSH_ADD_MANY` labels) and fresh stable IDs. `PCG_Bake.odin` lands `.Bake_Assets`: it decodes referenced `.bmodel`/`.bmesh` LOD0 geometry (compact GPU positions, octahedral normals/tangents, UVs and indices), merges transformed instances across material groups and writes deterministic cooked `.bmesh`/`.bmodel` files under `pcg/{meshes,models}/pcg_<generator_id>` through `Tools/asset_cook`; the PCG policy combo and Commit/Bake action route to it, `LEVEL_PCG_BAKE_CAP` bounds point counts, and validation replaces the old unsupported-policy warning with a `pcg_bake_no_assets` check. Headless tests cover component override round-trip/unpack, mirror topology and face-plane preservation, array offsets and baked `.bmesh`/`.bmodel` bounds/material groups plus rejection cases.

**Landed (2026-12-16, earlier):** Validation, `.bprefab` browser drag/drop, scene icon interaction and Inspector multi-edit — `BF_Editor_Level/Validation.odin` adds GUI-free level validation with owned issue records and a Validation section in Level Tools (`Validate Level` logs every issue to the terminal): it checks terrain cell size/heights/sample layers and terrain graph files, degenerate/too-short spline segments, generator graph paths/versions/unsupported `Bake_Assets` policies, missing spline inputs, orphan overrides and stale committed entity mappings, missing generator asset sources/weights/stale `Asset_ID`s, prefab source files/zero scales/stale entity mappings, and MapDB render-model asset sources/IDs/failed loads. `Editor_Extension_Point` advances to v21 with `set_asset_drop_handler`; the Asset Browser lists `.bprefab` entries and routes toolbar Place and viewport drag/drop through the extension so the level extension creates persisted prefab instances at the cursor with undo (toolbar Place falls back to model placement). `BF_Editor/icons.odin` adds click selection (Shift add / Ctrl toggle) that claims the viewport press, hover/selected icon states, distance-scaled billboards and stored viewport hit rectangles; `BF_Editor/selection.odin` shows `Name (N selected)` and applies Inspector position/rotation/scale edits to the whole multi-selection under one coalesced undo command. The viewport overlay adds a camera-control hint bar. Headless tests cover validation issue codes/counts, asset DB/MapDB reference checks, prefab drop routing/placement, icon distance scaling and the Inspector selection label; `BF_Editor_Level` passes 200 tests, `BF_Editor` 15, `BF_UI` 31 and `Core` 24.

**Landed (2026-12-16, earlier):** PCG overrides/commit undo and geometry editing completion — `.blevel` section 17 (`PCG_OVERRIDES`) persists per-generator manual transform override records keyed by stable point ID; evaluation applies overrides to preview points and flags them, commit captures manual entity transforms as overrides, reports unmatched override conflicts in status, and resolves asset IDs through the Core asset DB. PCG commits now push an undo/redo command that removes created entities, restores removed stale entities through hooks (preserving exact indices when `spawn_at` is available), and restores committed mappings and overrides. Generator rows support Shift/Ctrl multi-select and publish a shared bounds gizmo (translate/rotate/scale about the selection bounds centre, Escape rollback, grouped generator undo). `Brush_Edit.odin` refactors vertex moves onto a shared multi-point solver: the plane-only solve runs first and a convex hull of moved face loops handles non-planar results, with a new edge-translate edit using the same path. Geometry mode draws and picks vertex/edge-midpoint handles on the single selected brush and drags them with grid snapping under grouped undo; handles also update the Geometry vertex/edge selectors. `BF_Editor_Level` passes 193 tests.

**Landed (2026-12-15, earlier):** Geometry viewport authoring — the editor extension point advances to v20 with `set_viewport_press_handler` (append-only), letting an active authoring mode claim an unblocked viewport left press before host entity picking; `BF_Editor` exposes the hook and skips host mesh/terrain picks when it returns true. `Brush.odin` adds convex brush ray intersection (Box/Cylinder/Convex via half-space slab tests, Stairs via step boxes), nearest-visible surface raycast, grid snap and vertex-to-vertex snap helpers, with headless tests. `Brush_Viewport.odin` registers the Geometry-mode press handler: clicking a brush selects it (Shift adds, Ctrl toggles), drags selected brushes in the camera plane and commits one grouped `Move brushes` undo command on release; Escape and mode/document changes cancel the drag. The Geometry section gains grid/vertex snap toggles with step/radius fields and a viewport tip. `BF_Editor_Level` now passes 189 tests and `BF_Editor` passes 10.

**Landed (2026-12-15, earlier):** Inspector completion and foliage bake refresh — the editor extension point advances to v19 with `refresh_asset_browser`, and `BF_Foliage` calls it after a successful bake (falling back to the manual-refresh hint on older hosts), queuing an Asset Browser/Folder Tree rescan. The `render_model` component schema and MapDB legacy bridge expose a material override slot (`material`), while the Inspector adds a parent entity field (exact-name reparent/clear with undo), a quaternion/Euler-degree rotation mode toggle, reset and transform copy/paste conveniences, a `Transform (Local)` indicator, and `Replace Model...` / `Replace Material...` pickers that commit through the authored undo path. Tests cover the schema field, MapDB material persistence/round-trip and Euler round-trip; `BF_Editor` passes 10 tests, `BF_MapDB` 43, `BF_Editor_Level` 186, `BF_Foliage` 9 and `Core/Schema` 2.

**Landed (2026-12-15, earlier):** Prefab instance gizmo and editor transform completion - `BF_Editor_Level` publishes the selected prefab instance placement on the shared gizmo (begin/update/end, Escape rollback and grouped transform undo) and adds a configurable terrain-grid toggle hotkey. `BF_Editor` now applies multi-selection rotate and scale around the selection bounds centre under one grouped undo command, and registers configurable debug-view next/previous/off editor hotkeys (F1/F2/F3 defaults). Tests cover the group transform math and prefab gizmo transform; `BF_Editor_Level` passes 186 tests and `BF_Editor` passes its hotkey/selection tests.

**Landed (2026-12-15, earlier):** Decal authoring and prefab authoring UI - the renderer ABI appends `terrain_decal_stamp_shaped` (0..1 shoulder falloff) with a fixed-falloff fallback, and `Terrain_Decal.odin` records authored decals in the level document so they persist in additive `.blevel` section 16 (`DECALS`) and replay after a load, undo or terrain rebuild. The Sculpting section gains Decal radius/depth/strength/shoulder sliders, a `Track Drag` mode that stamps connected tracks as one undo command, undoable single-footprint placement and undoable Clear; Escape cancels an in-progress decal stroke. `Prefab_Author.odin` plus the Level Tools Prefabs section add a prefab authoring draft: New Draft, Load, Save (`.bprefab`), node kind/name/parent/source fields, source picker (`.bmodel` or nested `.bprefab`), Add Node and Unpack Draft, with three new dialog completions. Headless tests cover decal persistence, shoulder round-trip, stamp/clear and track undo grouping, and the prefab author helpers; `BF_Editor_Level` passes 185 tests and `BF_GPU` passes 195.

**Landed (2026-12-15, earlier):** Brush geometry editing and mesh/collision output -
`Brush_Edit.odin` adds face push/pull (Extrude Face / Inset Face), constrained local
vertex moves that reject non-planar faces and topology changes, and edge bevels that
cut a convex edge with a bisecting plane while preserving existing face IDs and
materials; primitives are promoted to an explicit convex plane set on the first edit.
The Geometry section gains face offset/displacement controls, vertex and edge selectors
with numeric vertex position and bevel depth fields, and undoable grouped brush edits
(`LEVEL_BRUSH_STATE` now captures `kind`). `Brush_Mesh.odin` tessellates convex brushes
(including Stairs as step boxes) with per-face material grouping and planar UVs, bakes
selected brushes to `.bmesh`/`.bmodel` through `Tools/asset_cook`, and emits world-space
convex collision hulls to the new shared `.bcol` container format
(`Shared/Asset_Formats/bcol.odin` + `cook_write_bcol`). Headless tests cover extruding,
insetting, rejected edits, constrained vertex moves, edge bevels, material/UV mesh
groups, `.bmesh`/`.bmodel` parsing, `.bcol` parsing, and undo restoring Box/Convex
kind. `BF_Editor_Level` now passes 181 tests.

**Landed (2026-12-15, earlier):** Editor viewport and hotkey UX - `BF_Editor` adds configurable focus/frame (`F`/`Home`), camera-view (numpad perspective/top/front/side), gizmo space (`Ctrl+G`), pivot (`Period`), select-all (`Ctrl+A`) and Escape-cancel bindings, broadens the shortcut parser to punctuation, numpad and F13-F24, and refreshes Edit menu accelerator labels from the current bindings. The viewport overlay gains a second row for gizmo World/Local space and the translation pivot (bounds centre/origin), middle-mouse pan now works in perspective, and Editor Settings gains a Viewport section persisting camera speed, mouse sensitivity and rotate/scale snap intervals in `editor.toml` `[viewport]`. Escape rolls back entity body/gizmo drags and drops the open transform undo command; editor extension point v18 adds `set_cancel_handler`, and `BF_Editor_Level` registers a handler that cancels sculpt/splat strokes and brush/spline gizmo drags plus terrain brush radius/strength/tool hotkeys (`[`/`]`, `Shift+[`/`Shift+]`, `B`/`Shift+B`). `BF_Editor` hotkey parser tests and the full 175-test level suite pass.

**Landed (2026-12-15, earlier):** Brush face editing and hollow — the Geometry section adds a face selector plus per-face material, planar UV axes/scale/offset/rotation and flag fields for the single selected brush, edited through the coalesced brush undo session (`level_brush_face_index_by_id` resolves stable face IDs). `level_brush_hollow` subtracts a plane-inset inner solid from a convex brush into convex wall pieces while preserving outer face metadata; Stairs is reported unsupported. The Geometry section adds Hollow Brush with a wall thickness field and grouped replace undo. Headless tests cover face lookup, hollow shell volume and metadata, invalid/unsupported hollow input, and hollow undo/redo. Remaining brush work: vertex/edge editing, extrude/inset, primitive viewport editing and mesh/collision output.

**Landed (2026-12-15, earlier):** Terrain authoring panel completion (§21.3) —
`Level Tools` now exposes terrain lifecycle (`New Blank Terrain`, undoable
`Clear Deformation`, `Delete Terrain`) and region management: an active-region
selector, authored region names persisted in additive `.blevel` section 14
(`REGION_META`), region duplicate with deep-copied heightfield/deformation/splat,
and region resize that bilinearly resamples base/delta layers and the splat map
while keeping the world centre. `Terrain_Sculpt_Settings` and
`level_terrain_sculpt_settings` carry seeded noise (amplitude/frequency/octaves/
seed), Squash rim (offset/width/gain) and depth cap from new Sculpt controls,
plus per-splat-layer surface rules (softness/max depth) wired to
`level_terrain_set_surface_rule`. Splat gains square resolution resize and
`Invert Layer`; the Terrain section binds/unbinds existing `.bgraph` material
graphs directly; Geometry gains brush wireframe/solid preview toggles and
Terrain gains a terrain-grid toggle plus physics-collider status/toggle.
Headless tests cover region duplicate/rename/delete/resize, name persistence,
sculpt settings pass-through, deformation clear, splat invert and splat
resolution changes. The remaining §21.3 decal authoring and prefab authoring UI items
landed later (see the latest entry above).

**Landed (2026-12-15, earlier):** Phase 9 prefab instances — `Engine/src/Extensions/BF_Editor_Level/Prefab_Instances.odin`
adds persisted prefab instance records in `.blevel` section 13 (`PREFABS`): stable instance
ID, name, `.bprefab` source path, placement transform and a stable-ID ↔ MapDB entity mapping
with root flags. Placement unpacks the prefab through `Prefab.odin`, composes the instance
transform onto current nodes, prefixes spawned entity names `Prefab #<id> `, reuses stable IDs
when undo recreates entities, and treats recycled/foreign entity indices as stale instead of
removing or transforming them. The Level Tools panel gains a Prefabs section (file picker
placement at the last terrain cursor point or origin, delete, numeric position/quaternion/
scale fields with coalesced undo), Scene Hierarchy shows a `Prefabs` group with selectable
instance rows, and add/remove/edit commands go through the shared external-undo bridge.
Headless tests cover transform composition/deltas, placement, entity reconciliation, save/load
round-trip and add/delete/edit undo. Asset-browser drag/drop for `.bprefab`, per-component/
property overrides and instance gizmo selection remain; prefab authoring UI landed later.

**Landed (2026-12-15, earlier):** Phase 8 Foliage extension — `Engine/src/Extensions/BF_Foliage`
lands as an editor-only extension with tool-local `.bspecies` species presets (shared container
format, validation diagnostics and nine profiles), deterministic splitmix skeleton/geometry
generation (trunk, roots, branches, leaf anchors and safe limit truncation), full/cards/hybrid
leaf representations and up to four LODs. The Foliage Generator panel supports the species
library (new/duplicate/save/delete), profile/representation/output choices, trunk/roots/
branches/foliage/LOD parameters, validation status, preview LOD and skeleton toggle, and
baking static (`.bmesh`/`.bmodel`) or skeletal (plus `.bSK`/`.bANIM` sway clip) output through
`Tools/asset_cook`. While visible and enabled, the panel switches the main viewport to
map-free preview mode and draws preview geometry on overlay mesh and line layer 3. Project
registration updates `project.toml`, the test runner and the headless skip list; nine
headless tests cover profiles, validation, file round-trip/rejection, determinism, limits,
geometry/LODs, rig lifetime and static/skeletal bakes. Remaining: automatic Asset Browser
refresh after bake (the panel currently logs a manual-refresh hint).

**Landed (2026-12-15, later):** Phase 7 PCG distribution and bounded commit —
`PCG.odin` adds deterministic `Scatter` (dart-throwing over terrain or bounds with
`Min Spacing`), `Spacing Filter`, `Probability Filter` and `Asset Selection` nodes.
Generators now own persisted model assets (`Asset_ID` plus persistent source and weight)
selected per point, and a persisted stable-ID ↔ `entity_index` mapping in `.blevel`
section 12 (`PCG_GENERATOR_EXTRAS`; section 11 keeps its previous layout). `PCG_Commit.odin`
lands bounded commit (`LEVEL_PCG_COMMIT_CAP` = 512) for `.Commit_Entities` generators: it
evaluates synchronously, spawns MapDB entity descriptors with `render_model`, `asset_id`
and `asset_source`, preserves existing valid entities and their manual transforms, removes
stale generated entities, refuses recycled/foreign entity indices without removing them,
and rolls back newly created entities if a spawn fails. The Level Tools PCG section exposes
a graph-path picker, model-asset picker/clear, output-policy combo and Commit Generator
action with tooltips; asset/policy edits are undoable. Headless tests cover the new nodes,
extras persistence, commit reconciliation/recycling/policy/budget guards and generator
asset edit undo. Later work (2026-12-16) added explicit manual override records, commit
undo and asset ID resolution; remaining: asset baking (`.Bake_Assets`), graph/asset preview
thumbnails and `parallel_for` point batching.

**Landed (2026-12-15, latest):** Phase 6 PCG foundation — `PCG.odin` implements
`LEVEL_PCG_POINT`/point sets, deterministic splitmix seeds derived from generator, node,
source and sample identity, and a GUI-free `PCG` graph catalog and evaluator with Terrain
Grid, Spline Points (calling the canonical spline sampler), Height/Slope/Splat filters,
Random Transform and `PCG Output` nodes plus per-node diagnostics and timings. Immutable
terrain/splat/spline snapshots keep evaluation deterministic and job-safe.
`PCG_Generators.odin` adds per-generator runtime previews and one `Editor_Job` per generator
gated by `BF_Editor_Level.PCGStep` through the new `Core.EDITOR_ACCESS_LEVEL_PCG` mask;
previews publish point crosses/normals/bounds on overlay line layer 2 and marker meshes on
mesh layer 2. Generator records persist in `.blevel` section 11 (`PCG_GENERATORS`) with
stable IDs, graph path/version, spline input refs, seed, bounds, output policy, source hash
and last status; Scene Hierarchy shows a `Generators` group and the Level Tools PCG section
creates/deletes/evaluates records, binds spline input and toggles preview. Add/delete/edit
are undoable. `PCG_Graph.odin` registers the `PCG Graph` tool panel under
`assets/graphs/pcg/`. Headless tests cover the catalog/type policy, deterministic
evaluation, height/splat filters, spline sampling, diagnostics, `.blevel` round-trip,
undo and the synchronous evaluation path that backs generator jobs. Later Phase 7 work
(landed below) added distribution nodes, generator model assets, bounded entity commit,
manual overrides, commit undo and asset ID resolution; asset baking remains.

**Landed (2026-12-15, latest):** Phase 4 splines — `Spline.odin` implements cubic Bezier
splines with stable `Level_Object_ID`, open/closed loops, world/local transform, persisted
parent reference and tags, per-point position/in-out tangents, Free/Aligned/Mirrored tangent
mode and width/roll. The internal sampling API builds `Level_Spline_Sample` values with
world-space frames, arc-length distance and degenerate-segment fallbacks; the kernel also
covers add/remove point, reverse, offset, clone and shared-gizmo transform deltas. `.blevel`
section 10 (`SPLINES`) round-trips splines. The Level Tools Splines section creates,
duplicates, removes, closes, reverses, snaps points to terrain and edits selected point
position/tangents/width/roll/mode with coalesced undo; Scene Hierarchy shows a `Splines`
group with point rows, the shared gizmo moves/rotates/scales a selected point or whole
spline under one undo command, and spline curves, tangent handles and markers draw on
overlay line layer 1. Headless tests cover open/closed/degenerate sampling, authoring
helpers, local-space/gizmo transforms, `.blevel` round-trip and spline undo.

**Landed (2026-12-15, later):** Geometry clip, subtract, Convex creation and brush visibility —
the Geometry section clips selected brushes by a world axis/offset plane (keep negative,
positive or both), subtracts the other selected brushes from the first-selected brush into
convex fragments (cutters stay untouched), adds a Convex pyramid primitive, and toggles
preview visibility for selected brushes. Clip/subtract results get fresh stable IDs,
recentred local origins for the gizmo/numeric fields, one replace undo command, and
persisted `hidden` flags in a new `.blevel` `BRUSH_FLAGS` section 9. Hidden brushes are
skipped in the wireframe and solid previews. Headless tests cover clip/subtract undo and
redo, Convex primitive creation, visibility undo and the flags round-trip.

**Landed (2026-12-15, later):** Geometry authoring controls — the Geometry section edits one
selected brush's numeric position, quaternion rotation, size and primitive parameter
(cylinder sides / stair steps), plus its persisted material key, with one coalesced undo
command per focus session. Add Brush now reads the cylinder side and stair step fields,
and Duplicate Brush(es) copies the selection beside the originals with fresh stable IDs
and grouped add-many undo. Headless tests cover property-edit undo/redo, duplication undo
and primitive parameter creation.

**Landed (2026-12-15):** Inspector light editing — builtin `light` component schema in
`Core/Schema` plus a MapDB legacy-component bridge for `has_light`/`Map_Light`
(add/set/get/remove/count/at, streaming skip), so the schema-driven Inspector edits
kind, colour, intensity, range, inner/outer cone and cast shadow with undo. Tests cover
MapDB component round-trip, update, remove and `.bmap` persistence.

**Landed (2026-12-14, later):** Phase 2 brush multi-select and shared group gizmo: Shift
add / Ctrl toggle selection in the Scene Hierarchy, a centroid pivot with
translate/rotate/scale through the editor's shared gizmo (the host mirrors snap settings
onto the external target), grouped transform undo keyed by stable brush IDs,
multi-brush delete undo, and live brush previews while dragging. §21 P0 tooltip and label
pass: projection combo, active debug-view button (now shows the current view name),
transform combo, snap combo, and Culling Bounds freeze tooltips; menu, Asset Browser and
Tools-visibility checkbox tooltips; corrected `.bmat` base-colour wording, `Material
graph` label, and `Place Footprint Decal` wording. Editor extension ABI v17 adds Inspector
component/system focus hooks; `UI_Widget_Service` v22 adds tree expansion queries.

**Landed (2026-12-07):** Phase 0–1 — Core `Level_Service_ABI`, editor-level IO and
external-undo bridges, and the editor-only `.blevel` sidecar with stable brush IDs — plus
the first Phase 3 stage (convex brush plane sets and derived world-space topology in
`BF_Editor_Level/Brush.odin`), layered line overlays (0–7), asset-browser drag/drop
placement, orthographic top/front/side views, the shared `Core/editor_job.odin`
external-node job helper, the plane clip/convex-subtract kernel, and the `.bprefab`
prefab format with overrides, unpack and nesting.

**Landed (2026-12-13/14):** multi-region terrain, tiled/paged terrain with asynchronous
generation, deterministic deformation deltas with a `.delta` sidecar, terrain material
`.bmat` and material graph authoring, terrain backed by a MapDB node, physics heightfield
collider, micro-decal API, per-level post settings, splat layers/names/base layer, and the
Environment/Post/Chunks/Terrain panel sections; runtime named-socket attachment and
resolution (`Core/socket.odin`, `BF_GPU/Socket.odin`, cooked `.bmodel` named nodes); typed
input SDK with rebindable camera keys; editor extension ABI v16 (`frame_bounds`,
`set_camera_pose`), later v17 (`focus_inspector_component` /
`focus_inspector_system`); `UI_Widget_Service` v21, later v22 (`tree_expanded`).

The former prerequisites have landed: the glTF-independent cook API in
`Engine/src/Tools/asset_cook`, `Asset_ID` on MapDB entities, pointer wheel/modifier bits,
host multi-selection, map-free preview mode, non-debug layered preview meshes, and the
merged `Brushes` hierarchy group. The items that were plan-only at that point (brush
face/vertex records and viewport CSG editing, mesh/collision output, splines, PCG,
foliage, prefab placement/instance UI, layers, socket authoring, validation/build, and
the section 21 editor UX gaps) have since landed; §20 tracks the remaining PCG, foliage
and PCG-socket items outside this scope.

**Landed (2026-12-12):** Editor tooltip ABI and the first coverage pass, plus configurable
hotkeys. `UI_Widget_Service` gained an append-only `set_tooltip` (v20); BF_UI clones the
text and calls `GUI.Widget_Set_Tooltip`; `ui_tooltip` / `level_tip` wrappers now cover the
Level panel sections, the Mode combo, the Scene Hierarchy and the Inspector. Hotkeys are a
configurable table in `BF_Editor/hotkeys.odin` rendered in Editor Settings and persisted
under `editor.toml` `[hotkeys]`; extension point v13 adds `add_hotkey` / `remove_hotkey`;
v14 adds `viewport_count` / `viewport_info`.
`BF_Editor_Level` registers Blender-style `1..5` mode shortcuts. Terrain mesh methods other
than Default stay selectable but disable Generate with an explanatory tooltip. All remaining
tooltip, hotkey, panel, Inspector, icon and viewport work is catalogued in §21.

## 1. Purpose

Build the level authoring environment inside the existing **BF_Editor_Level extension**.
The editor must support manual geometry, splines, landscape data, PCG generators and
foliage generators in one logical document, without pretending that missing engine
systems already exist.

The plan must be read as an incremental extension of the current editor, not as a
greenfield "Level Editing Extension" or a new "Level Authoring SDK".

## 2. What exists today

| Area | Current state | Consequence for this plan |
| --- | --- | --- |
| Editor shell | `BF_Editor` module. Docks panels, owns camera, selection, Inspector, Viewport, Asset Browser, Folder Tree, Terminal and Play. | Level authoring is an extension of this, not a replacement. |
| Extension API | `Core/editor_extension.odin` (v28): `add_tool`, dialog routing, log, viewport rect/pointer/active and per-index `viewport_count` / `viewport_info`, one external gizmo target, viewport pick/press handlers, entity select/add/place/delete/duplicate, `select_entity_mods` and `selected_entities` (multi-selection), a level-sidecar IO handler, an external undo-command bridge (`push_external_command` / `drop_external_commands`), `add_hotkey` / `remove_hotkey`, `set_preview_mode` / `preview_mode`, `frame_bounds`, `set_camera_pose`, `focus_inspector_component` / `focus_inspector_system`, `set_cancel_handler`, `refresh_asset_browser`, `set_asset_drop_handler`, `set_asset_drag_handler` (v24), `get_camera_pose`, `add_tool_tab` (v25), `select_tool_tab` (v26) and per-pane `viewport_view_proj`, `set_pick_provider_pane`, `set_viewport_press_handler_pane`, `set_gizmo_object_pane` and `set_icon_provider` (v28). | Split-view rendering, pane layout, per-pane `viewport_info` and pane-aware pick/gizmo/icon providers landed. The host places `.bmodel` tiles itself and forwards other browser drops (currently `.bprefab`) to the registered extension handler. |
| Level document | `BF_MapDB` `.bmap`: entities, assets, chunks, lights, hierarchy, entity assets, terrain, paged terrain tiles and post overrides. Sections are additive. | This is the current level document. Authoring still lives in `.blevel`. |
	`BF_Editor_Level` owns terrain regions (with authored names in `.blevel` section 14 `REGION_META`), splat, deformation deltas, surface rules, post override, `LEVEL_SURFACE`/`LEVEL_BRUSH`, splines (plus branch links), PCG generators, prefab instances, sockets, layers, decal records, graph state, and `.bgraph` files. `.blevel` has sections for doc, terrain, splat, brushes, regions, terrain-extra, post, terrain-meta, brush flags, splines (section 10), PCG generators (section 11), PCG generator extras (section 12: model asset references and committed entity mapping), prefab instances (section 13: source path, placement transform and stable-ID ↔ entity mapping), region names (section 14), brush face records (section 15 `BRUSH_FACES`), authored decals (section 16 `DECALS`), PCG manual overrides (section 17 `PCG_OVERRIDES`), `.slayer` paths (section 18 `SPLAT_LAYERS`), sockets (section 19 `SOCKETS`: owner, local frame, category/tags, connection rules and limits), layers (section 20 `LAYERS`: visibility/lock flags and authoring-object membership), additive section 21 (`PREFAB_OVERRIDES` storing instance-local sparse prefab overrides aligned with `PREFABS`), section 22 (`SPLINE_BRANCHES`: stable branch IDs linking two spline/point anchors), section 25 (`DECAL_EXTRAS`: owning region ID, textured albedo rotation and texture source) and section 26 (`LAYER_ENTITIES`: MapDB entity index plus name snapshot per layer member). Brushes store per-brush texture, hidden state and per-face materials/UVs, splines store transform/flags/points/tangents/width/roll/tags with welded branch links, generators store graph path/version, input refs, assets, seed, bounds, output policy, source hash, status, committed mappings and transform overrides, instances store root flags for spawned entities and instance-local overrides, and decals store position/radius/normal/depth/strength/shoulder plus region/rotation/texture. | Generator previews/jobs are transient; `.Bake_Assets` writes deterministic `pcg/{meshes,models}/pcg_<id>` cooked outputs. Decals persist and replay from `.blevel` into per-region renderer decal layers; textured marks sample a bindless texture source. Layers cover authoring objects and MapDB entity members. |
| Foliage generator | `BF_Foliage` extension: tool-local `.bspecies` species presets, deterministic skeleton/geometry/LOD generation (full/cards/hybrid leaf representations), static and skeletal output through `Tools/asset_cook`, a Foliage Generator panel and map-free main-viewport preview on overlay mesh/line layer 3. | Species stay out of `.blevel`, MapDB, the asset DB and PCG; PCG handles distribution through baked `Asset_ID` assets. |
| Terrain | Heightfield with multiple regions (active-region selector, rename, duplicate and resize in the panel), tiled/paged generation and async build, sculpt via deterministic deltas with seeded noise/Squash rim/depth cap and per-layer surface rules, splat layers with resolution resize/invert, heightmap/graph sources, material `.bmat` + material graph bind/unbind, physics heightfield collider toggle/status, persistent micro-decal authoring (radius/depth/strength/shoulder, Track Drag, undo, `.blevel` replay), auto-LOD. Mesh building uses the CDLOD grid builder only; the shelved Voxel, Marching_Cubes and Dual_Contour placeholders were removed. | There is no RTIN module. Terrain authoring UI gaps in §21.3 are landed. |
| Brushes | `LEVEL_BRUSH` stores primitives / convex planes, a per-brush `texture` string and a persisted `hidden` flag; `LEVEL_BRUSH_FACE` records stable face IDs, local-space loops, materials and planar UV axes/scale/rotation/offset/flags in `.blevel` section 15 (`BRUSH_FACES`). `Brush.odin` derives world-space vertices, edges and faces, implements plane clip/split, convex subtract, convex union/intersect with diagnostics, hollow into convex wall pieces, a Convex pyramid primitive, `level_brush_from_planes` and result recentring, with headless tests. `Brush_Edit.odin` adds face push/pull (extrude/inset), vertex and edge translation (plane solve first, convex hull fallback for non-planar results), edge bevels, edge split and edge bridge with diagnostics; `Brush_Mesh.odin` tessellates brushes with per-face material/UV grouping and bakes `.bmesh`/`.bmodel` plus convex `.bcol` colliders through `Tools/asset_cook`. Panel can add Box/Cylinder/Stairs/Convex, with configurable cylinder sides and stair steps, edits one selected brush's numeric position/rotation/size/param, material key, selected face material/UV data, face offset/extrude/inset, vertex position, edge bevel, edge split/bridge and mesh bake with coalesced or grouped undo, duplicates selected brushes with new stable IDs, clips by a world axis/offset plane, subtracts/union/intersects selected brushes, hollows selected brushes, toggles visibility and toggles wireframe/solid previews. Scene Hierarchy supports Shift/Ctrl brush multi-select, the shared gizmo translates/rotates/scales the selection about its centroid, and multi-brush delete is undoable. Geometry mode ray-picks brushes in the viewport (Shift add, Ctrl toggle), drags the selection in the camera plane under one grouped undo command with grid/vertex snapping, and draws vertex/edge-midpoint handles on the single selected brush that can be picked and dragged with grid snapping under grouped undo. | `Build.odin`/`Nav_Bake.odin` add the explicit level build pipeline: `Build Level` in the Validation section cooks visible brushes to mesh/model and `.bcol` collision hulls, bakes the `.bnav` nav grid and writes a deterministic `level.bbuild` manifest. `Brush_Ops.odin` and the Geometry panel add mirrored and linear-array brush copies under grouped undo. |
| Hierarchy | `BF_Editor_Level/Hierarchy.odin` mirrors MapDB roots/children, merges authored `Brushes`, `Splines` (expands to point rows), `Generators`, `Prefabs`, `Sockets` and `Layers` groups, and shows component/system rows under entities with expansion persistence and Inspector focus routing. Terrain is a MapDB node with a `[T]` marker. The Scene Hierarchy has a case-insensitive search field that filters entity and authoring rows while keeping matching ancestors/groups. Selecting a prefab instance row routes selection to the Prefabs section; hidden layers hide their authoring rows and hidden/locked objects reject selection. Entity isolate/hide lands through the Inspector flags and `H` / `Shift+H` / `Alt+H`. Entity rows support Shift-add / Ctrl-toggle multi-selection through extension point v23 and mark non-primary selected rows with `* `, sharing the host multi-selection/gizmo/undo state with viewport picking. Entity rows can be dragged onto another entity row to reparent through a CalcUI `tree_item_at_point` hit query and one host undo command (Escape cancels; self/cycle drops are rejected). | Authoring selection is extension-local; MapDB entity layers remain. |
| Inspector | `BF_Editor/selection.odin`: one MapDB entity, name, parent entity field (exact-name reparent/clear with undo), local position/rotation/scale with inline units (`m`, quat/deg, scale multiplier), quaternion/Euler-degree rotation toggle, transform reset and copy/paste, Visible/Enabled/Static checkboxes under undo, model/chunk summary, model/material replacement pickers, render-model culling/LOD controls, plus schema-driven component/system sections with add pickers and authored undo. `render_model` exposes model, flags and a material override slot. Host viewport selection supports Shift/Ctrl multi-select, marquee box select, overlap-click cycling and grouped translate/rotate/scale. Multi-selection shows `Name (N selected)` and Inspector position/rotation/scale edits apply to the whole selection under one coalesced undo group (parenting/name/schema sections still read the primary). Lights are exposed as a `light` legacy component with a builtin schema, so kind/colour/intensity/range/cone/cast-shadow edit through the generic Inspector sections with undo. | Name/parent/schema sections still edit the primary only; hierarchy drag-reparent lands in `BF_Editor_Level/Hierarchy.odin` through the CalcUI tree hit query and extension undo. `Map_DB_Service_ABI` exposes name/transform/parent/flags, entity add/remove, pick candidates and authored component/system records (add/set/get/remove component, archetype, system attachments); §21.5 is complete. |
| Tooltips | ABI v22: `UI_Widget_Service.set_tooltip` clones text into BF_UI and calls `GUI.Widget_Set_Tooltip`; `ui_tooltip` / `level_tip` wrappers cover Level panel sections, Scene Hierarchy, Inspector rows, environment/post/terrain/splat/sculpt/geometry controls, the viewport overlay (projection, active View button, transform, snap, Culling Bounds freeze), the viewport mode/sculpt icon buttons, menus, Tools visibility rows and Asset Browser controls. | Complete; per-debug-view popup row tooltips use `UI_Widget_Service` v44. |
| Hotkeys | Configurable table in `BF_Editor/hotkeys.odin`; the Editor Settings dialog renders, validates and persists every row in `editor.toml` `[hotkeys]`. Extension point exposes `add_hotkey` / `remove_hotkey`. Blender-style `1..5` mode shortcuts register from `BF_Editor_Level`; terrain-grid toggle and debug-view next/previous/off are configurable rows. Camera movement keys are configurable `.Camera` rows that rebind BF_Input actions. | Complete; no hotkey or debug-view tooltip gaps remain. |
| Gizmo | `BF_Editor` owns one gizmo with World/Local space and translate/rotate/scale modes. An extension can publish exactly one external object through `set_gizmo_object` / `set_gizmo_object_pane`; the host mirrors mode, space and snap settings and calls begin/update/end with the active pane index while selection and undo stay shared. Host multi-selection translates, rotates and scales all selected entities under one grouped undo command (rotate/scale pivot at the selection bounds centre). Handle size is a persisted Editor Settings > Viewport multiplier (`gizmo_size`, 0.25..4) applied through `UI_Gizmo3D_State.size`. | Brushes, spline points/whole splines, prefab instance placements and PCG generator bounds use the external gizmo. |
| Viewport | Perspective and orthographic camera support exists in `BF_GPU`. The editor camera has a perspective free-fly mode plus fixed-axis top/front/side views with a projection picker, MMB pan and keyboard/wheel zoom. Split viewports (Single/Vertical/Horizontal/Quad) render independent pane cameras and debug views with draggable splitters. Extensions can read `active_camera_view_proj` or per-pane `viewport_view_proj`, the viewport rect/pointer, `viewport_count`/`viewport_info`, and call `frame_bounds` / `set_camera_pose`. Host viewport selection supports marquee box select, overlap-click cycling, isolate/hide and a right-click context menu. `BF_Editor_Level/Viewport_UI.odin` adds the top-left mode icon bar and Sculpt mode tool column clamped to the focused viewport pane. | Per-pane pick/gizmo/icon provider hooks landed; overlays draw per pane with the pane camera. |
| Overlays | Layered line buffers (`overlay_layer_lines_set/clear`, layers 0–7) and layered mesh buffers (`overlay_layer_mesh_set/clear`, layers 0–7) work outside `ODIN_DEBUG`. Terrain uses mesh layer 0; brushes use mesh layer 1; splines use line layer 1 (curves, handles, point markers); PCG uses line layer 2 (points/normals/bounds) and mesh layer 2 (point markers); foliage uses mesh and line layer 3; sockets use line layer 4. | Hidden layers skip overlay output. |
| Undo | `BF_Editor/undo.odin` is a bounded stack for MapDB entity commands, authored component/system edits and opaque extension commands. `BF_Editor_Level/Undo.odin` pushes terrain (including clear deformation, spline corridor modes/splat painting and region lifecycle/resize snapshots), splat, decal stamp/clear/track, brush-add, brush-remove, grouped brush properties/transforms/visibility/face edits, multi-brush delete, grouped brush replacements (clip/subtract/union/intersect/hollow), spline add/remove/edit, PCG generator add/remove/edit (including asset and output-policy edits), grouped PCG generator transforms, PCG commit entity create/remove records, prefab instance add/remove/edit (including instance-local Bounds/Light override rebuilds), hierarchy entity reparent, socket add/remove/edit and layer changes through `push_external_command`; shared prefab/PCG gizmo drags and viewport brush/handle drags use grouped commands keyed by stable IDs. | Terrain lifecycle/resize undo uses bounded region snapshots; tiled regions are skipped and keep their existing non-undoable behavior. |
| Asset browser | `BF_Editor/browser.odin`: one directory; `.bmodel` tiles place at the cursor (terrain surface alignment when enabled, y = 0 fallback) or at the origin from toolbar Place, support array copies along +X under one grouped undo, and can replace the selected entity's model in place preserving transform; `.bprefab` entries route through extension point v21 `set_asset_drop_handler` to create persisted prefab instances at the cursor/origin with undo. | Sparse per-node `.bprefab` component overrides and instance-local overrides (section 21, panel edits Name/Asset/Transform) landed. Prefab instance placement/editing also lives in the Level Tools Prefabs section. Mesh-raycast placement is deferred beyond this plan; terrain hits cover placement. |
| Asset DB | `Core/asset_db.odin`: identity by `(Asset_Type, normalized source)`. `Map_DB_Entity_Desc` / `Info` carry `asset_id` plus `asset_source`; `.bmap` has an additive `ENTITY_ASSETS` section and prefab unpack preserves them. | No graph or socket asset types. Foliage species stay tool-local. |
| Asset cooking | `Engine/src/Tools/asset_cook` is a public glTF-independent cook package (`cook_write_bmesh/bmodel/bsk/banim`, quantization, optimization, LOD, meshlets, `Cook_Model_Node`); `asset_converter` imports it and `BF_Foliage` bakes static/skeletal foliage through it. `.blevel`/`.bprefab` and cook output share `Shared/Asset_Formats/container.odin`. Runtime only reads the formats. | Location decision: the library landed under `Tools/asset_cook`, not `Shared/Asset_Cook`. |
| Graphs | CalcUI `NodeGraph` in `BF_UI/CalcUI/src/GUI/NodeGraph`; `Graph.odin` and `Material_Graph.odin` register node catalogs and save `.bgraph` text files. Node constants are `Graph_Config_Entry` values and are editable in the node body. | Reuse this for PCG. Do not write a second graph editor, and keep constants editable in the node. |
| Scheduler | `BF_DAG` builds a frame DAG from registered systems; exposes `parallel_for`, external job/sync nodes (`external_create/signal/reset/wait_for_system_name`) and pre-frame hooks. `Core.EDITOR_ACCESS_LEVEL_PCG` orders `BF_Editor_Level.PCGStep` after the level UI step. | PCG uses one `Editor_Job` per generator; foliage jobs attach through external nodes. Work is not submitted into the frame DAG itself. |
| Missing systems | Splines (with mesh snapping, split/join, offset UI and spline-driven terrain flatten/raise/carve and splat painting), the PCG foundation, manual overrides, commit undo and bounded entity commit landed in `BF_Editor_Level`; prefab instances place/persist from the Level Tools panel and Asset Browser drag/drop/Place; the Prefabs section also authors `.bprefab` drafts (new/load/add node/save/unpack) and edits instance-local Transform/Name/Asset/Bounds/Light overrides; the `BF_Foliage` extension landed. Runtime named-socket attachment/resolution exists (`Core/socket.odin`, `BF_GPU/Socket.odin`, `.bmodel` node tables), and editor socket authoring/rules land in `Sockets.odin`/`Sockets_UI.odin`; brush viewport drags and spline/prefab/generator shared-gizmo translation drags snap to socket positions, while PCG socket assembly consumption remains outside the non-PCG/non-foliage scope (§20). Editor-only layers land in `Layers.odin`/`Layers_UI.odin`. The `.bprefab` format, nesting, sparse per-node component overrides (Transform/Name/Asset/Bounds/Light), instance-local overrides and unpack-to-entities exist. `Validation.odin` checks level authoring data and references; `Build.odin`/`Nav_Bake.odin` add the level build pipeline (validation-gated brush mesh/model/collision cook, `.bnav` nav bake and deterministic `.bbuild` manifest); MapDB runtime chunk streaming remains the runtime path. | PCG evaluation/preview/commit/bake run in-package. Spline consumers can sample in-package. Foliage generator and static/skeletal bake landed. |

## 3. Non-negotiable architecture corrections

1. **Owner names.** The level tool is the `BF_Editor_Level` extension. `BF_Editor` is the
   host module. The foliage generator is the `BF_Foliage` extension.
2. **No imaginary SDK.** There is no Level Authoring SDK. Add a narrow service ABI to
   `Core` and register it from `BF_Editor_Level`.
3. **`.blevel` is the authoring sidecar.** It is editor-only. `.bmap` stays the level
   document/runtime output. Do not add authoring sections to `.bmap`.
4. **Undo has a bridge but not full coverage.** The editor exposes external commands and
   the level extension uses them for terrain/splat/brushes/splines; do not promise "undo covers
   everything" until generator and brush face/vertex edits use the same bridge.
5. **Overlays are layered for lines and meshes (landed).** Tools write
   `overlay_layer_lines_set` / `overlay_layer_mesh_set` in their own layer (0–7); layers work
   outside `ODIN_DEBUG`. Terrain owns mesh layer 0, brushes mesh layer 1 and splines line
   layer 1; PCG uses layer 2 and foliage uses mesh/line layer 3.
6. **There is no instanced preview.** Everything visible as a mesh is currently a MapDB
   entity streamed into ECS/GPU. Preview points as overlays; commit bounded entity counts
   or generated assets. Do not assume thousands of preview instances. BF_GPU already has an
   indirect instanced path, but it is ECS/chunk-driven and has no entity-less batch source.
7. **PCG is not a module.** PCG is part of `BF_Editor_Level`; do not plan a separate
   `BF_PCG` module or a PCG subpackage for v1. Keep the code in `PCG_*.odin` files in the
   extension package until a pure data-only core is justified.
8. **The main viewport becomes the foliage preview (landed in `BF_Foliage`).** CalcUI has no
   3D viewport widget. `set_preview_mode` / `preview_mode` plus layered preview meshes exist;
   while the foliage tool is visible and enabled, the main viewport shows a map-free preview,
   not a new widget.
9. **Cooking is now public and glTF-independent (landed).** `Engine/src/Tools/asset_cook`
   takes cooked-mesh/skeleton/animation inputs and writes `.bmesh/.bmodel/.bsk/.banim`;
   `asset_converter` builds those inputs from glTF.
10. **`Asset_ID` reaches MapDB (landed).** `Map_DB_Entity_Desc` / `Info` carry `asset_id`
    plus `asset_source`; `.bmap` writes the additive `ENTITY_ASSETS` section; prefab unpack
    and browser placement preserve the linkage. PCG commit will use the same fields.
11. **Layered preview meshes are the preview path (landed).** Terrain owns mesh layer 0;
    brushes use layer 1; PCG and foliage get separate layers. The old single terrain triangle
    slot is not a general preview buffer.

## 4. Architectural boundaries

### `BF_Editor` module (existing)

Owns the editor shell, docking, menus, camera, viewport, Inspector, selection, shared
gizmo, asset browser, Folder Tree, Terminal and the MapDB-backed undo stack.

### `BF_Editor_Level` extension (existing)

Owns:

- Level authoring layers stored outside MapDB.
- Terrain, splat, brushes, splines and generator records.
- The Scene Hierarchy view and level tool panels.
- Terrain and material graph panels.
- Level validation and `.blevel` persistence.
- A **Level Authoring Service** registered through the Core ABI.

### Level Authoring Service (landed in Core)

The narrow editor-only ABI is landed in `Core` (mirroring the MapDB pattern) and registered
from `BF_Editor_Level`. Mark it editor-only; runtime builds must not resolve it. Current
queries:

```odin
// Landed in Core/level_service.odin (version 1), append-only.
Level_Service_ABI :: struct {
    instance:    rawptr,
    api_version: u32,
    revision:    proc(instance: rawptr) -> u64,
    terrain_height_at: proc(instance: rawptr, x, z: f32, out_height: ^f32) -> bool,
    terrain_normal_at: proc(instance: rawptr, x, z: f32, out_normal: ^[3]f32) -> bool,
    terrain_splat_at:  proc(instance: rawptr, u, v: f32, out_weights: ^[4]f32) -> bool,
}
```

Do **not** expand the ABI for splines or generators while PCG and the spline code live in the
same `BF_Editor_Level` package. Add queries only when a second extension actually consumes
them. Never expose internal `dynamic` arrays or pointers to Level extension state across a
DLL boundary. Fill caller-provided structs with owned lengths, exactly as MapDB does.

### `BF_Foliage` extension (landed)

Owns species/preset authoring, deterministic vegetation geometry, static and skeletal output
selection, LOD construction and species preview. Species are a tool-local authoring concept;
they do not appear in the level document, the asset DB or PCG. The tool's only external
output is generated vegetation assets. Distribution is PCG's job in the level extension,
using baked assets referenced by `Asset_ID` plus source. Its preview uses the editor's
map-free preview mode and the non-debug layered preview mesh.

Landed in `Engine/src/Extensions/BF_Foliage` (`Species.odin`, `Rng.odin`, `Tree.odin`,
`Geometry.odin`, `File.odin`, `Cook.odin`, `UI.odin`, `Mod.odin`). Species presets save as
`.bspecies` under `assets/foliage/species`; baked output goes under
`foliage/{meshes,models,skeletons,animations}`.

## 5. Document model and persistence

### Current truth

`Map_DB_Document` has `entities`, `assets`, `chunks`, and lookup maps. `Map_Entity` has
`entity_index`, `name`, `kind`, `parent`, `children`, `transform`, `render_model`,
`light`, `tags`, `asset_refs`, `asset_id`, `asset_source`, `chunk`, `bounds` and
`spatial_state`. `.bmap` also carries additive `ENTITY_ASSETS`, `TERRAIN`, `TERRAIN_TILES`
and `POST` sections. The editor ABI can create entities with a name, parent, transform,
render model, light and asset linkage; it cannot set kind, tags or custom records.

`entity_index` is stable while the entity is alive, but it is recycled after deletion.
It is acceptable for live MapDB references. It is **not** acceptable as the persistent
identity of a generated item.

### Persistence decision (locked: `.blevel` sidecar)

- `BF_MapDB` continues to own entities in `.bmap`.
- `BF_Editor_Level` writes a versioned `.blevel` next to the `.bmap`.
- `.blevel` currently has sections 1–26: document ID state (`DOC`), active-region terrain
  (`TERRAIN`), splat (`SPLAT`), brushes with per-brush texture (`BRUSHES`), extra terrain
  regions (`REGIONS`), region metadata/brush sequence/surface rules/base heights
  (`TERRAIN_EXTRA`), per-level post override (`POST`), paged tiled-region metadata
  (`TERRAIN_META`), per-brush hidden flags in brush order (`BRUSH_FLAGS`), splines
  (`SPLINES`), PCG generator records (`PCG_GENERATORS`), additive PCG extras
  (`PCG_GENERATOR_EXTRAS`: model asset refs and stable-ID ↔ committed entity mapping),
  prefab instance records (`PREFABS`: source path, placement transform and stable-ID ↔
  entity mapping with root flags), region names (`REGION_META`), brush face/vertex
  records (`BRUSH_FACES`), authored micro-decal records (`DECALS`: position, radius,
  normal push, depth, strength and shoulder), PCG manual transform overrides
  (`PCG_OVERRIDES`: stable point ID and position/rotation/scale, aligned with
  `PCG_GENERATORS`), owned `.slayer` paths (`SPLAT_LAYERS`), authored socket frames and
  rules (`SOCKETS`), editor-only layers (`LAYERS`: visibility/lock flags and
  membership), additive instance-local prefab overrides (`PREFAB_OVERRIDES`,
  aligned with `PREFABS` order), spline branch links (`SPLINE_BRANCHES`: stable
  branch ID plus two welded spline/point anchors), additive PCG bounds metadata and
  override slots (sections 23–24), decal extras (`DECAL_EXTRAS`: region ID, rotation
  and texture source aligned with `DECALS`) and layer entity membership
  (`LAYER_ENTITIES`: entity index and name snapshot aligned with `LAYERS`). Further
  editor-only flags go in new sections; do not append fields to existing sections
  without a version bump.
- Generator and prefab objects are authoring records in `.blevel`; they are not MapDB anchor
  entities. The level extension merges them into its Hierarchy tab for selection and
  details.
- Opening a level loads `.bmap` then the matching `.blevel`.
- The sidecar load is part of document identity (`level_doc_refresh`), not only the Open
  menu action, so the boot map, a play child and an API load all restore their terrain.
- Save writes the canonical `<project>/<asset_root>` sidecar and mirrors it next to the
  live `bin/<profile>` map, so a restart's boot map sees the same terrain without waiting
  for the build watcher. A Save As also updates the cached document path so the sidecar
  is not dropped by the next identity refresh.
- Section 6 (`TERRAIN_EXTRA`) carries the active region id, brush sequence, per-layer
  surface rules and undeformed base heightfield. On load, `deltas = heights - base`, so
  sculpting and undo work after a restart; an older file without the section folds its
  saved surface into the base. The editor also writes a `.delta` checkpoint next to a
  heightmap source. Decals are authored records in section 16 and replay into the
  renderer-owned layer after load, undo or terrain rebuild.
- The material graph is a separate `.bgraph` asset. Its path round-trips in the terrain
  section and a document load re-loads that graph and re-applies it to the terrain
  pipeline; a missing or rejected graph falls back to the prototype surface rather than
  leaving the previous document's shader active. A level save flushes a bound, applied
  graph to its asset first, so the path restored later points at the edits the user saw.
- `.blevel` is **editor-only authoring data**. It is not loaded by the runtime game build.
- The runtime/build output remains `.bmap` plus cooked assets.
- Do not add authoring sections to `.bmap` unless a non-editor runtime consumer appears.
- This mirrors the existing `.splat` sidecar pattern and avoids changing the MapDB ABI.

### Authoring object identity

Use the landed `Core.Level_Object_ID` type:

```odin
// Engine/src/Core/level_service.odin
Level_Object_ID :: distinct u128
```

- Current semantics: a persisted per-document counter (`LEVEL_NEXT_OBJECT_ID`); IDs are
  unique inside one document, not globally. Document that limitation, and add a document
  seed only if cross-level copy/paste needs global uniqueness.
- Store the ID in every authoring record and every generated item.
- Keep MapDB `entity_index` as the reference for committed MapDB entities; entity indices
  are recycled, so persist a stable-ID ↔ entity mapping in `.blevel` for committed PCG or
  prefab output.
- Never use array indices, document slots or generated output order as identity.

## 6. Viewport and interaction

- The editor camera and shared gizmo stay in `BF_Editor`. The level extension uses
  `viewport_rect`, `viewport_pointer`, `viewport_active`,
  `Renderer_Service_ABI.active_camera_view_proj` and its existing `level_pointer_ray`.
- Orthographic top/front/side views have landed in `BF_Editor`: projection picker, MMB
  pan and keyboard/wheel zoom. `Camera_Desc` carries `orthographic` / `ortho_height`.
  Mouse-wheel zoom uses `UI_Pointer_State.wheel` for both ortho and perspective.
- Split viewports have landed: `BF_Editor/view_panes.odin` lays out Single/Vertical/
  Horizontal/Quad panes with draggable ratio splitters, per-pane camera/projection,
  debug view and gizmo state, and publishes `Renderer_View_Pane` entries through
  `Renderer_Service_ABI.set_view_panes`. `BF_GPU` renders each pane into the shared
  maximum-pane target and blits it to the pane rect; overlays draw per pane with the
  pane camera. Picking, marquee, body drag, camera pan and the shared gizmo follow the
  focused or pointer pane. Extension point `viewport_rect` / `viewport_pointer` operate
  on the focused pane while `viewport_count` / `viewport_info` enumerate every pane and
  v28 `viewport_view_proj` returns any pane's camera matrices. Pick, press, gizmo and
  icon providers receive the pane index; the level extension routes terrain picks,
  brush drags, handle projection and authoring icons per pane.
- `UI_Pointer_State.mods` carries the shift/ctrl/alt bits from the last UI input event
  and is used by host multi-select (Shift adds, Ctrl toggles).
- `frame_bounds` and `set_camera_pose` (ABI v16) let tools frame generated/loaded terrain
  without fighting the editor's auto-frame.
- Map-free preview has landed: `Editor_Extension_Point.set_preview_mode` toggles
  `Renderer_Service_ABI.set_preview_mode`, which extracts an empty explicit entity set.
  Cameras, lights, the post chain and the overlay layers keep running. `BF_Foliage` and
  PCG use this for map-free preview.
- Host MapDB multi-selection has landed in `BF_Editor` (Shift adds, Ctrl toggles) along
  with shared multiple-object translate/rotate/scale about the selection bounds centre and
  one grouped undo command per drag. Extension-owned objects (brushes, spline points/whole
  splines, prefab instances, PCG generators) do **not** wait for host selection: the level
  extension keeps its own selection, publishes one external gizmo at the group centroid or
  object origin and applies the delta to every selected object under one coalesced undo
  command. That is a legitimate ownership model, not a fake host selection.
- The level extension owns terrain picking through the single `set_pick_provider` slot
  and claims Geometry-mode viewport presses through extension point v20
  `set_viewport_press_handler` (`Brush_Viewport.odin`), so a brush or handle click does
  not fall through to host entity picking. Selected-brush vertex and edge-midpoint handles
  are projected through `active_camera_view_proj` and picked by screen proximity; dragging
  them moves the vertex or translates the edge under one grouped undo command. Add a
  provider list only when a second extension actually needs to pick. `BF_Foliage` does not
  pick in the world.
- Layered line overlays have landed: `overlay_layer_lines_set` / `overlay_layer_lines_clear`
  over layers 0–7, with layer 0 as the original `overlay_lines_set`. Give each tool its own
  layer instead of appending to the level overlay.
- Layered mesh previews have landed: `overlay_layer_mesh_set` / `overlay_layer_mesh_clear`
  over layers 0–7, built outside `ODIN_DEBUG`. Layer 0 stays the terrain surface; layer 1
  is the solid brush preview. PCG and foliage take layers 2 and 3. Do not reuse the terrain
  triangle slot.

## 7. Brushes, CSG and full geometry tooling

Full solid geometry authoring is in scope: TrenchBroom/Anvil-style brushes, vertex/edge/face
editing, clipping, CSG and conversion to engine meshes. This is a geometry kernel, not a
thin record format.

**Landed so far:** `Brush.odin` derives world-space vertices, edges and face polygons
from a brush's plane set (Box, Cylinder and Convex; Stairs is reported unsupported
because it is a composite of boxes), and it has plane clip/split, convex subtract and
`level_brush_from_planes` with headless volume tests. `LEVEL_BRUSH` carries a per-brush
`texture` string and `.blevel` persists it; the Geometry panel adds Box/Cylinder/Stairs/Convex.
Brush multi-select (Shift add / Ctrl toggle), shared-gizmo translate/rotate/scale about
the selection centroid, grouped transform undo and multi-brush delete undo have landed.
Numeric brush fields (position, quaternion rotation, size, primitive parameter and material
key), configurable cylinder sides/stair steps, and undoable brush duplication have landed.
Clip/subtract UI, Convex primitive creation and persisted brush visibility have also
landed: clip uses a world axis/offset plane and keep side, subtract replaces the
first-selected target with convex fragments while cutters stay untouched, and fragments
are recentred so the gizmo and numeric position stay correct. `LEVEL_BRUSH_FACE`
records and `.blevel` section 15 (`BRUSH_FACES`) now persist stable face IDs,
local-space face loops, per-face materials and planar UV axes/scale/rotation/offset/flags;
records resync from topology on edits and preserve metadata through transforms, clip and
CSG. CSG union returns a set of convex pieces and intersect returns one convex brush,
both with diagnostics and Geometry panel actions under grouped undo. Face material and planar UV editing UI has landed, and Hollow replaces
convex brushes with plane-inset convex wall pieces preserving outer face metadata.
`Brush_Edit.odin` adds face push/pull (Extrude Face and Inset Face move the
selected face plane along its normal), vertex and edge translation on a shared
multi-point solver (the plane-only solve runs first; a convex hull of the moved face
loops handles non-planar results, rejecting only edits that remove a moved vertex or
degrade the solid) and edge bevels (a bisecting plane cuts the selected edge into a new
face); primitives are promoted to convex plane sets on the first edit and edits undo as
grouped brush states. `Brush_Mesh.odin` tessellates brushes with per-face material/UV
grouping (Stairs decomposes into step boxes) and bakes `.bmesh`/`.bmodel` through
`Tools/asset_cook`, while convex collision hulls are emitted to the shared `.bcol`
container format. Geometry-mode viewport picking, direct translation drags,
grid/vertex snapping and vertex/edge-midpoint handle picking and dragging have landed
through `Brush_Viewport.odin`. `Brush_Ops.odin` adds mirror-across-axis-plane and linear
array copies that preserve kind, primitive parameters and face metadata, with Geometry
panel controls under grouped add undo. Edge split and edge bridge cut the selected convex brush into two pieces under grouped replace undo through the Geometry Edge B selector.

### Brush representation (locked: hybrid polygon + plane)

- A brush is a convex solid with both editable face polygons and derived face planes.
- `LEVEL_BRUSH_FACE` stores a stable face ID, its vertex loop, material source, planar UV
  axes/scale/rotation/offset and flags. The landed slice keeps plane sets as the CSG
  source and derives/syncs face loops from topology, preserving metadata by face-plane
  match (with same-index fallback for resizes). Deriving planes from face loops remains
  part of the vertex-editing solve.
- Plane editing (clip, face push/pull, plane transform) rebuilds the affected face loops by
  half-space intersection.
- Vertex/polygon editing moves face vertices and recomputes adjacent planes through the
  plane-only solve. If a moved face would become non-planar, a convex hull of the moved
  face loops supplies the replacement plane set; edits that remove a moved vertex or
  degenerate the solid are still rejected.
- Box/Cylinder primitive parameters and Convex plane sets remain supported as authoring
  inputs; the face/vertex representation is the editing surface.
- Keep authoring data separate from tessellated render/collision geometry.
- Validate convexity, coplanarity, duplicate planes, non-manifold edges and zero-area faces.

### Authoring operations

- Create box/cylinder/convex primitives. Stairs is a composite/group of boxes, not one
  convex brush.
- Select one or many brushes; translate/rotate/scale through one extension-owned gizmo and
  one coalesced undo command.
- Vertex mode: move vertices, merge/snap vertices, grid and vertex snapping.
- Edge mode: select edges, split/clip, bridge where defined.
- Face mode: select faces, assign material, set UV axes/scale/rotation/offset, split.
- Clip/split a brush by a plane; keep either or both sides.
- Extrude and inset faces.
- Hollow a brush into a shell: produce multiple convex wall brushes, not one non-convex
  solid.
- CSG union, subtract and intersect across selected brushes. Subtract/union return a set of
  convex brushes; intersect returns one convex brush.
- Convert brush output to static mesh and collision geometry.
- Duplicate, mirror and array brushes with stable IDs preserved per copy.

### CSG kernel

- Operate on face polygons and their planes: split polygons by planes, reject outside
  fragments, rebuild convex solids, preserve face material/UV data per fragment.
- Keep the kernel independent of the editor UI and test it headlessly.
- Treat coplanar faces, touching solids and near-degenerate planes as first-class cases.
- Report partial failure with diagnostics instead of silently producing broken geometry.
- Do not rely on a generic triangle-mesh boolean library unless its watertightness and
  material preservation are proven.

### Mesh output

- Tessellate each face polygon into triangles with planar UVs.
- Emit a `.bmesh`/`.bmodel` through the public glTF-independent cooking library, or a
  layered preview mesh before the library lands.
- Generate a collision representation appropriate to the build pipeline when that exists.
  Convex brushes can emit convex colliders directly; do not assume trimesh collision.
- Keep authored brushes in `.blevel`; generated meshes are build/preview artifacts.

### Undo

- One command per brush operation or drag session, coalescing vertex/face drags the same
  way the editor coalesces transform drags.
- Store face/vertex/plane/material deltas, not whole level snapshots.
- Multi-brush transforms are one group command keyed by stable brush IDs.

Full CSG is in scope, but it ships in stages: hybrid records + primitive creation/solid
preview, then vertex/edge/face editing, then boolean CSG, then mesh/collision conversion.

## 8. Static mesh and prefab placement

- The browser places a cooked `.bmodel` by dragging a tile onto the viewport (terrain
  surface hit when Align is on, y = 0 fallback) or with the toolbar Place button at the
  origin.
- Landed: surface alignment for `.bmodel` drops uses the active terrain height/normal
  through the Level Authoring Service (`editor_ray_terrain_sampled`), aligned with
  `editor_rotation_align_to_normal`; mesh-raycast placement is deferred beyond this plan.
- Landed: array placement (1..64 copies along +X with configurable spacing under one
  grouped add undo) and replace-asset-preserving-transform (Asset Browser Replace swaps
  the selected entity's render model in place through the authored schema path) as
  editor-side operations on MapDB entities.
- `.bprefab` now provides editor-only prefab subtrees: stable node IDs, model references
  (`Asset_ID` plus persistent source), lights, sparse transform/name overrides, nested
  prefabs with cycle detection, and unpack-to-entities through MapDB. `.bmodel` stays a
  flat cooked render model; GLTF node hierarchies are baked at cook time.
- Prefab unpack preserves the node's `Asset_ID` and `Asset_ID` source (`Prefab.odin`
  fills `desc.asset_id` and `desc.asset_source`).
- Landed: prefab instance records in `.blevel` section 13 and Level Tools Prefabs-section
  placement (file picker at the last terrain cursor point or origin), delete, numeric
  transform editing with coalesced undo, Scene Hierarchy `Prefabs` rows, and placement undo;
  stable IDs are reused when undo recreates spawned entities.
- Landed: prefab authoring draft UI in the Prefabs section (`Prefab_Author.odin`,
  New Draft, Load, Save, node kind/name/parent/source fields, source picker, Add Node and
  Unpack Draft).
- Landed: the selected prefab instance publishes its placement transform on the shared
  gizmo, with Escape rollback and one grouped edit command.
- Landed: `.bprefab` Asset Browser drag/drop and toolbar placement through extension point v21
  `set_asset_drop_handler`.
- Landed: sparse per-node component/property overrides in `.bprefab` (`Transform`, `Name`,
  `Asset`, `Bounds`, `Light`) with `prefab_set_override_*` helpers; `prefab_unpack` applies
  them when flattening. Instance-local overrides are stored in `.blevel` section 21
  (`PREFAB_OVERRIDES`), applied over the source `.bprefab` overrides on spawn/rebuild,
  undo as prefab edit commands, validated (`prefab_override_*` including invalid
  Bounds/Light values) and edited in the Prefabs section for Transform, Name, Asset,
  Bounds and Light overrides.

## 9. Hierarchy, layers and organization

- The tree is a single-selection MapDB view with Add/Delete/Duplicate and component/system
  rows under entities; brush selection is extension-local multi-select (Shift add / Ctrl
  toggle). It merges synthetic `Brushes` and `Splines` groups above MapDB rows (rebuilt on
  brush/spline signature changes); splines expand to point rows. Terrain is a MapDB node
  named `Terrain` with a `[T]` marker.
- The level extension extends the merged tree to splines, PCG generators, prefab
  instances, sockets and layers (`Prefabs`, `Sockets` and `Layers` groups). Rebuild on
  `Core.engine_mapdb_revision()` and brush/spline/generator/prefab/socket/layer signatures.
  Objects on hidden layers are filtered out of the authoring groups. A Scene Hierarchy
  search field filters rows case-insensitively while keeping matching ancestors and groups.
- Selecting an authoring row shows its details in the level tool panel; the host Inspector
  remains MapDB-only. Do not block level authoring on a host inspector-provider ABI.
- Brush multi-select and entity isolate/hide are landed; entity hierarchy multi-select
  and entity row drag-reparent are landed. The editor Inspector shows one entity (with
  component/system sections) while position/rotation/scale and flags edits address the
  whole selection.
- Use the `Core.UI_Widget_Service` facade: `make_tree` / tree add/select, `make_search_field`,
  `make_asset_grid`, `make_scroll`, `make_combo_box`, `make_slider`, `make_check_box` and
  `make_text_box`. The facade has no `Make_Virtual_List`, so reach CalcUI through
  `UI_Service.get_gui` (as `Graph.odin` does) for widgets the facade has not wrapped.
- Layers and editor-only visibility/lock flags are landed in `.blevel` (`LAYERS`, section
  20) with authoring-object membership, plus MapDB entity membership in additive section
  26 (`LAYER_ENTITIES`: entity index and name snapshot). Level Tools assigns/clears the
  selected authoring object or selected MapDB entity, and the Scene Hierarchy groups
  layers. Hidden layers skip overlays, brush raycasts/snaps, PCG previews and hierarchy
  rows; hidden or locked objects reject selection and edits.
  MapDB entity flags are exposed through `Map_DB_Service_ABI.set_entity_flags` and drive
  `Spatial_State.Visible/Active` plus `Render_Model` visibility/static flags; the renderer
  extraction skips hidden or inactive entities and the streamer syncs flag edits in place.
  Layer-hidden entity members clear/restore the Visible flag through that API; locked
  layers gate Scene Hierarchy selection, drag-reparent and context actions. Entity
  visibility/isolate also remains available per-entity through the flags API, the
  Inspector checkboxes and the `H` / `Shift+H` / `Alt+H` commands.

## 10. Splines

Splines landed in `BF_Editor_Level` (`Spline.odin`). `Core/Editor/level_service.odin`
defines the `Level_Spline_Sample` value type; there is no spline query in the Core ABI.

### Data model [landed]

- Stable `Core.Level_Object_ID`.
- Local/world space and parent reference fields are persisted and editable in the
  Splines section.
- Open/closed.
- Cubic Bézier first. Do not mix Hermite and Bézier semantics without conversion.
- Control points with position, in/out tangents, tangent mode and per-point width/roll.
- Optional tags/attributes.
- Persisted in `.blevel` (`SPLINES`, section 10).
- Branching/connected networks: persisted branch links (`LEVEL_SPLINE_BRANCH`,
  `SPLINE_BRANCHES`, section 22) with stable IDs and two spline/point anchors welded in
  world space across world/local splines.

### Authoring

- [done] Create/extend/close, add/delete points, move points and tangents.
- [done] Snap to active terrain surface; mesh snapping landed through
  `level_spline_snap_point_to_mesh` (closest point on visible brush surfaces, Stairs by
  step boxes) with the `Snap Point to Brush Mesh` control and radius field.
- [done] Reverse, duplicate, split/join and offset UI (`Offset spline` fields under spline
  undo).
- [done] Branching/connected networks: `Branch Spline from Point`, `Connect Point to
  Nearest`, `Disconnect Point`, `Sync Branch Network` and branch status in the Splines
  section; point/transform/offset/snap edits propagate welded anchors through the branch
  graph, reverse/split/join remap point indices, and point/spline deletion prunes links.
- [done] Draw through overlay line layer 1 (curve, tangent handles, point markers and
  branch junction markers).
- [done] Keep spline selection in the level extension. The external gizmo moves/rotates/
  scales the selected point or whole spline under one coalesced undo command, with
  multi-point group selection through the same selection path.

### Consumers

Expose a sampling API inside the level extension (landed as `level_spline_sample_at`,
`level_spline_build_samples`, `level_spline_length` and helpers; world-space frames and
cumulative arc length, with deterministic fallbacks for degenerate segments):

```odin
Level_Spline_Sample :: struct {
    position: [3]f32,
    tangent:  [3]f32,
    normal:   [3]f32,
    binormal: [3]f32,
    width:    f32,
    roll:     f32,
    distance: f32,
    t:        f32,
}
```

PCG in the same extension calls it directly. Do not add spline queries to the Core
`Level_Service_ABI` until a second extension actually consumes them; `.blevel` owns the
canonical spline data. Spline-driven terrain flattening (`level_spline_flatten_terrain`)
uses these samples in `Spline_Terrain.odin`.

## 11. Landscape

- Terrain storage is `LEVEL_TERRAIN` in `BF_Editor_Level`, backed by a MapDB node named
  `Terrain` for hierarchy/gizmo/Inspector. The active region is slot 0 and
  `other_terrains` holds the rest; `region_id` is stable across active-region swaps.
- Implemented authoring: materialized heightfield regions, tiled/paged terrain and async
  tiled generation, heightmap PNG and terrain-graph sources, deterministic deformation
  `base + deltas` with a `.delta` sidecar, surface rules, splat layer-id map with named
  layers and base layer 0, physics heightfield collider, micro-decal API, per-level post
  overrides, `.bmat` terrain material and material graph, auto-LOD and the CDLOD grid.
- Mesh building uses the CDLOD grid builder only. The shelved `Voxel`,
  `Marching_Cubes` and `Dual_Contour` method placeholders are removed; there is no RTIN
  module or method. `.blevel` keeps a reserved method byte (written zero, ignored on
  read) for format compatibility.
- `.blevel` persists terrain, splat, regions, terrain metadata, deformation base/surface
  rules and post; keep new fields in new sections or bump the version.
- Authoring is complete for this plan: per-region decal layers and textured decals
  are landed (additive `.blevel` `DECAL_EXTRAS`, per-instance renderer decal layers and
  bindless textured-decal lists); lifecycle controls, region management, sculpt
  settings, splat resolution/invert, material graph binding, brush preview toggles and
  terrain-grid/collider controls have landed; the Splines section applies
  Flatten/Raise/Carve/Smooth/Restore terrain modes and paints or clears splat layers
  along a spline corridor with surface softness and undoable checkpoints. The optional
  GPU icon billboard pass is closed as not planned at the 128-icon UI-overlay cap.
- Keep sculpt/paint operations through `level_terrain_sculpt`, `level_splat_paint` and
  the stroke step. Spline-driven terrain flatten/raise/carve and splat-layer painting
  have landed.
- The Core `Level_Service_ABI` terrain queries have landed; do not expand them for splines
  or generators while PCG is in the same package.

## 12. PCG authoring integration

PCG is part of `BF_Editor_Level`. There is no `BF_PCG` module and no PCG subpackage for
v1; the evaluator lives in `PCG.odin`, generator runtime/jobs in `PCG_Generators.odin`,
asset/commit reconciliation in `PCG_Commit.odin` and the graph panel in `PCG_Graph.odin`.
The `PCG` graph kind, node catalog, deterministic point-set evaluator, `.blevel` generator
records, Hierarchy `Generators` group, preview on layers 2 and the
`EDITOR_ACCESS_LEVEL_PCG` / `BF_Editor_Level.PCGStep` job gate have landed. Distribution
node assets and bounded MapDB entity commit with stable-ID reconciliation
have also landed; manual overrides, commit undo, asset ID resolution and `.Bake_Assets`
output landed.

Landed foundation:

- `PCG.odin`: point sets, splitmix-derived deterministic IDs/seeds, terrain/spline/asset
  input snapshots, GUI-free catalog and evaluator (Terrain Grid, Spline Points, Scatter,
  Height/Slope/Splat/Spacing/Probability filters, Random Transform, Asset Selection and
  PCG Output), node diagnostics and timings.
- `PCG_Generators.odin`: generator CRUD/selection/undo helpers, per-generator `Editor_Job`
  snapshots and double-buffered handoff, preview state and line/mesh layer 2 buffers.
- `PCG_Commit.odin`: model asset refs (ID/source/weight), bounded `.Commit_Entities`
  commit to MapDB descriptors with `render_model`/`asset_id`/`asset_source`, stable-ID
  reconciliation (keep existing entities and manual transforms, drop recycled indices,
  remove stale generated entities) and spawn-failure rollback; hooks make it testable
  without MapDB. Manual transform overrides persist in `.blevel` section 17
  (`PCG_OVERRIDES`), are applied to preview points, are captured from manual committed
  entity transforms, report unmatched conflicts in status, and resolve asset IDs through
  the Core asset DB. Commit pushes an undo/redo command that removes created entities,
  restores removed stale entities through the hooks and restores mappings and overrides.
- `PCG_Bake.odin`: `.Bake_Assets` evaluates synchronously, decodes referenced
  `.bmodel`/`.bmesh` LOD0 geometry, merges transformed instances by material and writes
  deterministic `pcg/{meshes,models}/pcg_<generator_id>` cooked outputs through
  `Tools/asset_cook` (`LEVEL_PCG_BAKE_CAP` = 2048 points); the PCG panel routes the
  Commit/Bake action by output policy.
- `PCG_Graph.odin`: `PCG Graph` tool panel saving under `assets/graphs/pcg/`.
- `.blevel` sections 11 (`PCG_GENERATORS`) and 12 (`PCG_GENERATOR_EXTRAS`) round-trip
  generator records, assets and committed mappings; the Level Tools PCG section exposes
  add/delete/evaluate/commit, graph path picking, model asset picking, output policy,
  spline input binding and preview toggle.

- Reuse CalcUI `NodeGraph` through the existing `Graph.odin` pattern. Register a
  `kind="PCG"` and a PCG node catalog.
- Node constants are `Graph_Config_Entry` values, exactly like the terrain graph: they are
  editable in the node body and in the Inspector. Use `hidden_in_body` only for long
  strings, and `preview` / `preview_size` for asset thumbnails.
- PCG graph files are `.bgraph` text files under `assets/graphs/pcg/`. Keep path references
  for now; add a graph asset type only if the asset pipeline needs one.
- Store generator objects in `.blevel` with stable IDs, graph path/version, inputs,
  parameter overrides, seed, bounds, output policy, last status and manual overrides. Show
  them in the merged Hierarchy tab; do not create MapDB anchor entities.
- Preview uses its own line layer for points/normals/bounds and a layered preview mesh for
  asset geometry. Do not create one MapDB entity per point and do not reuse the terrain
  triangle slot.
- Commit is bounded: either create MapDB entities for a small committed set or generate
  assets through the cooking API once it exists. Persist the stable-ID ↔ entity mapping in
  `.blevel`; entity indices are recycled.
- Add `EDITOR_ACCESS_LEVEL_PCG` and order `PCGStep` against `UiStep` with read/write masks;
  the scheduler has no arbitrary task-graph submission.
- Use one `Editor_Job` per generator, each gating `BF_Editor_Level.PCGStep` through its own
  external node. The step runs when all in-flight generator jobs finish; if one slow
  generator stalls previews, add a small pool of gated step systems later.
- Use `Scheduler_Service.parallel_for` for batched point work inside the PCG step. The job
  worker must not touch level state, MapDB or UI; publish results through a double-buffered
  handoff consumed by the step.
- Determinism must derive randomness from graph seed, node ID, source ID and point
  identity, never a single global sequence.

Detailed PCG design is in `Plans/pcg-plan.md`.

## 13. Foliage integration boundary

- The foliage generator is the **`BF_Foliage` extension**, not a module and not part of
  the level extension.
- It owns species/preset authoring, deterministic growth, branch/leaf geometry, LOD and
  both static and skeletal output construction in v1.
- Species definitions are tool-local: parameter tunings stored by the tool. They are not
  saved in `.blevel`, not an asset type and not visible to PCG.
- The tool's external output is generated `.bmesh`/`.bmodel` assets and `.bsk`/`.banim`
  skeletal output through the shared glTF-independent cook API.
- It does not consume the Level Service. It does not know about terrain, splines or the
  map. Its preview is a map-free viewport mode with a layered preview mesh.
- Distribution is PCG's job in the level extension, using the baked assets referenced by
  `Asset_ID` plus source.
- The cook API (`Engine/src/Tools/asset_cook`), `Asset_ID`, map-free preview mode and
  layered preview meshes have landed; `BF_Foliage` saves static and skeletal output through
  them. Species presets are `.bspecies` files under `assets/foliage/species`.
- It cannot show a panel-local 3D preview. Use the main viewport preview mode and the
  layered preview mesh.

Detailed foliage design is in `Plans/foliage-generator-plan.md`.

## 14. Sockets

Runtime named-socket attachment/resolution has landed: `Core/socket.odin`
(`engine_entity_attach_to_socket`/detach/query/world transform), `Core/SDK.odin` renderer
socket hooks, `BF_GPU/Socket.odin`, cooked `.bmodel` named nodes (`Cook_Model_Node`) and
`Core/tests_socket.odin`. A socket is a named transform on a skinned joint or static model
node.

Editor socket authoring and rules have landed in `BF_Editor_Level`:

- `Sockets.odin`: `LEVEL_SOCKET` stores a stable socket ID, owner authoring object ID
  (brush, spline, generator or prefab instance), name, local position/rotation/scale,
  category, tags, accept/reject tags, max connections and angle/scale limits.
  `LEVEL_SOCKET_CONNECTION` and `level_socket_connection_check` validate owner validity,
  tag rules, connection limits, axis angle limits and scale ranges; owner world-transform
  composition resolves world position/axis for brushes, splines, generators and prefabs.
- `Sockets_UI.odin`: the Level Tools `Sockets` section creates/deletes sockets, binds the
  owner, edits name/category/tags/rules/limits under coalesced undo and adds/removes
  connections; the Scene Hierarchy shows a `Sockets` group.
- `.blevel` section 19 (`SOCKETS`) round-trips sockets and connection records; validation
  reports invalid/duplicate IDs, missing owners, invalid scales, invalid angle/scale
  limits and accept/reject rule conflicts.
- Socket frames draw on overlay line layer 4 and respect layer visibility.

Remaining: PCG consumption of sockets for assembly queries (outside the non-PCG/non-
foliage scope; see §20). Brush viewport drags and spline/prefab/generator shared-gizmo
translation drags support socket snapping.

## 15. Graph editor integration

- Reuse CalcUI `NodeGraph` and `Node_Graph_Inspector`. Do not write a second editor.
- Reuse the registration/serialization pattern in `Graph.odin` and
  `Material_Graph.odin`.
- Keep node constants as `Graph_Config_Entry` values so CalcUI draws them in the node body
  and the Inspector edits them. Use `hidden_in_body` for long strings and `preview` /
  `preview_size` for thumbnails.
- Use the existing connection policy and type-compatibility hook.
- Use the graph's own undo/copy/paste/regions/reroutes.
- Do not unify execution semantics across terrain, material and PCG. Shared UI, separate
  evaluators.

## 16. Undo and transactions

Current state: `BF_Editor/undo.odin` is a bounded command stack for MapDB entity
operations and opaque extension commands. `Editor_Extension_Point` exposes
`push_external_command` / `drop_external_commands`; `BF_Editor_Level/Undo.odin` records
terrain strokes, splat strokes, brush add/remove/duplicate, grouped brush
properties/transforms/visibility, multi-brush delete, one replace command for
clip/subtract result sets keyed by before/after indices and stable IDs, spline
add/remove/edit commands (point edits, mode/width/roll changes, gizmo transforms and
duplicates), PCG generator add/remove/edit commands (including asset and output-policy
edits), grouped PCG generator transforms, PCG commit entity create/remove records,
prefab instance add/remove/edit commands (placement recreates entities with
reused stable IDs; edits apply transform deltas to root entities, including shared
gizmo drags), socket add/remove/edit commands and layer list changes. Host
multi-object translate/rotate/scale, Inspector parent/paste edits and authored
component/system edits use grouped undo commands. Direct Geometry-mode brush
viewport drags and vertex/edge handle drags use one grouped command keyed by stable brush
IDs. Decal stamp, clear and track drags use one undo command each; PCG commit undo removes
created entities, restores removed stale entities through the commit hooks and restores
committed mappings and overrides. Spline terrain modes (including Smooth and Restore) and splat painting/clearing push
terrain and splat undo commands; terrain region add/remove/duplicate/resize, blank-terrain creation
and deletion push bounded region-snapshot commands; prefab instance-local override edits
rebuild entities and push the prefab edit command.

Policy:

1. Keep the external-command bridge as the single interleaved stack; do not add a second
   level-owned undo stack.
2. Authoring edits use the same grouped command pattern; terrain lifecycle/resize do so
   through bounded region snapshots.

Recommended command representation for extension data:

- Terrain/sculpt/splat: record the affected tile/row range and before/after bytes.
- Brushes: record face/vertex/plane/material deltas keyed by stable face/brush IDs.
- Splines/generators: record compact create/delete/modify records keyed by stable IDs.
- Graph edits: use the `NodeGraph` undo stack.
- Never store whole generated outputs in undo records; store source operations and
  references.

Merge/coalesce strokes by brush session, exactly as the editor coalesces transform drags.

### 17. Validation and build

`.bmap` save and asset cooking exist, and `BF_Editor_Level/Validation.odin` provides the validation pass with a Validation section in the Level Tools panel (`Validate Level` logs every issue to the terminal and updates the summary status).

Landed validation checks:

- missing or stale `Asset_ID` / source references in MapDB render models and
  generator model assets, plus failed asset loads,
- unloaded/failed terrain material graph and PCG graph files and unsupported
  graph versions,
- invalid terrain cell size, sample-layer dimensions and non-finite heights,
- too-short splines and degenerate spline segments,
- generator records with missing graph paths or spline inputs, `Bake_Assets`
  generators without model assets (`pcg_bake_no_assets`), orphan overrides and committed
  entity mappings pointing at a recycled or deleted entity,
- prefab sources with empty/missing files, zero/invalid scales and stale entity
  mappings, plus instance-local overrides with invalid/duplicate node IDs or a missing
  prefab node,
- socket records with invalid/duplicate IDs, missing owners, invalid scales/limits or
  conflicting accept/reject rules,
- layer records with invalid/duplicate IDs, missing or duplicate members, or an object
  assigned to more than one layer.

The checks are GUI-free and report owned `LEVEL_VALIDATION_ISSUE` records
(severity, stable code, message) so panel and tests use the same list. The
report reveals the terminal when there are issues.

The explicit `Build Level` action lives in the Validation section (`Build.odin`,
`Nav_Bake.odin`, `tests_build.odin`):

- validation runs first; any error-severity issue aborts the build before
  output directories or artifacts are written,
- visible, layer-visible brushes cook to `levels/<level>/brushes.bmesh`,
  `brushes.bmodel` and `collisions.bcol` through the shared brush cook path
  (hidden brushes and hidden-layer objects are skipped),
- the active flat terrain bakes a deterministic nav grid to
  `levels/<level>/nav.bnav` (`Shared/Asset_Formats/bnav.odin` +
  `Tools/asset_cook/bnav_write.odin`) with slope-limit walkability and brush
  AABB obstacles; tiled or missing terrain skips the nav artifact,
- `levels/<level>/level.bbuild` is a deterministic container manifest listing
  artifact kinds, relative paths and byte sizes plus brush/collision/nav counts
  and terrain/entity/spline/prefab/socket/layer counts (no timestamps or
  machine-specific paths),
- streaming remains the runtime MapDB chunk streamer; the build records level
  counts for packaging without changing `.bmap` streaming data.

The explicit `Build Level` action landed once brush baking, collision/nav generation and
deterministic packaging existed (see above); generated asset cooking is handled by PCG
and foliage bake actions.

## 18. Implementation phases

### Phase 0 — ABI and test wiring [done]

- [done] Add the Level Authoring Service ABI to `Core` and register it from `BF_Editor_Level`.
- [done] Add the `BF_Editor_Level` package to `Project/rbs/test_runner.odin`.
- [done] Define the `.blevel` schema and migration policy.

### Phase 1 — Persistence and transactions [done]

- [done] `.blevel` read/write with version and migration; editor-only, never loaded by
  runtime.
- [done] Stable authoring IDs (`Core.Level_Object_ID`).
- [done] Extension-level undo transactions.
- [done] Save/load terrain, splat and brushes.

### Phase 1.5 — Shared foundations [done]

- [done] Extract a glTF-independent cook API for `.bmesh`, `.bmodel`, `.bsk` and `.banim`
  (`Engine/src/Tools/asset_cook`): cooked vertex/index/skin/LOD inputs,
  `Asset_Pipeline_Settings`, meshoptimizer, and a shared container writer.
- [done] Add `Asset_ID` + persistent source to `Map_DB_Entity_Desc` / `Info`, version `.bmap`
  (additive `ENTITY_ASSETS` section, minor 1), and preserve it through `prefab_unpack` and
  browser placement. PCG commit uses the same descriptor fields when Phase 7 lands.
- [done] Add a shared container writer for `.blevel`, `.bprefab` and cook output instead of a
  fourth private envelope writer.

### Phase 2 — Viewport and editor integration [done]

- [done] Place-at-cursor drag/drop in the asset browser.
- [done] Layered line overlays (`overlay_layer_lines_set`, layers 0–7).
- [done] Orthographic top/front/side views in `BF_Editor` (projection picker, MMB pan,
  keyboard zoom).
- [done] `BF_DAG` external-node job helper for long editor jobs (`Core/editor_job.odin`).
- [done] Append `wheel` and shift/ctrl/alt bits to `UI_Pointer_State`; then add mouse-wheel zoom.
- [done] Map-free preview mode for tool-owned previews (`set_preview_mode` on the editor
  and renderer ABIs).
- [done] Layered preview meshes (`overlay_layer_mesh_set/clear`) that work outside
  `ODIN_DEBUG`; terrain on layer 0, brushes on layer 1.
- [done] Merge authoring objects into the level Hierarchy tab (a `Brushes` group) and add a
  tool-local brush details panel with undoable delete.
- [done] Host multi-select (Shift add / Ctrl toggle) and multi-object translation,
  rotation and scale in `BF_Editor` with one grouped undo command.
- [done] Extension-local brush multi-select (Shift add / Ctrl toggle) in the Scene
  Hierarchy, tool-local selection details, and a shared group gizmo (translate, rotate,
  scale about the selection centroid) with grouped undo by stable brush IDs and
  multi-brush delete undo.
- [done] Extension-local spline point multi-select (Shift add / Ctrl toggle) with a shared
  group gizmo over the selected points, grouped point delete/snap and overlay highlight;
  single-point, whole-spline and multi-point selection share one selection path.
- [done] Extension-local generator multi-select (Shift add / Ctrl toggle in Scene
  Hierarchy) and a shared bounds gizmo (translate/rotate/scale about the selection bounds
  centre, Escape rollback, grouped generator undo).

### Phase 3 — Brush/CSG geometry kernel [done]

- [done] Convex brush records, plane intersection and derived topology.
- [done] Plane clip/split and convex subtract kernel, tested headlessly.
- [done] Hybrid face/vertex + plane brush records with stable face IDs, material and UV
  data persisted in `.blevel` (`BRUSH_FACES`); face loops resync from plane topology.
- [done] Primitive creation (Box/Cylinder/Stairs/Convex), brush selection and solid preview.
- [done] Geometry-mode viewport picking, direct drag translation, grid/vertex snapping
  (`Brush_Viewport.odin`, extension point v20 press handler), non-planar vertex solves via
  convex hull fallback, edge translation and viewport vertex/edge-midpoint handle picking
  and dragging, edge split and edge bridge.
- [done] Per-face material/UV editing UI: the Geometry section selects a face by
  stable ID and edits its material, planar UV axes/scale/offset/rotation and flags
  under the coalesced brush edit session.
- [done] Hollow turns convex brushes into convex wall pieces by subtracting a
  plane-inset inner solid, preserving outer face metadata; Stairs is reported
  unsupported. Geometry panel action with thickness and grouped replace undo.
- [done] Clip/subtract UI, persisted visibility and recentred convex results.
- [done] CSG union returns a convex piece set and intersect returns one convex brush,
  both with diagnostics; Geometry panel Union/Intersect actions undo as grouped
  replacements.
- [done] Convex brush edits: face push/pull (Extrude Face / Inset Face), vertex and edge
  moves with plane-only solve first and convex hull fallback for non-planar results
  (non-planar/degenerate/topology diagnostics), and edge bevels in `Brush_Edit.odin`;
  primitives promote to convex plane sets on the first edit and `LEVEL_BRUSH_STATE`
  restores kind through grouped undo. Headless tests cover geometric results, rejected
  edits and undo/redo; edge split and edge bridge cut a brush into two convex pieces
  under grouped replace undo with diagnostics.
- [done] Brush-to-mesh output: `Brush_Mesh.odin` tessellates convex brushes (Stairs as step
  boxes) with material grouping and planar UVs, bakes `.bmesh`/`.bmodel` through
  `Tools/asset_cook`, and emits convex colliders to `.bcol` (`Shared/Asset_Formats/bcol.odin`,
  `cook_write_bcol`); the Geometry panel exposes face offset, vertex/edge selectors, bevel
  depth, export name and Bake Brush Mesh.
- [done] Brush mirror/array copies (`Brush_Ops.odin`): reflect selected brushes across a
  world axis plane (preserving primitive parameters and convex face metadata) and produce
  linear array copies along a world axis; Geometry panel controls create fresh stable IDs
  under grouped add-many undo, with headless tests.

### Phase 4 — Splines [done]

- [done] Data model, `.blevel` persistence (`SPLINES` section 10), sampling API.
- [done] Point/tangent editing, extension-local selection/gizmo and overlay line layer 1.
- [done] Tests for sampling, closed/open and degenerate segments.
- [done] Multi-point selection (Shift add / Ctrl toggle in Scene Hierarchy) with a shared
  group gizmo about the selected-point centroid, grouped delete and terrain snap, and
  overlay highlighting for every selected point.
- [done] Split at an interior point of an open spline and join the selected spline to the
  nearest endpoint of another open spline, with world/local conversion and atomic grouped
  undo through spline-list snapshots; closed/invalid split cases are rejected.
- [done] Spline transform/label/tags UI: World/Local space, local origin and rotation,
  parent object ID, label and tags fields under the coalesced spline edit session.
- [done] Mesh snapping via closest-point queries on visible brush surfaces, with the
  Splines section mesh snap radius control.
- [done] Branching/connected networks: persisted branch links in `.blevel` section 22
  (`SPLINE_BRANCHES`), `Branch Spline from Point`, `Connect Point to Nearest`,
  `Disconnect Point`, `Sync Branch Network`, welded anchors that propagate through
  transforms/offsets/snaps and remap or prune on reverse/split/join/delete, junction
  overlay markers, network traversal helper and validation checks.

### Phase 5 — Landscape persistence and tools [done]

- [done] `.blevel` terrain/splat persistence.
- [done] Core Level Service terrain queries.
- [done] Multi-region terrain, tiled/paged generation and async tiled build.
- [done] Deformation deltas with `.delta` sidecar, base/surface rules and brush sequence.
- [done] Terrain material `.bmat`, material graph editor, terrain-backed MapDB node and
  physics heightfield collider.
- [done] Micro-decal API and persistent decal authoring (shoulder, Track Drag, undo,
  `.blevel` section 16 replay), per-level post override, Environment/Post/Chunks/Terrain
  panel sections, splat layers/names/base layer.
- [done] Spline-driven terrain modes and splat editing: `level_spline_apply_terrain`
  blends the active terrain along the spline corridor with smoothstep falloff and
  surface softness for Flatten, Raise (raise-only), Carve (carve-only), Smooth (3x3
  neighbourhood average) and Restore (remove deformation back to the base) modes;
  `level_spline_paint_splat` paints and `level_spline_clear_splat` erases a splat layer
  along its corridor deterministically with the same falloff. The Splines section
  exposes mode, width, strength, offset, `Apply Spline to Terrain`, splat layer id,
  `Paint Splat to Spline` and `Clear Splat to Spline` with terrain/splat undo and a
  delta checkpoint for terrain modes.
- [done] Terrain lifecycle/resize undo: `LEVEL_TERRAIN_DOC_SNAPSHOT` deep-copies regions
  (bounded by `LEVEL_TERRAIN_UNDO_STATE_MAX_BYTES`, reusing matching MapDB nodes) and
  `LEVEL_UNDO_TERRAIN_STATE` backs New Blank Terrain, Add/Remove/Duplicate/Resize Region
  and Delete Terrain.
- [done] Removed the shelved Voxel, Marching_Cubes and Dual_Contour terrain mesh
  method placeholders from `Document.odin`, the Terrain panel, graph generation gating,
  tiled generation and tests. CDLOD grid is the sole terrain builder, with no RTIN
  module; `.blevel` keeps its reserved method byte (written zero, ignored on read).
- [done] Further spline-driven landscape operations: Smooth and Restore corridor modes
  plus Clear Splat to Spline, with Splines panel controls, undo labels and headless
  tests. Remaining panel gaps are in §21.3; all are landed.

### Phase 6 — PCG foundation [foundation landed]

- [done] PCG graph kind and node catalog on CalcUI NodeGraph (`PCG_Graph.odin` +
  `level_pcg_register_catalog`): Terrain Grid, Spline Points, Height/Slope/Splat filters,
  Random Transform and `PCG Output`, with typed `point_set` connections rejected across
  incompatible types.
- [done] Editable node constants via `Graph_Config_Entry` (node body + Inspector);
  `PCG_Graph.odin` registers the `PCG Graph` tab and saves/loads `.bgraph` under
  `assets/graphs/pcg/`. Asset thumbnail previews remain future node work.
- [done] Generator records in `.blevel` section 11 (`PCG_GENERATORS`), shown in the merged
  Hierarchy tab as a `Generators` group and edited from the Level Tools PCG section
  (add/delete/evaluate, spline input binding, preview toggle); add/delete/edit are
  undoable. Committed mappings and manual overrides landed with Phase 7.
- [done] Preview via dedicated line layer 2 (points, normals, bounds) and layered preview
  mesh layer 2 (point markers); no MapDB entities are created per point.
- [done] `EDITOR_ACCESS_LEVEL_PCG` ordering and one `Editor_Job` per generator gated by
  `BF_Editor_Level.PCGStep`; the job snapshots graph text, terrain/splat and spline inputs
  and hands results back through a pending result slot. A synchronous fallback runs when
  no scheduler is available.
- [done] Deterministic evaluation and diagnostics: seeds/IDs derive from generator, node,
  source and sample identity; per-node counts/timings and error messages are recorded;
  spline sampling calls the canonical `level_spline_sample_at`.
- [done] Distribution nodes (`Scatter`, `Spacing Filter`, `Probability Filter`,
  `Asset Selection`) and generator model assets; graph path picker and output policy in
  the Level Tools PCG section.
- [done] Bounded MapDB entity commit with `.blevel` section 12 stable-ID mapping,
  existing-entity/manual-transform preservation, recycled-index detection and stale-entity
  removal.
- [ ] Remaining PCG work: additional distribution nodes, `parallel_for` batching and
  per-point asset preview thumbnails (Phases 7+).

### Phase 7 — PCG distribution and commit [landed]

- [done] Surface/spline sampling (`Terrain Grid`, `Spline Points`, `Scatter`) and
  deterministic `Spacing Filter`/`Probability Filter`.
- [done] Filtering and transform nodes (`Height`/`Slope`/`Splat` filters, `Random Transform`,
  `Asset Selection`).
- [done] Small bounded commit to MapDB entities (`Commit_Entities`, cap 512) with a
  stable-ID ↔ `entity_index` mapping in `.blevel` and `Asset_ID` + persistent source.
- [done] Basic reconciliation: keep existing valid entities and their manual transforms,
  drop recycled/foreign indices without touching them, remove stale generated entities,
  roll back newly created entities on spawn failure.
- [done] Manual transform override records keyed by stable point ID in `.blevel` section
  17 (`PCG_OVERRIDES`), applied to preview points, captured from manual committed entity
  transforms, reported as status conflicts when invalidated.
- [done] Committed-output undo/redo records (remove created entities, restore removed
  stale entities through hooks, restore mappings and overrides).
- [done] Committed `Asset_ID` resolution through the Core asset DB.
- [done] Baked asset output (`.Bake_Assets`): `PCG_Bake.odin` decodes source `.bmodel`/
  `.bmesh` LOD0 geometry, merges transformed instances across material groups and writes
  deterministic cooked `.bmesh`/`.bmodel` outputs through `Tools/asset_cook` within
  `LEVEL_PCG_BAKE_CAP`; the policy combo and Commit/Bake action run it.

### Phase 8 — Foliage extension [landed]

- [done] New `BF_Foliage` extension (`Engine/src/Extensions/BF_Foliage`) and Foliage
  Generator panel, registered in `Project/config/project.toml`, the test runner and the
  headless skip list.
- [done] Tool-local `.bspecies` species presets under `assets/foliage/species`: nine
  profiles, validation diagnostics and deterministic splitmix generation.
- [done] Deterministic skeleton/geometry with trunk, roots, branches, leaf anchors,
  full/cards/hybrid leaf representations, up to four LODs and safe limit truncation.
- [done] Foliage Generator panel (species library new/duplicate/save/delete, profile,
  representation and output choices, parameter controls, validation status, preview LOD,
  skeleton lines and Bake Model).
- [done] Map-free main-viewport preview via `set_preview_mode`, overlay mesh and line
  layer 3.
- [done] Static and skeletal output in v1 through `Tools/asset_cook` (`.bmesh`/`.bmodel`,
  plus `.bSK`/`.bANIM` sway clip) under `foliage/{meshes,models,skeletons,animations}`.
- [done] Automatic Asset Browser and Folder Tree refresh after bake through extension point v19 `refresh_asset_browser` (older hosts fall back to the manual-refresh hint).

### Phase 9 — Prefabs, layers, sockets, build [landed]

- [done] Prefab file format, sparse overrides, nested prefabs and unpack-to-entities;
  unpack preserves `Asset_ID` + source.
- [done] Prefab instance placement UI (Level Tools Prefabs section) and `.blevel` section 13
  instance records with stable-ID ↔ entity mappings, transform composition, Scene Hierarchy
  `Prefabs` rows, coalesced transform edits, shared gizmo transforms and add/remove/edit
  undo; headless tests cover placement, reconciliation, persistence, transform math and undo.
- [done] Prefab authoring UI (`Prefab_Author.odin` plus the Prefabs section draft): New Draft,
  Load, Save, node kind/name/parent/source fields, source picker, Add Node and Unpack Draft.
- [done] Layers, visibility and lock (`Layers.odin`/`Layers_UI.odin`): `.blevel` section
  20 records layers with visibility/lock flags and authoring-object membership; the Level
  Tools Layers section assigns/clears the selected object, Scene Hierarchy adds a `Layers`
  group, and hidden/locked objects are gated from overlays, picking, previews, hierarchy
  rows, selection and edits. Undo stores before/after layer lists; validation checks IDs
  and membership.
- [done] Socket authoring and connection rules (`Sockets.odin`/`Sockets_UI.odin`):
  `.blevel` section 19 records socket frames, rules and connections; the Level Tools
  Sockets section edits them under undo, overlays draw on line layer 4, owner world
  transforms resolve against brushes/splines/generators/prefabs and validation checks
  references and limits.
- [done] `.bprefab` Asset Browser drag/drop and toolbar placement through extension point v21
  `set_asset_drop_handler`; the host `.bmodel` Place path stays unchanged.
- [done] Level validation (`Validation.odin` + Level Tools Validation section): terrain,
  spline, generator, prefab and MapDB/asset-DB reference checks with terminal report and
  headless tests.
- [done] Sparse `.bprefab` per-node component/property overrides (`Transform`, `Name`,
  `Asset`, `Bounds`, `Light`) with `prefab_set_override_*` helpers, flatten/unpack
  application and `.bprefab` round-trip tests. Instance-local overrides now persist in
  `.blevel` section 21 (`PREFAB_OVERRIDES`), apply over source overrides, rebuild entities
  validate, and expose Transform/Name/Asset/Bounds/Light controls in the Prefabs section.
- [done] Level build pipeline (`Build.odin`/`Nav_Bake.odin` + Validation section `Build Level`): validation-gated brush mesh/model and `.bcol` collision cooking, deterministic `.bnav` nav-grid bake with brush obstacles, and deterministic `level.bbuild` manifest packaging under `levels/<level>/`; MapDB runtime chunk streaming remains the runtime path. Tests cover artifacts, manifest contents, determinism, hidden-brush filtering, validation gating and nav slope handling.
- Socket snapping landed for brush viewport drags (`level_socket_snap_adjust` and Geometry
  snap controls) and for spline point, prefab instance and PCG generator translation drags
  on the shared gizmo (`level_socket_snap_point_adjust` and Sockets section toggle/radius);
  PCG socket assembly queries remain.

### Phase 10 — Editor UX: tooltips, hotkeys, panels, viewport

Landed beyond the checklist below: Level Tools `Layers` section (section 20), standalone
`Sockets`/`PCG` panels (section 19) with tooltips, undo and Scene Hierarchy groups, the
Blender-style viewport mode/sculpt controls and the Inspector `Sculpt` tab; see sections 9, 14
and 21.6.

Tooltips [done]:

- [done] Append `set_tooltip` to `UI_Widget_Service` (append-only; service is now v22);
  BF_UI clones the text and calls `GUI.Widget_Set_Tooltip`.
- [done] `ui_tooltip` / `level_tip` wrappers; coverage across the Level panel sections,
  viewport mode/sculpt icon buttons, Scene Hierarchy (including Add/context controls),
  Inspector rows and the environment/post/terrain/splat/sculpt/geometry controls.
- [done] Disabled controls explain their mode gating; unimplemented terrain mesh methods
  keep Generate disabled with an explanatory tooltip.

Configurable hotkeys [done]:

- [done] `BF_Editor/hotkeys.odin`: one table for core and extension actions; Editor Settings
  renders one row each; specs persist in `editor.toml` `[hotkeys]`.
- [done] Built-ins cover gizmo modes, snapping, delete/duplicate, undo/redo and level
  open/new/save/save-as.
- [done] Extension point v13: `add_hotkey` / `remove_hotkey`; v14 appends
  `viewport_count` / `viewport_info` for per-viewport routing.
- [done] Blender-style `1..5` mode hotkeys registered by `BF_Editor_Level` as configurable
  bindings.
- [done] Camera movement keys are configurable `.Camera` rows rebinding BF_Input actions.

Completed (detailed in §21):

- [done] Menu accelerator labels driven by the current bindings; per-debug-view popup row
  tooltips landed through `UI_Widget_Service` v44.
- [done] Focus/frame, camera-view, gizmo-space/pivot, terrain-brush and Escape-cancel hotkeys;
  broader punctuation/numpad/F13–F24 key parser. Terrain-grid toggle and configurable
  debug-view next/previous/off hotkeys landed.
- [done] Remaining terrain/splat panel controls (decals, prefab authoring draft UI).
- [done] Geometry viewport picking, direct drag and grid/vertex snapping controls.
- [done] Geometry viewport picking, direct drag, grid/vertex/socket snapping, non-planar
  vertex hull solves, edge translation and vertex/edge-midpoint handle editing.
- [x] Edge split/bridge (midpoint perpendicular split and coplanar two-edge bridge cut,
  Geometry Edge B selector, grouped replace undo and diagnostics).
- [x] Inspector light editing (builtin `light` component schema plus MapDB legacy-component
  bridge; add/set/get/remove and streaming covered by tests).
- [x] Inspector material/render-model replacement editing (`render_model` schema and MapDB
  bridge gain a material override slot; Inspector pickers replace the model or material
  through the authored undo path).
- [x] Inspector parenting field, Euler rotation mode, transform reset and copy/paste with
  a `Transform (Local)` indicator.
- [x] GLTF-light and invisible-object viewport icons plus a terrain-centre icon.
- [x] Split-viewport ABI, editor pane layout and renderer multi-view passes (Single/
  Vertical/Horizontal/Quad, per-pane cameras/debug views, splitters, focused-pane picking
  and extension `viewport_count`/`viewport_info`), plus v28 per-pane extension hooks
  (`viewport_view_proj`, pane-aware pick/press/gizmo callbacks, per-pane icon provider)
  and spline/generator authoring glyphs.

## 19. Acceptance criteria

- A level opens as `.bmap` + editor-only `.blevel` and all authoring data round-trips
  (terrain, splat, brushes, splines, PCG generators, prefab instances, sockets and
  layers).
- `.blevel` is never loaded by the runtime game build.
- Terrain (including regions/deformation/post), splat, brushes, splines and PCG generator
  records (with assets and committed entity mappings) survive save/reload.
- MapDB entities carry `Asset_ID` plus persistent source; prefab unpack preserves it and
  PCG commit fills the same descriptor fields.
- Editor undo covers level authoring edits or clearly documents what it does not cover.
- Full brush/CSG tooling supports primitives, vertex/edge/face edits, clipping and boolean
  CSG with diagnostics, using both editable polygons/vertices and derived planes.
- Authored terrain decals persist in `.blevel`, replay after a load or terrain rebuild, and
  stamp/clear/track drags are undoable.
- Splines are editable, persisted and samplable inside the level extension (PCG calls the
  sampling API directly).
- Spline branch links persist with stable IDs, weld connected points across world/local
  splines, propagate connected edits, remap/prune on spline topology changes, draw junction
  markers and validate references and endpoint gaps.
- PCG generators persist, appear in the level hierarchy, preview without mutating committed
  output, and commit with stable IDs, a stable-ID ↔ entity mapping, undoable entity
  create/remove records and persisted manual override records; one `Editor_Job` runs per
  generator. Baked `.Bake_Assets` output writes cooked `.bmesh`/`.bmodel` files through the
  shared cook API within a bounded point budget.
- `BF_Foliage` extends the editor without touching the level document, the asset DB or
  PCG; species are tool-local and generated assets are its only external output.
- Prefab instances persist in `.blevel` with source, placement transform and stable-ID ↔
  entity mappings; placement, deletion and transform edits are undoable and recycled entity
  indices are never removed.
- Foliage can generate and save both static and skeletal output through the shared cook API.
- Level validation reports missing/stale asset references, missing graph files, invalid terrain
  dimensions/heights, degenerate spline segments, missing generator inputs, unsupported output
  policies and stale committed/prefab mappings without requiring a build pipeline.
- `.bprefab` tiles can be placed from the Asset Browser at the cursor or origin through
  the extension drop handler under undo.
- Socket records persist with owner frames and connection rules, validate references and
  limits, draw on overlay line layer 4 and expose connection compatibility checks.
- Layers persist visibility/lock flags and object membership; hidden/locked authoring
  objects are filtered from overlays, picking, previews, hierarchy rows and selection
  without changing MapDB entity rendering.
- Preview meshes use non-debug layered preview slots, not the terrain triangle slot.
- `Build Level` validates first, cooks visible/layer-visible brushes to mesh/model and `.bcol` collision hulls, bakes a deterministic `.bnav` nav grid, and writes a deterministic `level.bbuild` manifest under `levels/<level>/`; validation errors abort the build and hidden brushes are skipped.
- No plan assumes missing modules, missing widgets or missing scheduler capabilities.

## 20. Decisions locked and remaining

Locked:

1. `.blevel` is the editor-only authoring sidecar; `.bmap` remains the runtime document.
2. The Level Authoring Service ABI lives in `Core` and is registered by `BF_Editor_Level`.
3. Species are tool-local to `BF_Foliage`; they do not enter the level, asset DB or PCG.
4. The main viewport becomes a map-free foliage preview while the tool is active.
5. Full brush/CSG geometry tooling is in scope, with both polygon/vertex editing and
   face/plane editing.
6. Prefabs are editor-only `.bprefab` subtrees with sparse overrides, nesting and
   unpack-to-entities; `.bmodel` remains a flat cooked render model.
7. PCG stays in the `BF_Editor_Level` package; there is no PCG subpackage for v1.
8. Generator identity and committed entity mappings live in `.blevel`; no MapDB anchor
   entities for authoring objects.
9. Preview geometry uses non-debug layered preview meshes.
10. Foliage targets static and skeletal output in v1.
11. The shared cook library stays in `Engine/src/Tools/asset_cook`; it is not moved to
    `Shared/Asset_Cook`.
12. Viewport icons stay on the CalcUI overlay: the 128-icon, 4-pane slot cap bounds
    cost, so a GPU billboard pass is not planned.

Remaining (excluded from the current non-PCG/non-foliage scope):

1. Bulk instance source for committed PCG/foliage output (the renderer's indirect
   instanced path exists but is ECS/chunk-driven).
2. PCG completion — `parallel_for` point batching and per-point asset preview
   thumbnails (asset baking landed).
3. Foliage polish — additional authoring controls tracked in
   `Plans/foliage-generator-plan.md`.
4. Socket completion — PCG assembly consumption of authored sockets remains; viewport
   and gizmo snapping landed for brush, spline, prefab and generator drags.

## 21. Editor UX remaining work

Priority order: P0 tooltip coverage and misleading-label pass landed; P1 terrain
authoring (light editing, decals and prefab authoring landed); P2 geometry/splat
authoring; P3 hotkeys and viewport controls.

### 21.1 Tooltips still to add [P0 landed]

- [done] Viewport overlay: projection combo, the View/debug-view button (now shows the active
  view name and updates when the debug view changes externally), the Transform combo, the
  Snap combo (sets the translate step; Ctrl snaps and rotation/scale intervals live in
  Editor Settings > Viewport), the gizmo space/pivot row, and Culling Bounds Freeze.
- [done] Menu items (Project, Edit, Asset, Tools), Tools visibility checkboxes, Play (no
  rebuild), Reset Layout, and Asset Browser filter/Place/Refresh controls.
- [done] Corrected misleading labels: the `.bmat` button now says `Pick Terrain Base Colour...`
  and states only the first material base colour is used; the bound graph label says
  `Material graph`; the decal button says `Place Footprint Decal` so `Stamp` names only the
  sculpt tool.
- Newly added controls keep the same ABI path (`set_tooltip`, cloned text).
- [done] Per-debug-view popup row tooltips: CalcUI popup rows accept tooltips and
  the split-button menu mirrors the hovered row's description into the tooltip
  target; the debug-view picker wires a description for every row through
  `split_button_set_item_tooltip` (`UI_Widget_Service` v44).

### 21.2 Hotkeys still to add or fix [mostly landed]

- [done] Focus/frame selection (`F`) and frame-all (`Home`).
- [done] Camera-view shortcuts (numpad perspective/Top/Front/Side); debug-view
  next/previous/off are configurable editor hotkeys (F1/F2/F3 defaults).
- [done] Gizmo space World/Local toggle (`Ctrl+G`) and translation pivot toggle (`Period`).
- [done] Terrain brush cycling (`B` / `Shift+B`) and radius/strength (`[` / `]`,
  `Shift+[` / `Shift+]`).
- [done] Escape cancels entity body/gizmo drags, terrain and splat strokes, brush/spline/PCG
  gizmo drags and viewport brush/handle drags through extension point v18
  `set_cancel_handler`.
- [done] Edit menu accelerator labels follow the current bindings and relayout on change.
- [done] Parser supports punctuation, numpad keys and F13–F24.
- [done] Terrain-grid toggle is a configurable level hotkey (Backquote default).

### 21.3 Level Tools panel — terrain authoring [panel landed]

- [done] Panel split: `Sockets` and `PCG` are standalone dock tools built on the shared
  column/scroll helper, while Level Tools keeps environment/post/terrain/splat/geometry/
  splines/prefabs/layers/validation. Sculpt controls live in the Inspector `Sculpt` tab
  (opened automatically when Sculpt mode starts) and the Sculpt tool column sits on the
  viewport left edge.
- [done] Sculpt brushes: 15 Blender-style tools (`DrawSharp`, `Clay`, `ClayStrips`,
  `Layer`, `Inflate`, `Crease`, `Scrape`, `Fill`, `Pinch` added) with deterministic
  kernels, icon buttons, tooltips, `B` / `Shift+B` cycling and compact Inspector rows.

- [done] Terrain lifecycle: New Blank Terrain, undoable Clear Deformation and
  Delete Terrain (removes the active region / clears the last). Source reload
  stays on Regenerate Terrain; there is no separate source-path field.
- [done] Region management: active-region selector, authored region names
  persisted in `.blevel` section 14 (`REGION_META`), duplicate with deep copy of
  heightfield/deformation/splat/look and resize that resamples base/delta layers
  and the splat map around the world centre.
- [done] Sculpt noise (amplitude, frequency, octaves, seed), Squash rim (offset,
  width, gain), depth cap (`max_depth`) and per-layer surface rules (softness,
  max depth) through `level_terrain_set_surface_rule`; all reach
  `Terrain_Brush_Command` and round-trip through the terrain extra section.
- [done] Decal authoring: `Terrain_Decal.odin` records decals in the document, persists
  them in `.blevel` section 16 (`DECALS`) plus additive section 25 (`DECAL_EXTRAS`:
  region ID, rotation and texture source) and replays them into per-region renderer
  layers after load, undo or terrain rebuild. A textured mark resolves its bindless
  texture source and samples albedo plus the normal/depth perturbation. The Sculpting
  section exposes radius, depth, strength, shoulder, rotation and texture controls,
  `Place Footprint Decal`, undoable Clear and a `Track Drag` mode that stamps connected
  tracks under one grouped undo command; Escape cancels an active stroke. The renderer
  ABI appends `terrain_decal_stamp_shaped`, per-region `terrain_decals_configure_at` /
  `terrain_decal_stamp_shaped_at`, textured `terrain_decal_stamp_textured_at` and
  `terrain_decals_clear_at`.
- [done] Splat resolution (`level_splat_set_resolution`) and `Invert Layer`;
  add/delete/rename/erase/fill/reset layer already exist.
- [done] Bind/unbind an existing material graph in the Terrain section
  (file picker loads and applies it); the box still shows the bound path.
- [done] Brush wireframe/solid preview toggles, a dedicated terrain grid toggle,
  and physics collider status/toggle.
- [done] Prefab authoring UI: the Level Tools Prefabs section hosts a draft with New Draft,
  Load, Save, node kind/name/parent/source fields, a source picker and Add Node, backed by
  `Prefab_Author.odin`; Unpack Draft unpacks the draft into MapDB entities. Instance
  placement, transform editing and deletion remain in the same section; instance-local
  Transform/Name/Asset/Bounds/Light override fields and Clear Node Overrides live there too.
- [done] `.bprefab` tiles are listed in the Asset Browser and place instances at the
  viewport cursor on drag/drop or at the origin from the toolbar Place button through
  extension point v21 `set_asset_drop_handler` (undoable).
- [done] Level Tools `Layers` section and standalone `Sockets` panel: layer add/remove,
  name, visibility, lock and Assign Selected/Clear Assignment; socket add/delete, owner
  binding, frame and rule fields, tags and connection editing, all with tooltips and undo.
  `PCG` is also a standalone dock tool; both panels use the shared scroll/column helper.

### 21.4 Geometry section

- [done] Brush multi-select, shared gizmo translate/rotate/scale about the selection
  centroid, grouped transform undo, and multi-brush delete undo (Scene Hierarchy Shift add
  / Ctrl toggle).
- [done] Numeric brush position, quaternion rotation, size and primitive parameter fields
  for the single selected brush, coalesced into one undo command per focus session.
- [done] Cylinder sides and stair step count inputs used by Add Brush.
- [done] Brush texture/material assignment through the persisted `texture` field.
- [done] Duplicate brush(es) with fresh stable IDs, byte-for-byte geometry/material copy,
  selection of the copies and grouped add-many undo.
- [done] Clip and Subtract: the Geometry section clips selected brushes by a world
  axis/offset plane (keep negative, positive or both) and subtracts the other selected
  brushes from the first-selected target into convex fragments (cutters stay untouched),
  replacing the target under one undo command; Stairs are reported unsupported.
- [done] Convex brush creation: `.Convex` is in `LEVEL_BRUSH_TYPES` and Add Brush creates
  a default pyramid convex plane set.
- [done] Brush visibility: `LEVEL_BRUSH.hidden` is toggled for selected brushes with undo,
  persisted in `.blevel` section 9 (`BRUSH_FLAGS`) and skipped by wire/solid previews;
  Convex brushes hide the unused size field.
- [done] CSG union and intersect: Union combines selected convex brushes into the
  first-selected brush plus outside fragments of the others; Intersect produces one
  convex brush or reports disjoint/unsupported diagnostics; both are grouped undo
  replacements. Stairs is reported unsupported.
- [done] Persisted face/vertex records: `LEVEL_BRUSH_FACE` stores stable face IDs,
  local-space loops, materials and planar UV data in `.blevel` section 15
  (`BRUSH_FACES`); records resync on geometry edits and survive clip/subtract/CSG.
- [done] Per-face material/UV editing: the Geometry section selects a face through a
  stable-ID combo and edits material, planar UV axes/scale/offset/rotation and flags
  for the single selected brush, coalesced into one undo command per focus session.
- [done] Hollow Brush: replaces each selected convex brush with plane-inset convex
  wall pieces under grouped replace undo, preserving outer face metadata and reporting
  Stairs as unsupported.
- [done] Vertex/edge/face editing and mesh/collision output: Extrude Face / Inset Face move
  the selected face plane, the vertex selector moves a local vertex (plane-only solve first,
  convex hull fallback for non-planar faces), Edge Bevel cuts a selected edge into a new
  face, and Bake Brush Mesh writes `.bmesh`/`.bmodel` plus convex `.bcol` hulls under the
  asset root. Edits undo as grouped brush states and Stairs is reported unsupported for
  direct convex edits (it still tessellates and exports convex collider per step box).
- [done] Viewport brush authoring: Geometry mode ray-picks brushes (Shift add, Ctrl toggle),
  drags selected brushes in the camera plane with one grouped undo command, snaps to a
  configurable grid, to visible brush vertices within a radius or to visible socket world
  positions with a separate socket radius, and draws vertex and
  edge-midpoint handles on the single selected brush for pick-and-drag vertex moves or
  edge translation (Escape cancels, one grouped undo command per drag). Split Edge cuts
  the brush through the selected edge midpoint perpendicular to the edge; Bridge Edges
  cuts along the plane through Edge and Edge B (coplanar, non-adjacent); both replace the
  brush with two convex pieces under grouped undo.
- [done] Mirror and Array authoring: the Geometry section exposes world-axis/offset mirror
  and axis/spacing/count array controls that create fresh-ID copies under grouped add undo
  (`Brush_Ops.odin`).

### 21.5 Inspector [done]

- [done] Extension tab host: `Editor_Extension_Point.add_tool_tab` (v25) and
  `select_tool_tab` (v26); the level extension registers the `Sculpt` tab with compact
  slider/field rows and opens it when Sculpt mode activates. Inspector Model/Material
  resource slots follow the Transform section collapse layout.

- [done] Light editing (kind, colour, intensity, range, inner/outer cone, cast shadow)
  through a builtin `light` component schema and MapDB legacy-component bridge
  (`add/set/get/remove_component`, `component_count/at`, streaming skip). Schema-driven
  Inspector sections provide the controls and undo; headless tests cover round-trip,
  update, remove and `.bmap` persistence.
- [done] Material and render-model replacement: the `render_model` schema/MapDB bridge
  exposes a material override slot, and Inspector pickers replace the `.bmodel` or `.bmat`
  through the authored undo path.
- [done] Parenting field: the Inspector shows the parent entity name, reparents when an
  exact entity name is typed and unparents on an empty field with undo. Scene Hierarchy
  entity rows also drag-reparent onto another entity row under one host undo command
  (`tree_item_at_point` hit query, Escape cancel, self/cycle/no-op rejection).
- [done] Multi-selection: shows `Name (N selected)` and Inspector position/rotation/scale
  edits apply to the whole selection under one coalesced undo command; parenting, name
  and schema sections still read the primary.
- [done] Euler-degree rotation display/toggle alongside the quaternion XYZW fields.
- [done] Transform conveniences: reset/zero, copy/paste and a `Transform (Local)` field
  indicator.
- [done] Units, ranges and the meaning of zero for transform/LOD fields: transform row
  labels carry inline units (`Position (m)`, `Rotation (quat XYZW)` / `Rotation (deg)`,
  `Scale (x)`) and LOD threshold labels include metres; tooltips cover ranges and zero.
- [done] Visibility / enabled / static flags: `Map_DB_Service_ABI.set_entity_flags`
  (visible/active/static backed by `Spatial_State` and `Render_Model` flags) and
  `Map_DB_Entity_Info.flags`; the Inspector shows Visible/Enabled/Static checkboxes under
  undo, the streamer syncs flag edits and the renderer extraction skips hidden/inactive
  entities (lights included).

### 21.6 Viewport controls/widgets

- [done] Blender-style viewport controls: top-left mode icon bar (Select/Terrain/Sculpt/
  Splat/Geometry) and left-edge Sculpt tool column rendered as generated pixel-icon
  buttons in a viewport-clamped overlay; active/disabled states, tooltips, pointer
  occlusion for terrain picking/brush drags and hotkey/mode sync. The old Mode combo is
  replaced by the icon bar.
- [done] Show the active debug-view name on the View button, mirror external debug-view
  changes back into the label, and tooltip the overlay controls (projection, View,
  transform, snap, Culling Bounds freeze). Per-debug-view popup row tooltips landed through
  `UI_Widget_Service` v44.
- [done] Gizmo space World/Local toggle in the overlay second row (and `Ctrl+G`).
- [done] Translation pivot choice (bounds centre or object origin) in the overlay and
  `Period` toggle. Rotation/scale still pivot at the entity origin.
- [done] Rotate/scale snap intervals in Editor Settings > Viewport, persisted in
  `editor.toml` `[viewport]` (defaults 15 degrees / 0.1).
- [done] Focus/frame-selected and frame-all hotkeys and a bottom-right camera-control hint
  bar over the viewport (rebindable camera keys stay in Editor Settings > Hotkeys).
- [done] Perspective middle-mouse pan (orthographic pan remains).
- [done] Camera speed and mouse sensitivity settings in Editor Settings > Viewport,
  persisted in `editor.toml` `[viewport]`; camera movement keys stay configurable
  `.Camera` hotkey rows and wheel zoom is landed.
- [done] Select-all (`Ctrl+A`), marquee/box select on an empty-viewport drag (Shift add /
  Ctrl toggle), overlap-click cycling through `pick_ray_all`, isolate/hide (`H` /
  `Shift+H` / `Alt+H` with grouped undo) and a right-click viewport context menu
  (Delete, Duplicate, Hide Selected, Hide Unselected, Reveal All).
- [done] Entity hierarchy multi-select: Shift-add / Ctrl-toggle through extension point v23
  (`select_entity_mods`, `selected_entities`), shared host selection/gizmo/undo and `* `
  row markers for non-primary selected entities.
- [done] Multi-selection rotate/scale across all selected objects around the selection
  bounds centre under one grouped undo command.
- [done] Gizmo size control in Editor Settings > Viewport, persisted in `editor.toml`
  `[viewport]` as `gizmo_size` (0.25..4, default 1) and applied through
  `UI_Gizmo3D_State.size` to the CalcUI axis/ring pixel sizes.
- [done] Entity hierarchy multi-select landed with extension point v23.

### 21.7 Scene object icons (viewport and hierarchy) [landed]

- [done] `BF_Editor/icons.odin` projects MapDB objects into screen-space billboards
  over the viewport cell: lights (`L`), prefab instances (`P`), the terrain node (`T`)
  and other root nodes with no render model and no children (`A`, the spline/generator
  slot). Terrain is currently identified by the node name `Terrain` and the list is capped
  at 128 entries. The list rebuilds on `engine_mapdb_revision`; positions are re-projected
  every frame so a moving light keeps its icon. Icons hide behind the camera, outside
  the cell, while a graph tab covers the viewport and before a camera exists.
- [done] The Scene Hierarchy tags the same rows (`[L]`, `[P]`, `[T]`, `[A]`) in
  `BF_Editor_Level/Hierarchy.odin`, so both surfaces use one vocabulary.
- [done] Verified the GLTF import path: `BF_MapDB/Import.odin` emits `has_light`
  `Map_DB_Entity_Desc` entities for `KHR_lights_punctual` nodes in both the separate
  and merged-geometry paths, so imported lights already reach the hierarchy.
- [done] No terrain triangle slot is reused; icons are CalcUI rects/labels above the
  scene and below the gizmo and viewport controls.
- [done] Hover and selection highlight states, distance-scaled billboards, stored screen
  hit rectangles and click selection (Shift add / Ctrl toggle) that claims the viewport
  press before scene picking; icon selection routes through the object root.
- [done] Per-icon hover tooltips show the object kind and entity name; they update when
  the icon kind or entity name changes.
- [done] Occlusion fading: icons fade (`EDITOR_ICON_OCCLUDED_ALPHA` 0.28) when the
  camera-to-icon segment dips below the active terrain heightfield, sampled through
  the Core Level Authoring Service with a bounded 16-sample test. Mesh/geometry
  occluders still wait on a renderer depth query.
- [done] Spline/generator-specific glyphs: the v28 icon provider in
  `BF_Editor_Level/Viewport_Icons.odin` emits `S` spline and `G` generator icons with
  layer visibility, selection state, world anchors and click selection through the
  shared authoring selection. Host and extension icons project per pane with that
  pane's camera and rect.
- [x] Evaluated: keep the CalcUI overlay. The 128-icon, 4-pane slot cap bounds cost,
  so a layered renderer billboard pass is not planned.

### 21.8 Split viewports (Blender-style) [landed]

- [done] Core extension point v14 appends `viewport_count` and `viewport_info`, with
  `Editor_Viewport_Info { rect, visible, focused, projection }`. The host answers every
  published pane's rect, focus and projection; `viewport_rect` / `viewport_pointer` still
  follow the focused pane for single-object tools.
- [done] `BF_Editor` publishes per-pane info from the split layout. Extensions that do
  not need per-pane routing keep using the focused pane.
- [done] BF_GPU multi-view rendering: `Renderer_Service_ABI.set_view_panes` (append-only)
  accepts up to four `{rect, camera, debug_view}` panes. `BF_GPU/View_Panes.odin` appends
  synthetic pane cameras to the GPU camera pool past the real camera entity ids, renders
  each pane at the shared maximum pane extent through the existing post-chain target set,
  and `Vk_Frame` records cull/compaction/shadow/geometry/post per pane. Pane begin/end
  patch the shared frame-context GPU buffer and clip rect, restore the base context after
  the last pane, and split frames disable HZB occlusion because its temporal validity is
  computed against one camera.
- [done] Editor-side layout: `BF_Editor/view_panes.odin` implements Single/Vertical/
  Horizontal/Quad panes with per-pane camera pose/projection/ortho height, debug view,
  gizmo mode/space/pivot, draggable ratio-clamped splitters, Reset Layout, context-menu
  Split Vertical/Split Horizontal/Close Pane, and focus follows the last viewport press.
  The camera frame/reset functions replicate the framed camera across panes.
- [done] Pointer/ray routing: `editor_viewport_ray`, picking, body drag, marquee,
  camera pan, gizmo projection and scene clipping read the focused or pointer pane
  instead of `dock_viewport`.
- [done] Per-viewport extension hooks: Core v28 appends `viewport_view_proj` and
  pane-aware pick/press/gizmo callbacks (`set_pick_provider_pane`,
  `set_viewport_press_handler_pane`, `set_gizmo_object_pane`) plus `set_icon_provider`
  with a pane argument and click routing; selection, gizmo and undo stay shared across
  panes. `BF_Editor` resolves the pointer/focused pane for picking, press handling, gizmo
  callbacks and icon hits, and projects host and extension icons into every pane with
  that pane's camera and rect. `BF_Editor_Level` uses pane rects and pane
  view-projection for terrain picks, brush drags, handle projection and icon world
  anchors instead of the focused ECS camera.
