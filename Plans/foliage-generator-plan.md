# Bifrost Foliage Generator — Repository-Aligned Plan

**Project:** Bifrost Engine
**Primary language:** Odin
**Owner:** new `Engine/src/Extensions/BF_Foliage` extension
**Consumes:** `BF_Editor`, `BF_UI`/CalcUI, `BF_GPU`, BF_DAG external jobs
**Status:** revised against the current repository.
**Landed (2026-12-07):** nothing yet. `Engine/src/Extensions/BF_Foliage` is not
scaffolded; this plan is still the implementation target.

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
| Editor extensions | `Core/editor_extension.odin` (v11) provides panels, dialogs, log, viewport rect/pointer/active, one external gizmo, one pick provider, MapDB entity helpers, a level-sidecar IO handler and an external undo-command bridge. | A new foliage extension is possible. It does not need world picking or asset drag/drop; it does need a map-free preview-mode hook, layered preview meshes and Build registration. |
| UI | `BF_UI` facade + CalcUI. The `Core.UI_Widget_Service` facade already wraps `make_tree`, `make_search_field`, `make_asset_grid`, `make_scroll`, `make_combo_box`, `make_slider`, `make_check_box` and `make_text_box`; `Graph.odin` reaches CalcUI through `UI_Service.get_gui` for anything unwrapped. | Use the facade first; reach CalcUI directly only for missing widgets (e.g. `Make_Virtual_List`). The private `level_*` helpers are not callable from another extension. |
| 3D preview | No 3D viewport widget. Main viewport is owned by `BF_Editor`. Line overlays are layered (0–7), but the triangle slot is terrain-specific, terrain-material-aware and `ODIN_DEBUG`-only. | The locked path is a map-free preview mode plus a non-debug layered preview mesh. Do not use the terrain triangle slot. |
| Mesh formats | `.bmesh` reader in `Shared/Asset_Formats/bmesh.odin`. Writers are private in `Tools/asset_converter` and coupled to glTF conversion types. | Generating and saving a mesh requires a glTF-independent cooked-mesh API, not just moving the writer. |
| Model format | `.bmodel` groups `.bmesh` + `.bmat` slots. Writer is private and takes package-private model-mesh inputs. | Same blocker for saving a species model; expose a cooked model manifest input. |
| Skeletal formats | `.bsk` and `.banim` writers are private and glTF-coupled; `BF_GPU` has skinning/animation runtime support. | Skeletal output is in v1 scope, after the glTF-independent cook API. |
| Asset DB | `Core/asset_db.odin` types: Model, Mesh, Material, Texture, Shader, Skeleton, Animation, Particle, Audio, Physics_Shape, World. MapDB entity placement still carries a model source, not an `Asset_ID`. | Species are tool-local and are not an asset type. Generated vegetation assets are ordinary models/meshes; placement should carry `Asset_ID` plus source once the MapDB boundary supports it. `BF_Editor` browser only recognizes `.bmodel/.bmesh/.btex/.bmat/.gltf/.glb/.lua`. |
| Wind | No wind shader or wind system found in `BF_GPU` or project shaders. | Wind is new renderer/material work; do not list it as an existing integration. |
| LOD | `meshoptimizer` is vendored and used by `Tools/asset_converter`. | Reuse it through a shared cook library, not by importing tool-private code. |
| PCG | PCG and the level editor live in `BF_Editor_Level`. | PCG distributes baked foliage assets. The foliage tool does not touch PCG. |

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

### Shared cooking library (required prerequisite)

Extract the private writers in `Tools/asset_converter` into a reusable package with a
glTF-independent API:

- cooked mesh input (`Cook_Submesh`: positions, normals, tangents, UVs, indices, skin
  weights/indices, LODs, material source, bounds),
- `cook_write_bmesh` (`bmesh_writer.odin`, `bmesh_write_sections.odin`),
- `cook_write_bmodel` with a cooked model-mesh manifest (`bmodel_writer.odin`),
- `cook_write_bsk` (`bsk_writer.odin`),
- `cook_write_banim` (`banim_writer.odin`),
- shared settings/quantization/optimization,
- a shared container writer for `.blevel`, `.bprefab` and cook output.

Moving the existing glTF-coupled functions is not enough; foliage generates meshes
directly and must not construct a fake glTF document.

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

Keep profiles as data + algorithm selection. Do not add species inheritance in v1.

### What leaves the tool

Only generated assets:

- `.bmesh` + `.bmodel` for static output,
- `.bsk` + animation data for skeletal output,
- material references used by those assets.

The generated model is what PCG or manual placement uses. The species preset stays in the
tool. Generated assets are ordinary model assets; placement should reference `Asset_ID`
plus the persistent source once the MapDB entity boundary carries it.

## 5. Determinism and stable identity

- Derive every random value from species seed, generator version, branch/segment ID and
  a local stream ID.
- Do not use a single sequential RNG across the whole tree.
- Add stable IDs for branches, segments, leaf clusters and sockets.
- Changing an unrelated parameter must not reshuffle all IDs.
- Store resolved parameters and generator version with generated output provenance.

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
- Cards are instanced or merged into the mesh depending on the chosen representation.
- No per-branch deformation.
- Wind is not available yet; do not promise material wind until a wind path exists in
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

There is no socket system. Defer modular trunk/branch/leaf assets.

When sockets exist, use the general socket model. Generate a procedural fallback so a
missing modular asset never invalidates a species.

## 10. LOD generation

Use hierarchy-aware LODs, not only triangle decimation:

- LOD0: full structure and highest foliage.
- LOD1: reduced secondary branches and foliage.
- LOD2: simplified structure and cards.
- LOD3: silhouette/impostor.
- Optional LOD4.

Per-species thresholds and per-LOD representation. For skeletal output, generate reduced
skeletons and valid bone remapping.

`meshoptimizer` is available through the vendored dependency, but its current use is
inside `Tools/asset_converter`. Reuse it through the shared cooking library.

## 11. Foliage Generator editor workflow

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
- Generation diagnostics: label/terminal output.
- Variant/seed comparison: combo + buttons + preview.
- Output/LOD settings: combo/check/slider rows.
- Socket/modular view: future.
- Animation/wind preview: future; no wind path exists.

### 3D preview

There is no panel-local 3D viewport widget. While `BF_Foliage` is active, the main
editor viewport switches to a **map-free preview mode**:

- Hide the MapDB scene, terrain surface and level tool overlays.
- Keep the editor camera and viewport controls.
- Draw skeleton/branch lines in the foliage overlay line layer.
- Draw the preview triangle mesh through the locked non-debug layered preview mesh
  (`overlay_layer_mesh_set`), not the terrain triangle slot.
- Return to the normal map view when the tool is closed or deactivated.

That requires a small `BF_Editor` preview-mode hook that hides the MapDB scene plus the
layered preview mesh. It does not require a new CalcUI viewport widget.

### Essential interactions

- Create species from a profile.
- Adjust parameters with explicit or live preview.
- Randomize seed and compare variants.
- Lock selected parameters while generating variants.
- Inspect branch hierarchy and skeleton.
- Select/highlight branches and leaf clusters.
- Toggle full/cards/hybrid.
- Toggle static/skeletal output.
- Inspect LODs.
- Validate, save, regenerate and bake.
- Export generated meshes to the asset root through the cook library and refresh the
  Asset Browser so the new `.bmodel` is discoverable.

Budget expensive generation in a system step or a frame-budgeted state machine, or use
`Core/editor_job.odin` for a long job that gates the consumer system. Do not block UI
callbacks.

## 12. PCG handoff

PCG distribution lives in `BF_Editor_Level` and is not part of this tool.

Species presets never leave `BF_Foliage`. The only handoff is the generated asset:

- `BF_Foliage` saves a `.bmodel` (+ `.bmesh`) or a skeletal asset (`.bsk`/`.banim`).
- PCG (or manual placement) refers to that asset by `Asset_ID` plus persistent source,
  like any other model.
- PCG decides **where** the asset goes; it has no concept of a species.

Do not add a scatter/distribution system to the foliage tool and do not add species
records to the level document.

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
  shared container writer (`Engine/src/Tools/asset_cook`).
- Add the `BF_Editor` map-free preview-mode hook.
- Add the non-debug layered preview mesh ABI and use it for foliage preview.
- Scaffold `Engine/src/Extensions/BF_Foliage`: `.toml`, `Mod.odin`, project config,
  test runner, headless skip and `.gitmodules`/submodule if separate.
- Add the foliage package to `Project/rbs/test_runner.odin` and
  `HEADLESS_SKIP_EXTENSIONS`.

### Phase 1 — Data and determinism

- Species preset record and tool-local `.bspecies` serialization.
- Profiles, limits and validation.
- Skeleton intermediate representation.
- Deterministic RNG and stable IDs.
- Headless tests.

### Phase 2 — Basic tree geometry

- Trunk generation.
- Primary/secondary branches.
- Tapered branch meshes.
- Junction handling.
- Roots.
- Debug skeleton overlay in preview mode.

### Phase 3 — Foliage representations

- Full leaf geometry.
- Card/cluster generation.
- Hybrid per-LOD output.
- Materials, UVs and variation.
- Stable foliage IDs.

### Phase 4 — Static output and save

- Mesh assembly.
- Cook to `.bmesh`/`.bmodel` through the glTF-independent API.
- Preview through the map-free main viewport and layered preview mesh.
- Save/export actions and Asset Browser refresh.

### Phase 5 — Foliage Generator tool

- Tool panel registration and local UI wrappers.
- Species preset library, inspector and diagnostics.
- Seed/variant comparison.
- Output/LOD controls.

### Phase 6 — Skeletal output (v1 scope)

- Skeleton and skin weights.
- `.bsk`/`.banim` cooking through the glTF-independent API.
- GPU animation compatibility and bone-count limits.
- Static/skeletal preview.

### Phase 7 — LOD

- Hierarchy-aware LOD generation.
- Reduced skeletal LODs.
- Validation and transition distances.

### Phase 8 — Modular assets and profiles

- Sockets after a socket system exists.
- Shrubs/plants/grasses and other profiles.
- Modular branch/trunk/leaf assets with procedural fallback.

### Phase 9 — Asset handoff

- Ensure generated assets are discoverable and placeable like any other model; refresh the
  Asset Browser after export.
- Document the PCG handoff (baked asset by `Asset_ID` + source, not species preset).
- Verify asset dependency/version metadata.

### Phase 10 — Hardening

- Serialization migration.
- Cancellation and recovery.
- Performance benchmarks.
- Memory accounting.
- Visual regression tests.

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
- No foliage code depends on nonexistent sockets or wind systems.
- Generated assets have stable IDs, provenance and versioned serialization.
- Runtime representation avoids per-leaf/per-branch ECS entities.
- The tool uses the main viewport's map-free preview mode and layered preview mesh, not a
  panel-local 3D widget or the terrain triangle slot.

## 16. Decisions locked and remaining

Locked:

1. `BF_Foliage` is an editor extension; there is no `BF_Vegetation` module.
2. Species are tool-local presets; only baked assets leave the tool.
3. The main viewport becomes a map-free foliage preview while the tool is active.
4. PCG distribution is owned by `BF_Editor_Level` and consumes baked assets.
5. Static and skeletal output are both in v1 scope.
6. Preview geometry uses the non-debug layered preview mesh ABI, not the terrain slot.
7. The cook API is glTF-independent and shared with geometry/PCG.

Remaining:

1. Location and ownership of the extracted cook library (`Shared/Asset_Cook` recommended).
2. Is wind in scope, and if so, is it material wind, GPU animation or both?
3. Preview camera controls: free-fly only, or a turntable/ground plane preset?
4. Which asset picker is used for material references before an extension-facing asset
   picker exists?
