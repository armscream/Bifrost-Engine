# Bifrost Foliage Generator — Repository-Aligned Plan

**Project:** Bifrost Engine
**Primary language:** Odin
**Owner:** new `Engine/src/Extensions/BF_Foliage` extension
**Consumes:** `BF_Editor`, `BF_UI`/CalcUI, `BF_GPU`, BF_DAG external jobs
**Status:** current as of 2026-12-16. v1 scope is complete: Phases 0–10 are landed,
including the dedicated foliage editor viewport, docked multi-panel workspace, split
trunk/branch output, variant comparison with parameter locks, `.bspecies` schema v3
migration, cancellable background generation/bake jobs, output provenance/runtime
validation, PCG handoff documentation, visual regression goldens and the foliage socket
catalog with socket-driven modular attachment and procedural fallback. No implementation
phases remain open.
**Revised (2026-12-16):** SpeedTree Modeler-style UX: a dedicated foliage editor viewport mode (close-up framing, ground plane, restores the previous level view on exit) and a toggle for separate trunk/branch meshes that variations can reuse.
**Revised (2026-12-17):** `Foliage Inspector` is now a tab of the built-in Inspector (`add_tool_tab`, extension API v25) instead of a standalone right-hand tool; exiting the dedicated preview invalidates the renderer extraction cache so the level view reloads. `.bspecies` schema v4 adds SpeedTree-style curves/values/variance/droopiness controls (8-point `Foliage_Curve` profiles, branch gravity/twist/up-bias/radius ratios/pruning, leaf width/card aspect/tilt/jitter) with neutral defaults that preserve existing silhouettes. Skeletal tree rigs carry per-joint constraints in additive `.bSK` section 9 (`BSK_SECTION_CONSTRAINTS`).
**Landed (2026-12-17):** remaining §6 growth controls in `BF_Foliage`.
- `.bspecies` schema v5 appends branch split probability, minimum separation between
  same-depth branch bases, segment collision-avoidance steering and light-seeking upward
  bias to the branch section, plus a terminal leaf density multiplier to the foliage
  section. v1–v4 presets migrate with neutral defaults that keep existing silhouettes and
  generated output bit-identical.
- `Foliage_Segment` carries `split`, `pruned` and `dead` flags; the generator marks
  attachment segments as split when child branches spawn.
- The Foliage Inspector exposes sliders for the new controls, variant comparison derives
  independent streams and lock bits for them (`Branch_Split`, `Branch_Separation`,
  `Branch_Collision`, `Branch_Light`, `Leaf_Terminal_Density`), provenance hashes cover
  them and validation warns on clampable out-of-range values.
- Headless tests cover v5 roundtrip, v4 migration, split/suppression, minimum separation,
  collision steering, light bias, terminal density, split flags, variant locks and range
  warnings.
**Landed (2026-12-16):** foliage socket catalog, socket-driven modular attachment with procedural fallback, and baked `.bmodel` socket nodes in `BF_Foliage`.
- `Sockets.odin` derives a deterministic foliage-facing socket catalog from the skeleton and leaf anchors: `trunk_top`, `branch_base`, `branch_tip`, `root_tip` and `leaf_cluster`, with stable `<kind>_<owner id>` names, stable IDs and local +Y growth frames. `Foliage_Generation.sockets` exposes the catalog (capped at 1024), and the preview can draw socket axes via the `Show socket frames` toggle.
- `Foliage_Modular` (`.bspecies` additive section 14, schema v3, with v1/v2 migration defaults) binds asset-root-relative `.bmodel` assets to a socket kind and optional exact socket name. `Modular.odin` decodes each model's cooked `.bmesh` slots and instances them at matching sockets, skinned through the socket's owner segment. Leaf cluster assets can replace procedural leaves while branch/trunk/root attachments are additive; a missing or malformed asset is counted as `stats.modular_fallback` and leaves procedural geometry in place, so species validation and bakes never fail from a missing modular asset. The Output panel exposes leaf, branch-tip and trunk-top asset fields plus the leaf replacement toggle, and the resolved-parameter provenance hash includes modular bindings.
- Combined and split bakes write the socket catalog as named `.bmodel` nodes through `Cook_Model_Node` (trunk/branch parts get their matching socket subset), so runtime named-socket attachment can resolve foliage sockets on the baked model. `foliage_verify_bake_outputs` validates node names, uniqueness, parents and transforms against `Foliage_Bake_Result.socket_count`.
- Headless tests cover socket catalog determinism/frames, modular roundtrip and v2→v3 migration, modular asset attachment/replacement/fallback/skinning, sparse UI binding updates, and combined/split `.bmodel` socket nodes.
**Landed (2026-12-16):** asset provenance, runtime validation, PCG handoff docs and visual regression tests in `BF_Foliage`.
- `.bmodel` gains additive section 8 `PROVENANCE` (`BMODEL_Provenance`, format minor version 4) storing tool/tool version, output part, generator/schema versions, seed, source species id and resolved-parameter hash. The cook API adds `Cook_Model_Provenance` to `cook_write_bmodel`/`cook_write_bmodel_groups`, and format helpers `bmodel_provenance`/`bmodel_provenance_tool`/`bmodel_provenance_tool_version`/`bmodel_provenance_part` read it. Combined and split foliage bakes populate it from `foliage_species_parameters_hash`.
- `Verify.odin` adds `foliage_verify_bake_outputs`, checking provenance, format versions, `.bmesh`/`.bmat`/`.bSK`/`.bANIM` dependency references, skeleton-id and clip agreement, and skeletal runtime limits (255 packed 8-bit joints, skin index bounds). Species validation rejects out-of-range skeletal bone limits and warns on clampable clip/sway settings.
- `README.md` documents the PCG handoff (baked model referenced by `Asset_ID` + source, never a species preset).
- Headless silhouette-rasterizer goldens cover default profiles, full/cards/hybrid representations and the LOD chain; a preview overlay buffer golden covers the published foliage mesh and skeleton line layers. Headless tests also cover provenance roundtrip/absence, bake verification, stale-species rejection, parameter hashing and clamped skeletal runtime output.
**Landed (2026-12-16):** docked foliage panel workspace in `BF_Foliage`.
- The monolithic panel is split into four dockable editor tools registered from one
data-driven panel table: `Foliage Generator` (species library, names/seed, profile;
`.Top`), `Foliage Inspector` (variants/locks and generation parameters; `.Right`),
`Foliage Output` (output/leaf representation, viewport/skeleton controls, preview
LOD, split/reuse, LOD/animation settings, bake/cancel; `.Bottom`), and
`Foliage Diagnostics` (generation status and validation diagnostics; `.Bottom`).
- All panels share the existing `FOLIAGE_EDITOR` state and widget bindings and are
built from a single initialization path; the dedicated viewport mode is active when
any foliage panel is visible and exits when all of them are hidden. Headless test
guards distinct panel kinds, keys, titles, build callbacks and minimum widths.
**Landed (2026-12-16):** cancellable background generation/bake jobs and generation
metrics in `BF_Foliage`.
- `Job.odin` adds a `BF_Foliage.JobStep` system (Update stage, editor domain) and two
  persistent `Editor_Job` handles gated by the job external node while `BF_Foliage.Step`
  stays responsive for UI sync and preview publish. Preview requests and bakes run
  against heap-owned species snapshots; a newer preview cancels the running job, keeps
  only the latest pending snapshot, and stale or cancelled results are discarded when
  the job is consumed. Without a scheduler the same job path runs synchronously so
  headless hosts still work. `foliage_bake_finish` installs the baked result on the
  main thread, applies the LOD profile from the baked species snapshot, and refreshes
  the Asset Browser. The panel adds Cancel Bake and a `generating...` status while a
  preview request is in flight.
- `foliage_generate`/`foliage_generate_part` and the cook entry points accept an
  optional atomic cancel flag; skeleton, branch/leaf, LOD geometry, split part and cook
  phases check it and unwind cleanly with `Foliage_Generation.cancelled`. Cancelled or
  failed jobs leave the editor usable and never publish partial geometry.
- `Foliage_Generation_Stats` records `generation_ns` and `memory_bytes`; the panel status
  shows generation time and memory, and the headless benchmark test guards a generous
  default-tree generation budget while asserting LOD memory accounting and behaviour.
  Headless tests cover pre-cancelled generation, job snapshot generate/cancel, bake
  context execution and stats/memory accounting.
**Landed (2026-12-16):** seed/variant comparison, parameter locks and `.bspecies` schema v2
migration in `BF_Foliage`.
- `Foliage_Variation` (`count`, `spread`, per-parameter lock bit set) is stored in `.bspecies`
  as additive section 13. Species schema is now 2; `foliage_species_migrate` upgrades schema
  v1 presets with default variation settings on load while newer schema versions still fail
  cleanly.
- `foliage_variant_species` resolves deterministic variants from the base preset. Each
  parameter draws from its own stream keyed by base seed, generator version, variant index
  and parameter id, so locking one parameter does not reshuffle another. Locked parameters
  stay verbatim, `Fixed` seed policy keeps the base seed and `Vary` derives a per-index seed;
  index 0 is the base. `foliage_species_adopt_variant_parameters` commits a variant while
  preserving the preset identity, output policy and variation settings.
- The panel exposes variant count, variation spread, seed policy, Compare/Previous/Next/
  Apply/Exit, variant status and a lock checkbox per parameter. Preview, skeleton overlay
  and bake follow the previewed variant. Headless tests cover variant determinism, lock
  isolation, seed policy, parameter adoption, roundtrip and v1 schema migration.
**Landed (2026-12-16):** reduced skeletal LODs and LOD transition distances in `BF_Foliage`.
- The skeletal rig builds a per-LOD joint remap: branches above the LOD depth limit and
  roots past LOD1 remap to their nearest retained ancestor joint, so higher LODs skin to
  fewer bones while still indexing the shared species skeleton. Split part bakes use the
  same per-LOD remap.
- LOD transition distances are validated (finite, non-negative, strictly increasing across
  the active LOD count) and exposed as LOD 1–3 start sliders. After a bake,
  `foliage_lod_populate_profile` maps the start distances to the renderer's per-model
  `Asset_LOD_Settings.lod_distance` max-distance table (with `ASSET_LOD_AUTO`) and applies
  it through `set_asset_lod` for the written model(s), skipping reused split parts.
  Headless tests cover distance validation/table mapping and reduced LOD bone usage parsed
  from the cooked `.bmesh` skin ranges.
**Landed (2026-12-16):** dedicated foliage editor viewport mode and split trunk/branch
output in `BF_Foliage`.
- Viewport mode saves the prior preview state and level camera pose through the new
  `Editor_Extension_Point.get_camera_pose` (host API v22), enters map-free preview, draws
  the species on a ground plane in foliage mesh layer 3, frames it close up with
  `frame_bounds` (plus a Reframe Camera action), and restores the saved camera and preview
  state when the tool/viewport deactivates.
- `Foliage_Parts` (`separate_trunk_branches`, `trunk_reuse`, `branch_reuse`) is stored in
  `.bspecies` as additive section 12. `foliage_generate_part` filters the shared skeleton
  into trunk/roots and branch/leaf geometry, and trunk/roots vs branches use independent
  seed streams. `foliage_cook_bake_split` writes separate `<stem>_trunk` and `<stem>_branch`
  `.bmesh`/`.bmodel` assets; a non-empty reuse reference skips cooking that part and
  regenerates only the other part. The output panel exposes the split toggle and reuse
  slots. Headless tests cover split geometry, seed independence, split bake and reuse.
**Landed (2026-12-15):** `Engine/src/Extensions/BF_Foliage` scaffolded with species presets
and `.bspecies` serialization, deterministic skeleton/geometry/LOD generation, static and
skeletal cook output, map-free layer-3 preview, generator panel and headless tests; wired
into project config, test runner and headless skip.
**Landed (2026-12-14):** the shared prerequisites are in place: the public glTF-independent
cook API in `Engine/src/Tools/asset_cook` (`cook_write_bmesh`/`bmodel`/`bsk`/`banim`,
`Cook_Submesh`/`Cook_Model_Node`, quantization/optimization/LOD/meshlets), the shared
container writer in `Shared/Asset_Formats/container.odin`, map-free preview mode
(`set_preview_mode` / `preview_mode`), non-debug layered preview meshes (0–7), `Asset_ID`
plus source on MapDB entities (`ENTITY_ASSETS`), the `Core/editor_job.odin` external-node
job helper, and runtime named-socket attachment/resolution.
**Landed (2026-12-07):** none; only the shared Phase 0–1 foundation existed.

## 1. Purpose and scope

Build one foliage authoring tool for trees, shrubs, grasses, flowers, ferns, vines, reeds
and similar vegetation. The tool authors a **species** and generates its geometry,
skeleton, LODs and output metadata.

It does **not** place vegetation in the world. Placement is PCG's job in the level
extension. It does not own terrain, splines or the level document.

There is no `BF_Vegetation` module and no plan for one. `BF_Foliage` is an editor
extension; its generator core is an internal package, not a runtime module.

## 2. Current repository reality

| Area | Current state | Consequence |
| --- | --- | --- |
| Editor extensions | `Core/editor_extension.odin` is v22: `add_tool`, dialog routing, log, viewport rect/pointer/active and per-index `viewport_count`/`viewport_info`, one external gizmo, one pick provider, entity select/add/delete/duplicate, a level-sidecar IO handler, an external undo-command bridge, `add_hotkey`/`remove_hotkey`, `set_preview_mode`/`preview_mode`, `frame_bounds`, `set_camera_pose`, `get_camera_pose`, `refresh_asset_browser`, and `focus_inspector_component`/`focus_inspector_system`. | A new foliage extension is possible. It does not need world picking or asset drag/drop; the map-free preview-mode hook and layered preview meshes it needs are landed. There is no level/asset build pipeline to register with. |
| UI | `BF_UI` facade + CalcUI. `Core.UI_Widget_Service` is v22 and wraps `make_tree`, `make_search_field`, `make_asset_grid`, `make_scroll`, `make_combo_box`, `make_slider`, `make_check_box` and `make_text_box`, plus `set_tooltip` and `tree_expanded`; `Graph.odin` reaches CalcUI through `UI_Service.get_gui` for anything unwrapped. | Use the facade first; reach CalcUI directly only for missing widgets (e.g. `Make_Virtual_List`). The private `level_*` helpers are not callable from another extension. |
| 3D preview | No panel-local 3D viewport widget. Main viewport is owned by `BF_Editor`. Map-free preview mode (`set_preview_mode`/`preview_mode`) skips every MapDB entity while cameras, lights, the post chain and overlay layers keep running. Layered line and mesh overlays (`overlay_layer_lines_set/clear`, `overlay_layer_mesh_set/clear`, 0–7) work outside `ODIN_DEBUG`; terrain uses mesh layer 0 and brushes layer 1. | Entering foliage editor mode switches the main viewport into a dedicated foliage editor viewport: map-free preview, a species on a ground plane, camera framed close via `frame_bounds`/`set_camera_pose`, and a dedicated foliage mesh layer (layer 3; PCG uses layer 2) plus a line layer for skeleton overlays. Restore the previous level view and camera on exit. Do not add a panel-local 3D widget or use the old terrain triangle slot. |
| Mesh formats | `.bmesh` reader in `Shared/Asset_Formats/bmesh.odin`. The public `Engine/src/Tools/asset_cook` package provides `cook_write_bmesh` with cooked `Cook_Submesh` inputs, quantization, optimization and LOD helpers. | Foliage writes `.bmesh` directly through `cook_write_bmesh`; no glTF document or private converter writer is needed. |
| Model format | `.bmodel` groups `.bmesh` + `.bmat` slots. `cook_write_bmodel` / `cook_write_bmodel_groups` in `Engine/src/Tools/asset_cook` take `Cook_Model_Mesh` / `Cook_Model_Node` manifests; `Cook_Model_Node` emits named nodes for runtime sockets. | Foliage can write `.bmodel` directly with named nodes; the private model-mesh input blocker is gone. |
| Skeletal formats | `.bsk` and `.banim` writers are public as `cook_write_bsk` and `cook_write_banim` in `Engine/src/Tools/asset_cook`, taking `Cook_Skeleton` / `Cook_Animation` inputs; `BF_GPU` has skinning/animation runtime support. | Skeletal output can save through the cook API; no glTF coupling. |
| Asset DB | `Core/asset_db.odin` types: Model, Mesh, Material, Texture, Shader, Skeleton, Animation, Particle, Audio, Physics_Shape, World. `Map_DB_Entity_Desc` / `Info` carry `asset_id` + `asset_source`; `.bmap` has the additive `ENTITY_ASSETS` section and prefab unpack/browser placement preserve it. | Species are tool-local and are not an asset type. Generated vegetation assets are ordinary models/meshes; manual or PCG placement references `Asset_ID` plus source. `BF_Editor` browser recognizes `.bmodel/.bmesh/.btex/.bmat/.gltf/.glb/.lua` and can refresh to pick up exported `.bmodel`. |
| Sockets | Runtime named-socket attachment/resolution landed: `Core/socket.odin` (`engine_entity_attach_to_socket` / detach / query / world transform), `Core/SDK.odin` renderer socket hooks, `BF_GPU/Socket.odin`, `.bmodel` named nodes (`Cook_Model_Node`) and `Core/tests_socket.odin`. `BF_Editor_Level` also has editor socket authoring/rules (`Sockets.odin`/`Sockets_UI.odin`) for level authoring objects. `BF_Foliage` now has its own deterministic foliage socket catalog, socket-driven modular attachment with procedural fallback, and writes the catalog as named `.bmodel` nodes for runtime attachment. | Generated `.bmodel` exposes the foliage socket nodes; modular leaf/branch/trunk attachments resolve from the asset root and fall back to procedural geometry when missing. |
| Jobs | `BF_DAG` exposes `parallel_for`, external job/sync nodes and pre-frame hooks; the shared `Core/editor_job.odin` external-node job helper has landed. | Long generation runs through an `Editor_Job` gated system; do not block UI callbacks or submit work into the frame DAG itself. |
| Wind | No wind shader or wind system found in `BF_GPU` or project shaders. | Wind is new renderer/material work; do not list it as an existing integration. |
| LOD | `meshoptimizer` is vendored and used by the public `Tools/asset_cook` optimization/LOD/meshlet helpers (`mesh_optimize.odin`, `meshlet_limits_from_settings`). | Call the cook package helpers directly; do not import converter-private code. |
| PCG | PCG lives in `BF_Editor_Level` (`PCG*.odin`): generators evaluate graphs and bake cooked model assets. | PCG distributes baked foliage assets by `Asset_ID` + persistent source. The foliage tool does not touch PCG. |

## 3. Architectural ownership

### `BF_Foliage` extension

Owns:

- Species/preset authoring UI.
- Species data model and tool-local serialization.
- Deterministic growth and branching.
- Trunk/branch/root/leaf geometry generation.
- Leaf cards/clusters and hybrid output selection.
- Static/skeletal output construction, both in v1 scope.
- LOD construction and validation.
- Dedicated foliage editor viewport mode: switches the main viewport, frames the species close up on a ground plane, and restores the previous level view and camera on exit.
- Species preview and diagnostics.
- Species preset library management.
- Save/generate actions.

Consumes:

- `BF_Editor` for panels, camera, viewport rect/pointer and preview mode.
- `BF_UI`/CalcUI for widgets.
- The shared glTF-independent cook library for generated assets.
- BF_DAG external nodes for long generation jobs, through the shared
  `Core/editor_job.odin` helper.

It does **not** consume the Level Service, the level document, splines, terrain or PCG.

### Internal vegetation code

Keep generation in an internal package/subpackage of `BF_Foliage` with no UI imports. It
owns species records, the branch skeleton, geometry builders and determinism. The
extension is only the authoring shell. This is an internal package, not a module; do not
plan a `BF_Vegetation` module.

### Extension scaffolding (required)

Add `Engine/src/Extensions/BF_Foliage` with:

- `BF_Foliage.toml` and `Mod.odin` (`IDENTITY`, `TARGETS`, `bifrost_lib_get_api` gated like
  `BF_Editor_Level`).
- Dependencies on `BF_Editor`, `BF_UI` and `BF_GPU` (for the renderer service and preview
  meshes).
- An entry in `Project/config/project.toml` under `[[extensions]]`.
- The package in `Project/rbs/test_runner.odin`.
- `BF_Foliage` in `HEADLESS_SKIP_EXTENSIONS` (or an equivalent editor-only skip).
- The submodule/`.gitmodules` entry if it is a separate repository.

### Shared cooking library (landed)

The glTF-independent cook library landed at `Engine/src/Tools/asset_cook`. It provides:

- cooked inputs (`Cook_Submesh`, `Cook_Model_Mesh`, `Cook_Model_Node`, `Cook_Skeleton`,
  `Cook_Animation`),
- `cook_write_bmesh`, `cook_write_bmodel` / `cook_write_bmodel_groups`, `cook_write_bsk`
  and `cook_write_banim`,
- quantization, mesh optimization, LOD and meshlet helpers driven by
  `Core.Asset_Pipeline_Settings`,
- named model nodes (`Cook_Model_Node`) for runtime sockets,
- the shared container envelope helpers in `Shared/Asset_Formats/container.odin` (also
  used by `.blevel` and `.bprefab`).

`Engine/src/Tools/asset_converter` imports this package for glTF import; foliage imports it
directly and never constructs a fake glTF document.

## 4. Species preset model

Species are **tool-local presets**: parameter tunings inside `BF_Foliage`. They are not
saved in `.blevel`, not an `Asset_Type`, not visible in the asset browser, and not known to
PCG.

Use a versioned tool-local file, `.bspecies`, under `assets/foliage/species/` (or a
tool-owned subdirectory the project config points at). The tool owns discovery, save and
load; nothing else reads it. Use the shared container writer.

```odin
Foliage_Species :: struct {
    id:             Core.Level_Object_ID,
    schema_version: u32,
    generator:      Foliage_Profile,
    generator_version: u32,
    seed:           u64,
    seed_policy:    Foliage_Seed_Policy,
    trunk:          Foliage_Trunk,
    roots:          Foliage_Roots,
    branches:       Foliage_Branches,
    foliage:        Foliage_Leaves,
    parts:          Foliage_Parts,
    modular:        Foliage_Modular,
    variation:      Foliage_Variation,
    materials:      []Foliage_Asset_Ref,
    output:         Foliage_Output,
    lod:            Foliage_LOD,
    animation:      Foliage_Animation,
    collision:      Foliage_Collision,
    limits:         Foliage_Limits,
}
```

Profiles:

- Tree
- Shrub/bush
- Grass/ground cover
- Flower/plant
- Fern
- Vine
- Reed
- Root/fallen-log growth
- Generic branching plant

`Foliage_Parts` carries the trunk/branch mesh split toggle and optional reuse references:

- `separate_trunk_branches = false` (default): one combined mesh for the species.
- `separate_trunk_branches = true`: the trunk (including roots) and the branches
  (including attached leaves/fronds) cook as separate reusable assets. Leaves can remain
  a separate material/submesh inside the branch asset per the foliage representation.
- `trunk_reuse` / `branch_reuse`: optional references to previously baked trunk/branch
  assets. A variation reuses the referenced part and regenerates only the other part; an
  empty reference generates that part procedurally.

Landed behavior: split baking writes `<stem>_trunk` and `<stem>_branch` `.bmesh`/`.bmodel`
assets (sharing the species skeleton/animation when skeletal). Reuse references are
ownered asset-root-relative model sources; a non-empty reference skips writing that part.
Skeletal reuse assumes the referenced asset shares the current species skeleton (validation
warns when the rig may have changed).

`Foliage_Variation` stores the variant comparison count, variation spread and per-parameter
locks. It is additive `.bspecies` section 13 (added in schema version 2; current schema is 5).
Schema v1 presets migrate to default variation settings on load.

`Foliage_Modular` stores modular asset bindings (`Foliage_Modular_Attachment`): an enabled
toggle, socket kind, optional exact socket name filter, asset-root-relative `.bmodel`
reference, leaf procedural-replacement toggle and uniform scale. It is additive section 14;
schema v1/v2 presets migrate to no modular bindings, and pre-v5 presets add neutral growth
control defaults on load.

Keep profiles as data + algorithm selection. Do not add species inheritance in v1.

### What leaves the tool

Only generated assets:

- `.bmesh` + `.bmodel` for static output,
- separate trunk and/or branch `.bmesh`/`.bmodel` assets when the split toggle is enabled,
- `.bsk` + animation data for skeletal output,
- material references used by those assets.

The generated model is what PCG or manual placement uses. The species preset stays in the
tool. Generated assets are ordinary model assets; placement references `Asset_ID` plus the
persistent source (the MapDB entity boundary now carries both and `.bmap` persists them in
`ENTITY_ASSETS`).

## 5. Determinism and stable identity

- Derive every random value from species seed, generator version, branch/segment ID and
  a local stream ID.
- Do not use a single sequential RNG across the whole tree.
- Add stable IDs for branches, segments, leaf clusters and sockets.
- Changing an unrelated parameter must not reshuffle all IDs.
- Trunk and branch generation use independent seed streams so a reused trunk or branch
  asset stays valid when the other part's parameters or seed change.
- Variant parameters derive from independent per-parameter streams keyed by variant index,
  so locking a parameter keeps it fixed without reshuffling other parameters.
- Store resolved parameters and generator version with generated output provenance.
  Landed: the additive `.bmodel` `PROVENANCE` section (8) stores the tool/version,
  generator/schema versions, seed, source species id, output part and a hash of the
  resolved generation parameters (including modular bindings).
- Foliage sockets are derived deterministically from stable segment/anchor IDs and exposed
  as a catalog with stable names and local +Y growth frames. Modular assets resolve from
  the asset root at generation/bake time; missing assets count as procedural fallbacks
  and do not reshuffle IDs or fail a species.

## 6. Tree and branching generation

Use a hybrid approach:

1. Build a hierarchical growth skeleton.
2. Derive trunk, branch, root and foliage attachment geometry from the skeleton.
3. Optionally attach modular meshes at sockets later.
4. Generate secondary structure procedurally.
5. Generate leaves as geometry, cards or hybrid per LOD.
6. Build static or skeletal output from the same species definition.

Sockets are not the primary tree structure; growth rules are.

### Skeleton

A branch segment should carry:

- stable segment ID,
- parent ID,
- start/end,
- local frame,
- length,
- base/tip radius,
- depth/order,
- curvature,
- seed/stream,
- terminal/split/dead/pruned flags.

The skeleton is the intermediate representation for mesh generation, skinning, foliage
placement, LOD reduction and debug drawing.

### Growth controls

Expose profile-specific controls:

- trunk height, radius, taper, lean, curvature,
- root flare and exposed roots,
- branch count and distribution,
- branch angle/length/thickness/taper,
- branching levels and split probability,
- whorl spacing and clustering,
- light-seeking bias,
- curvature/variation,
- minimum separation,
- pruning and collision avoidance,
- terminal density,
- depth/segment/vertex limits.

Landed (2026-12-17): branch split probability, same-depth minimum separation, segment
collision avoidance, light-seeking bias, terminal density and skeleton `split`/`pruned`/`dead`
flags are stored in `.bspecies` schema v5, exposed in the Foliage Inspector, varied/locked and
covered by provenance and headless tests.

Enforce hard limits and return diagnostics instead of hanging or allocating without
bound.

## 7. Leaf and foliage representation

Provide an explicit output selector:

- **Full geometry**: real leaf/leaf-cluster meshes for hero or close vegetation.
- **Cards/billboards**: reusable card meshes with per-card rotation/scale/UV variation.
- **Hybrid**: full geometry near the trunk/important branches, cards outside, simpler
  cards at lower LODs, impostor at far distance.

Place foliage using branch depth, orientation, terminal status, local density, light
direction and species rules. Keep placement deterministic and ID-stable.

## 8. Static vs. skeletal output

Both output modes are in v1 scope. Static output is still built first because it is the
smaller end-to-end path through the cook API, followed by skeletal output before the
foliage tool is considered complete.

### Static output

- Generate static trunk/branch/leaf meshes.
- Output either one combined mesh or separate trunk and branch meshes through the `parts.separate_trunk_branches` toggle. Split mode cooks each part as its own reusable asset.
- Variations can reference a baked trunk or branch asset in split mode instead of regenerating that part.
- Cards are instanced or merged into the mesh depending on the chosen representation.
- No per-branch deformation.
- Wind is not available yet; do not promise material wind until a wind path exists in `BF_GPU`.
  `BF_GPU`.

### Skeletal output

`BF_GPU` already has skinning/GPU animation. Generate:

- trunk/root bones,
- primary branch bones,
- optional secondary branch bones,
- leaf/cluster attachment transforms or bones where justified,
- skin weights from branch hierarchy and distance to segments,
- bind pose, inverse bind transforms, per-bone stiffness metadata,
- LOD-specific reduced skeletons and bone remapping.
- The trunk/branch split toggle also applies here; a reused part is valid only when its skeleton/provenance matches the rest of the species.

Do not put a bone on every leaf. Do not write a second animation runtime.

### Output matrix

| Output | Geometry | Animation | v1 scope |
| --- | --- | --- | --- |
| Static + full leaves | Full leaf geometry | None | Yes |
| Static + cards | Card clusters | None | Yes |
| Skeletal + full leaves | Full leaf geometry | GPU skinning | Yes |
| Skeletal + cards | Card clusters | GPU skinning | Yes |
| Hybrid LOD | Mixed by LOD | Later | After LOD |

## 9. Modular meshes and sockets

Separate trunk and branch output (§4, §8) is a generator-owned asset split and does
not require sockets or a modular socket catalog: the generator owns both parts, writes
them as separate assets, and a variation can reuse a baked part by asset reference.

Landed: `BF_Foliage` owns a foliage-facing socket catalog generated from the skeleton and
leaf anchors. Socket kinds are `trunk_top` (terminal trunk ends), `branch_base` (first
segment of a branch), `branch_tip` (terminal branch ends), `root_tip` (terminal root ends)
and `leaf_cluster` (every leaf anchor), with stable `<kind>_<owner id>` names, stable IDs
and frames whose local +Y axis is the growth direction. `Foliage_Modular_Attachment`
entries in `.bspecies` bind asset-root-relative `.bmodel` assets to a socket kind (and
optional exact socket name); `Modular.odin` decodes the cooked `.bmesh` slots and instances
them at matching sockets, skinned through the socket's owner segment. Leaf cluster assets
can replace procedural leaves, branch/trunk/root attachments are additive, and a missing or
malformed asset is counted as a fallback while procedural geometry remains, so a species
never fails to validate or bake because of a missing modular asset.

Baked `.bmodel` assets write the socket catalog as named nodes through `Cook_Model_Node`
(combined bakes include every socket; split trunk/branch bakes include their matching
subset). Runtime named-socket attachment can resolve those nodes directly; the baked
model remains an ordinary model asset.

## 10. LOD generation

Use hierarchy-aware LODs, not only triangle decimation:

- LOD0: full structure and highest foliage.
- LOD1: reduced secondary branches and foliage.
- LOD2: simplified structure and cards.
- LOD3: silhouette/impostor.
- Optional LOD4.

Per-species thresholds and per-LOD representation. Species LOD start distances are
validated as finite and strictly increasing, edited in the LOD panel and mapped to the
renderer's per-model max-distance LOD profile after bake. For skeletal output, each LOD
skins to a reduced retained-joint set with valid remapping to ancestor joints in the
shared skeleton.

`meshoptimizer` is available through the vendored dependency and is used by the public
`Tools/asset_cook` optimization/LOD/meshlet helpers. Call those helpers through the shared
cooking library (`mesh_optimize.odin`, `meshlet_limits_from_settings`).

## 11. Foliage Generator editor workflow

Target UX is a full SpeedTree Modeler-style copy: the viewport is the dominant surface,
the species sits on a ground plane in a close-up isolated view, docked panels drive
generation properties, presets and diagnostics, and parameter changes update the
preview live.

### Panels

Use the editor extension tool API and CalcUI widgets:

- Species/preset library: facade `make_tree` or `make_asset_grid` plus `make_search_field`.
- Parameter inspector: facade `make_scroll` + labels, text boxes, sliders, checks and combos.
  Reach CalcUI through `UI_Service.get_gui` only for widgets the facade has not wrapped
  (colour pickers, spin boxes or `Make_Virtual_List`). The private `level_*` helpers in
  `BF_Editor_Level/UI.odin` cannot be used; build a small local wrapper set or use the
  facade directly.
- Material/asset selection: the host Asset Browser has no extension-facing selection API.
  For v1, use a file dialog or a tool-local path field/list; add an extension asset picker
  to `Editor_Extension_Point` only when both foliage and PCG need it.
- Output panel: combined vs separate trunk/branch mesh toggle, trunk/branch reuse slots,
  static/skeletal toggle and bake/export actions.
- Generation diagnostics: label/terminal output.
- Landed layout: `Foliage Generator` (presets/profile/names), `Foliage Inspector`
  (variants/locks and growth parameters), `Foliage Output` (output, viewport, LOD and
  bake controls) and `Foliage Diagnostics` are separate dockable editor tools;
  all are optional Tools-menu panels and viewport mode follows any visible foliage
  panel.
- Variant/seed comparison: combo + buttons + preview.
- Output/LOD settings: combo/check/slider rows.
- Socket/modular view: Output panel `Modular Assets` exposes leaf, branch-tip and
trunk-top `.bmodel` asset fields plus the leaf replacement toggle; `Show socket frames`
draws the socket catalog axes in the foliage preview layer. Per-socket name filtering and
additional socket kinds are editable through the species model/`.bspecies` fields.
- Animation/wind preview: not in v1; no wind path exists.

### Dedicated foliage editor viewport

There is no panel-local 3D viewport widget. Entering foliage editor mode switches the main
viewport itself into a dedicated foliage editor viewport and leaves the current level view
behind until the mode is exited. The host exposes map-free preview mode
(`Editor_Extension_Point.set_preview_mode` / `preview_mode`, forwarding to
`Renderer_Service_ABI.set_preview_mode`), which extracts an empty MapDB entity set while
cameras, lights, the post chain and overlay layers keep running. Layered preview meshes
(`overlay_layer_mesh_set/clear`, layers 0–7) also work outside `ODIN_DEBUG`; terrain owns
mesh layer 0 and brushes layer 1, leaving layers 2 and 3 for PCG and foliage (foliage uses
layer 3).

On entering/activating the foliage editor:

- Save the current editor camera pose and preview state, then call `set_preview_mode(true)`
  so the viewport shows only the foliage workspace.
- Load/create the species and place it on a ground plane at the origin (tree base at the
  plane's origin). The ground plane and generation diagnostics live in the foliage preview
  layers.
- Frame the camera close up on the object using `frame_bounds` (or the corresponding camera
  pose), with the same close 3/4 inspection view SpeedTree opens on. Provide a reframe/reset
  camera action.
- Use the editor camera and viewport controls retargeted to the isolated species (orbit,
  pan, zoom; free-fly/turntable details remain open).
- On every parameter change, regenerate or update the preview in place, keeping the camera
  focused on the object and the object grounded on the plane.
- Draw skeleton/branch lines in the foliage overlay line layer and preview geometry in the
  foliage mesh layer, not the old terrain triangle slot.

On closing/deactivating the tool: clear the foliage overlay layers, restore the saved
camera pose and prior preview state, call `set_preview_mode(false)`, and return to the
level view.
The viewport must not remain stuck on the level while foliage editor mode is active, and
must not remain stuck on the foliage preview after exit.

### Essential interactions

- Enter foliage editor mode and get the dedicated viewport with the object framed on a
  ground plane; exit restores the previous level view and camera.
- Create species from a profile; inspect it immediately in the dedicated viewport.
- Adjust parameters with live/SpeedTree-style preview and an explicit regenerate action.
- Randomize seed and compare variants; lock selected parameters while generating variants.
- Toggle combined vs separate trunk/branch meshes; bind/reuse baked trunk and branch assets
  for variations and regenerate only the other part.
- Inspect branch hierarchy and skeleton; select/highlight branches and leaf clusters.
- Toggle full/cards/hybrid.
- Toggle static/skeletal output.
- Inspect LODs.
- Validate, save, regenerate and bake.
- Export generated meshes to the asset root through the cook library and refresh the
  Asset Browser so the new `.bmodel` is discoverable.

Budget expensive generation in a system step or a frame-budgeted state machine, or use
`Core/editor_job.odin` for a long job that gates the consumer system. Do not block UI
callbacks. Landed: `BF_Foliage.JobStep` consumes persistent `Editor_Job` generation and
bake jobs from heap-owned species snapshots, cancels superseded work, discards stale
results, and offers Cancel Bake; synchronous fallback remains for hosts without a
scheduler.

## 12. PCG handoff

PCG distribution lives in `BF_Editor_Level` and is not part of this tool.

Species presets never leave `BF_Foliage`. The only handoff is the generated asset:

- `BF_Foliage` saves a `.bmodel` (+ `.bmesh`) or a skeletal asset (`.bsk`/`.banim`).
- PCG (or manual placement) refers to that asset by `Asset_ID` plus persistent source,
  like any other model (landed on `Map_DB_Entity_Desc` / `Info` and persisted in `.bmap`
  `ENTITY_ASSETS`).
- PCG decides **where** the asset goes; it has no concept of a species.

Do not add a scatter/distribution system to the foliage tool and do not add species
records to the level document.

Landed: `Engine/src/Extensions/BF_Foliage/README.md` documents this handoff flow
(bake, discover, reference by `Asset_ID` + source), the socket catalog and modular
attachment fallback. Baked `.bmodel` files carry additive provenance metadata so the
source species/generator versions can be inspected without placing species data in the
level or PCG, and named socket nodes so runtime attachment can resolve foliage sockets
without any species data.

## 13. Runtime representation and performance

Do not create one ECS entity per leaf, branch or grass blade.

Use, when the runtime supports it:

- batched mesh instances for repeated static geometry,
- instanced leaf cards/clusters,
- skeletal mesh instances only where deformation is needed,
- ECS entities only for interactive/gameplay vegetation,
- spatial chunks for culling/streaming,
- GPU-side per-instance wind/variation data.

The current engine has no batched PCG vegetation instance path. Add that as a separate
runtime task before promising massive forests.

Measure unique/shared geometry memory, per-instance data, bones/skinning, draw/meshlet
counts, generation time and LOD behavior.

## 14. Implementation phases

### Phase 0 — Prerequisites

- [done] Extract a glTF-independent cook API for `.bmesh`/`.bmodel`/`.bsk`/`.banim` and a
  shared container writer (`Engine/src/Tools/asset_cook`, `Shared/Asset_Formats/container.odin`).
- [done] Add the `BF_Editor` map-free preview-mode hook (`set_preview_mode` / `preview_mode`).
- [done] Add the non-debug layered preview mesh ABI (`overlay_layer_mesh_set/clear`, layers
  0–7); foliage uses a dedicated layer for its preview.
- [done] Scaffold `Engine/src/Extensions/BF_Foliage`: `.toml`, `Mod.odin`, project config,
  test runner, headless skip and `.gitmodules`/submodule if separate.
- [done] Add the foliage package to `Project/rbs/test_runner.odin` and
  `HEADLESS_SKIP_EXTENSIONS`.

### Phase 1 — Data and determinism

- [done] Species preset record and tool-local `.bspecies` serialization.
- [done] Profiles, limits and validation.
- [done] Skeleton intermediate representation.
- [done] Deterministic RNG and stable IDs.
- [done] Headless tests.

### Phase 2 — Basic tree geometry

- [done] Trunk generation.
- [done] Primary/secondary branches.
- [done] Tapered branch meshes.
- [done] Junction handling.
- [done] Roots.
- [done] Debug skeleton overlay in preview mode.

### Phase 3 — Foliage representations

- [done] Full leaf geometry.
- [done] Card/cluster generation.
- [done] Hybrid per-LOD output.
- [done] Materials, UVs and variation.
- [done] Stable foliage IDs.

### Phase 4 — Static output and save

- [done] Mesh assembly.
- [done] Cook combined or separate trunk/branch meshes to `.bmesh`/`.bmodel` through the
  glTF-independent API.
- [done] Preview through the map-free main viewport and layered preview mesh on a ground plane.
- [done] Save/export actions and Asset Browser refresh.

### Phase 5 — Foliage Generator tool

- [done] Tool panel registration and local UI wrappers.
- [done] Dedicated foliage editor viewport mode: switch the main viewport, ground plane, close-up
  framing, and restore previous level view/camera on exit.
- [done] SpeedTree Modeler-style layout with the viewport dominant and docked panels.
- [done] Species preset library, inspector and diagnostics.
- [done] Seed/variant comparison and locked parameters.
- [done] Combined vs separate trunk/branch mesh toggle and variation reuse slots.
- [done] Output/LOD controls.

### Phase 6 — Skeletal output (v1 scope)

- [done] Skeleton and skin weights.
- [done] `.bsk`/`.banim` cooking through the glTF-independent API.
- [done] GPU animation compatibility and bone-count limits (bone-limit clamp plus
  validation and joint/skin/clip checks in `foliage_verify_bake_outputs`).
- [done] Static/skeletal preview (shared generated geometry preview with skeleton and
  socket overlays; output kind selects the cook path).

### Phase 7 — LOD

- [done] Hierarchy-aware LOD generation.
- [done] Reduced skeletal LODs.
- [done] Validation and transition distances.

### Phase 8 — Modular assets and profiles

- [done] Sockets after a socket system exists: foliage-facing socket catalog
  (`trunk_top`, `branch_base`, `branch_tip`, `root_tip`, `leaf_cluster`) with stable IDs,
  names and frames; baked `.bmodel` named socket nodes (`Cook_Model_Node`).
- [done] Shrubs/plants/grasses and other profiles.
- [done] Modular branch/trunk/leaf assets with procedural fallback: `.bspecies` section 14
  modular attachments (schema v3 migration), socket-driven mesh instancing with leaf
  replacement or additive attachment, skeletal skinning through the owner segment, and
  procedural fallback when an asset is missing or malformed.

### Phase 9 — Asset handoff

- [done] Ensure generated assets are discoverable and placeable like any other model; refresh the
  Asset Browser after export.
- [done] Document the PCG handoff (baked asset by `Asset_ID` + source, not species preset)
  in `Engine/src/Extensions/BF_Foliage/README.md` and §12.
- [done] Verify asset dependency/version metadata (`foliage_verify_bake_outputs`, additive
  `.bmodel` `PROVENANCE` section 8, format minor bump and headless tests).

### Phase 10 — Hardening

- [done] Serialization migration (`.bspecies` schema v1 → v2 variation defaults and v2 → v3 modular-attachment defaults).
- [done] Cancellation and recovery (cancellable generation/cook paths, persistent
  `Editor_Job` preview/bake jobs, stale-result discard, Cancel Bake, synchronous fallback).
- [done] Performance benchmarks (timed generation stats, budget-guarded headless test).
- [done] Memory accounting (`Foliage_Generation_Stats.memory_bytes`, panel readout,
  LOD memory test).
- [done] Visual regression tests (headless silhouette goldens across default profiles,
  leaf representations and LODs, plus preview overlay buffer hash goldens).

## 15. Acceptance criteria

- A species preset regenerates deterministically from its saved settings and seed.
- One tool supports trees and other vegetation profiles.
- Leaves can be full geometry, cards or hybrid per LOD.
- Static output can be saved through the glTF-independent cook API.
- Skeletal output can be saved and is consumable by the existing GPU animation system in
  v1.
- Species stay tool-local; they never enter `.blevel`, the asset DB or PCG.
- PCG can distribute the generated model assets by `Asset_ID` plus source; it has no species
  concept.
- No foliage code depends on a socket authoring model, a modular socket catalog or a wind
  system that has not landed; the foliage socket catalog is tool-local and runtime
  attachment uses named `.bmodel` nodes.
- Missing or malformed modular assets fall back to procedural geometry without failing
  species validation or baking; baked models expose socket nodes for runtime attachment.
- Generated assets have stable IDs, provenance and versioned serialization.
- Runtime representation avoids per-leaf/per-branch ECS entities.
- The tool uses the main viewport's map-free preview mode and layered preview mesh, not a
  panel-local 3D widget or the terrain triangle slot.
- Entering foliage editor mode switches the main viewport to a dedicated foliage editor
  viewport with the object framed close up on a ground plane; exiting restores the previous
  level view and camera.
- Output can be toggled between a combined mesh and separate trunk/branch meshes, and
  variations can reuse baked trunk and branch assets without regenerating them.

## 16. Decisions locked and remaining

Locked:

1. `BF_Foliage` is an editor extension; there is no `BF_Vegetation` module.
2. Species are tool-local presets; only baked assets leave the tool.
3. The main viewport switches into a dedicated foliage editor viewport while the tool is
   active (close-up framing, ground plane, restores the previous level view/camera on exit).
4. PCG distribution is owned by `BF_Editor_Level` and consumes baked assets.
5. Static and skeletal output are both in v1 scope.
6. Preview geometry uses the non-debug layered preview mesh ABI, not the terrain slot.
7. The cook API is glTF-independent and shared with geometry/PCG.
8. Foliage editor UX follows SpeedTree Modeler: dedicated isolated viewport, ground plane,
   live parameter preview, docked preset/inspector/diagnostic panels.
9. Separate trunk/branch meshes are an output toggle; split assets are reusable by
   variations.
10. The cook library stays at `Engine/src/Tools/asset_cook` (already imported by foliage
    and the asset converter).
11. Wind is out of v1 scope; no wind shader/path exists in `BF_GPU`.
12. Material references use tool-local path fields until an extension-facing asset picker
    exists.
13. The foliage socket catalog kinds/names/frames and modular attachment model are
    locked; modular refs are asset-root-relative `.bmodel` sources with procedural
    fallback and baked named socket nodes.
14. Preview camera navigation reuses the editor camera controls and `Reframe Camera`;
    entry close-up framing and the ground plane stay locked.

Remaining:

None. The v1 foliage generator plan is complete.
