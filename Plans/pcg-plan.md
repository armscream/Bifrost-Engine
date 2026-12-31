# Bifrost Procedural Content Generation (PCG) — Repository-Aligned Plan

**Project:** Bifrost Engine
**Primary language:** Odin
**Owner:** `Engine/src/Extensions/BF_Editor_Level` (extension) for authoring and evaluation
**Host editor:** `Engine/src/Modules/BF_Editor`
**Graph UI:** `BF_UI` + vendored CalcUI `NodeGraph`
**Status:** complete for PCG v1 as of 2026-12-17 (Phase 9 hardening and the post-v1 items in §15 landed; the optional renderer alpha-blended ghost path remains optional/deferred).
**Revised (2026-12-16):** full UE5-PCG-style authoring UX and feature target:

- a PCG graph is a first-class **asset type** (dragged from the Asset Browser into a level
  and reused by many bounds instances);
- **PCG bounds objects** are draggable level authoring objects; dragging a graph in applies
  it within a new bounds object and updates a preview ghost immediately;
- **preview ghosts** show both the sampling spacing (grid/lattice/min-spacing discs) and
  what the graph will apply (ghost placements, variation picks and splat-filtered results)
  before anything is committed;
- **each object pipeline** (the branch created by an Asset Type input) can be **routed
  through splat layers** with a multi-layer mask where the base layer means "any";
- an **Asset Type input** is a first-class graph input node with variation rules; it is
  what flows through placement, variation and splat-filter nodes and places assets
  procedurally on level terrain within the applied bounds;
- foliage variation rules consume `BF_Foliage`'s deterministic randomization and asset/socket
  contract, and placement can use the constraint/socket model once its authoring/catalog
  data lands.

**Landed (2026-12-16):** the PCG v1 foundation now exists in `BF_Editor_Level`:
`PCG.odin` (deterministic point kernel, point-set registry, typed heavy pins, node catalog,
deterministic hash RNG seeded by generator/node/source/sample identity, terrain/splat/spline
sampling, filters, transform, scatter, asset selection, diagnostics, per-node stats),
`PCG_Graph.odin` (CalcUI PCG graph kind and `pcg_graph` panel, save/load `.bgraph` under
`assets/graphs/pcg/`), `PCG_Generators.odin` (`.blevel` generator records, merged Hierarchy
rows, bounds gizmo, one `Editor_Job` per generator gating `BF_Editor_Level.PCGStep`,
double-buffered preview handoff, line/mesh preview on overlay layer 2), `PCG_Commit.odin`
(stable-ID entity mapping, manual overrides, bounded commit, asset references) and
`PCG_Bake.odin` (merge instanced source geometry through the public `Tools/asset_cook` API
to `.bmesh`/`.bmodel`). `.blevel` sections 11/12/17 persist PCG generators, assets/committed
mappings and overrides; section 10 persists the landed spline model. Splat authoring has
landed with layer `0` reserved as the base layer. `BF_Foliage` is scaffolded (`Species.odin`,
`Tree.odin`, `Geometry.odin`, `Cook.odin`, `Rng.odin`, `File.odin`, `UI.odin`; `.bspecies`
presets, deterministic seed streams, Randomize Seed, split trunk/branch variation reuse and
cooked `.bmodel` output). `Core/Editor/editor_extension.odin` is v21 and exposes the Asset
Browser drop handler (currently used for `.bprefab`).

**Landed (2026-12-16, Phase 10):** PCG graphs are a first-class asset type and
PCG bounds are drivable authoring objects. `Core.Asset_Type.PCG_Graph` and
`Core.UI.UI_Asset_Kind.PCG_Graph` exist, with `Asset_Record.source_hash`/`version`
(`asset_set_source_info`) for editor-owned source metadata. The shared parser in
`Engine/src/Shared/Asset_Formats/pcg_graph.odin` reads `.bgraph` header kind/version,
display name, description, node count, source hash, subgraph and dependency references.
`BF_Editor` reads the `.bgraph` header to classify `kind="PCG"` files as `.PCG_Graph`,
lists them under Graphs, paints a node-graph thumbnail, routes them as placeable/drop
assets to the extension, and reports drag hover positions through extension API v24
(`Editor_Asset_Drag_Handler`/`set_asset_drag_handler`). `PCG_Bounds.odin` adds bounds
shapes (Box/Sphere/Capsule/Spline/Terrain Region), local AABB plus transform world AABB,
gizmo edits, duplicate/delete, name/seed/shape controls, status display, Hierarchy "PCG
Bounds" rows, `.blevel` section 23 bounds persistence with legacy generator migration,
drag-hover ghost and graph placement. Graph assets resolve/register into the Core asset
DB with subgraphs, dependencies, combined source hash and cycle rejection; graph source
and parameter hashes drive re-evaluation of all referencing bounds on graph change
(including periodic scan and save refresh). Tests cover shapes/AABB, `.blevel` round-trip
and migration, placement/duplication/undo, graph-change re-evaluation, metadata/subgraph/
dependency/cycle handling, asset registration, browser kind/filter/thumbnail.

The earlier remaining items noted here (debug density heatmap, bounds shape handles,
cooked foliage variant manifests, socket rules/occupancy, partition/streaming bake,
node catalog gaps, attribute inspector and E2E tests) landed in Phases 10-14. The
remaining Phase 8/9/§15 items landed in the hardening pass below: spatial tiles and
tile caching, entity-less runtime instance batches, bounds multi-select clipboard,
per-point variation verification metadata, and socket catalog/constraint descriptors
with bounded greedy modular assembly. Only the optional alpha-blended renderer ghost
path remains deferred (line/mesh overlay proxies stay the landed fallback).

**Landed (2026-12-17, Phase 9 hardening and post-v1 completion):** `PCG_Spatial.odin`
adds spatial index/tile queries, partial tile-cache invalidation and node locality
declarations (`Point_Local`/`Neighborhood_Dependent`/`Global`/`Stateful`).
`PCG_Runtime.odin` adds deterministic entity-less `LEVEL_PCG_RUNTIME_INSTANCES`
flat instance batches with cell lookup and manifest version 1 validation (future
versions rejected). `PCG_Assembly.odin` adds a socket catalog with compatibility
checks, constraint descriptors (`Bounds`/`Height`/`Slope`/`Distance`/`Overlap`/
`Socket`/`Tag`) and bounded greedy modular assembly with partial-failure reporting.
`PCG_Bounds.odin`/`PCG_Generators.odin`/`Undo.odin` add multi-select duplicate,
delete and copy/paste clipboard (with parameter/shape/seed preservation and
add/remove-many undo), plus `Ctrl+Alt+C`/`Ctrl+Alt+V` hotkeys. `PCG.odin`/
`PCG_Asset_Pipelines.odin`/`PCG_Variants.odin`/`PCG_Ghosts.odin` record per-point
variation metadata (`variant_id`, `variation_hash`, variation flags), verification
helpers and ghost stats, and add large-level generator/point budgets with a
spatial/runtime benchmark. `tests_pcg_hardening.odin` covers all of the above
(336 package tests pass). Remaining optional only: a renderer path for
alpha-blended textured ghosts; line/mesh overlay proxies remain the v1 fallback.

**Landed (2026-12-17, Phase 14 mesh sampling):** `PCG_Mesh_Sampling.odin`
adds `Surface Sampler` and `Mesh to Points` nodes over cooked `.bmodel`/
`.bmesh` assets through the shared bake decoder. `Surface Sampler` does
deterministic area-weighted triangle sampling (`Count` or area-derived
`Spacing` mode, `Seed`, `Offset` along the interpolated normal, optional
`Align to Normal`, spacing-guide disc hint, point-budget truncation) with
stable per-sample IDs; `Mesh to Points` converts cooked mesh vertices with
optional `Merge Vertices` position welding, `Offset` and `Align to Normal`.
Worker job requests snapshot the resolved asset root so node-referenced
assets resolve without touching live editor state, and graph metadata
dependency files are content-hashed into the graph source hash so asset edits
invalidate referencing bounds. `PCG_Validation.odin` reports missing `Asset`
sources, unknown surface modes and non-positive count/spacing. Tests
(`tests_pcg_mesh_sampling.odin`) cover catalog/validation, deterministic
surface sampling/offset/align/spacing mode/missing assets, deterministic
mesh-to-points and vertex merging, dependency content hashing and
generator asset-root resolution.

**Landed (2026-12-17, Phase 14 graph editing):** `PCG_Graph_Info.odin` adds graph metadata
read/write helpers for display name, description and version (including existing alias
updates, trimming, size limits and version validation), graph info summaries with node/
wire/parameter counts, node documentation strings from the registered catalog and a
selected-node live preview readout combining output count, elapsed time, attribute text
and the first node diagnostic. `PCG_Graph_Info_UI.odin` adds an undo-wrapped `Graph Info...`
toolbar editor (`Name`/`Version`/`Description`) with Save/Cancel rows, a persistent
validation report browser (`Prev`/`Next`/`Select`/`Close`, node selection + framing) that
replaces the log-only Validate summary, an always-visible documentation/live-preview row
that shows graph metadata with no selection and node docs + preview stats when a node is
selected, and tooltips on graph panel and parameter controls. `PCG_Validation.odin` adds
`level_pcg_validation_issue_label` formatting severity, node title and report position;
legacy state/reports are cleared on graph new/open. Tests (`tests_pcg_graph_editing.odin`)
cover metadata write/read/save-parse round-trip, alias updates, invalid version/oversize
name rejection, summary/docs/live preview text and validation issue labels.

**Landed (2026-12-17, Phase 14 catalog gaps, attribute inspector and E2E):**
`PCG_Node_Library.odin` adds `Layer Mask` (terrain splat multi-layer mask with inside/
outside density scaling and optional drop) and `Texture Mask` (cooked `.btex` channel
sampling through the worker asset root with threshold/invert, density scaling and drop).
`PCG.odin`/`PCG_Validation.odin` add `Commit Output`/`Bake Output` sinks with unified
output detection, required `Points` validation, policy-driven cap and name override
transport through previews into commit and bake budgets. `PCG_Asset_Pipelines.odin` adds
`Place on Terrain` `Spline` and `Clusters` distribution methods with deterministic
variation, bounds clipping and validation. Previews now own a cloned attribute store
(`level_pcg_attribute_store_clone`), and the bounds Inspector exposes an attribute picker
and per-column `min/avg/max/sample` readout (`level_pcg_attribute_store_inspector_text`).
Tests (`tests_pcg_catalog_gaps.odin`, `tests_pcg_e2e.odin`) cover the new nodes,
output caps/labels, attribute text/preview persistence, full graph asset -> bounds ->
terrain/splat -> variation -> ghost -> commit/bake workflow and evaluator/ghost timing.

**Landed (2026-12-17, Phase 14 control flow):** `PCG_Control_Flow.odin` adds `Branch`,
`Switch` and bounded `For Loop` nodes. `Branch` reads a `Condition` bool config and lazily
passes only the matching `True`/`False` input to the matching output; `Switch` reads an
`Index` int config across `Case 0`..`Case 3` plus `Default` (out-of-range indices use
`Default` with a diagnostic); untaken branch/case inputs are never evaluated, so they
neither emit diagnostics nor spend the point budget. `For Loop` mirrors the referenced
subgraph's interface pins like `PCG Subgraph`, evaluates it up to `Iterations`
(config clamped to 32) with a per-iteration seed and implicit `Iteration`/`Loop Count`
parameter bindings, merges each interface output with stable per-iteration point IDs and
shares a 256-iteration budget across nested loops (exceeding it fails with a diagnostic).
Subgraph resolution/interface/input-binding/nested-env handling in `PCG_Subgraphs.odin`
is shared by subgraph and loop nodes; loop graph refs participate in panel pin sync,
subgraph-ref hashing, double-click subgraph navigation and recursive worker text
collection. `PCG_Validation.odin` reports Branch/Switch with no connected inputs, missing
loop graph references and negative/over-limit loop iteration constants. Tests
(`tests_pcg_control_flow.odin`) cover the catalog/pins, validation rules, lazy
Branch/Switch routing and determinism, loop iteration seeds/IDs/parameters, clamping,
missing references and the nested-loop budget.

**Landed (2026-12-17, Phase 14 point attributes):** `PCG_Attributes.odin` adds a
columnar shared attribute store (`LEVEL_PCG_ATTRIBUTE_STORE` with `Bool`/`Int`/
`Float`/`Vec3` definitions and per-row columns) owned by the evaluation and moved
into the result. Points keep only their `attributes` row index; attribute sets are
copy-on-write per point/row and shared across filters, transforms, set operations,
subgraphs and loops, so point copying stays allocation-free. `Set Attribute` sets
or updates a named typed attribute from constants or deterministic per-point random
ranges (`Randomize`, `Min`/`Max`) with type-conflict diagnostics; `Attribute Filter`
compares scalar/`Bool`/`Vec3`-magnitude attributes against `Comparison`/`Value` and
records rejections as `.Attribute` with missing-attribute/type-mismatch/unknown-
comparison diagnostics. Node stats and previews carry compact attribute schema/sample
text (`attribute_text`) shown by the graph Node Stats action and bounds node debug
readout; validation checks `Name`/`Type`/`Comparison`. Tests
(`tests_pcg_attributes.odin`) cover the store, catalog, deterministic set/filter,
debug text, attribute preservation through transforms/merges, type diagnostics and
validation.

**Landed (2026-12-17, Phase 14 subgraphs):** `PCG_Subgraphs.odin` adds typed subgraph
assets. `.bgraph` metadata declares interfaces as `meta key="interface:input:Name"
value="<type>"` and `interface:output:Name` (supported types `point_set`,
`object_pipeline`, `asset_type`); the shared `Asset_Formats.pcg_graph` parser
populates `PCG_Graph_Metadata.inputs/outputs`. The `PCG Subgraph` node syncs its pins
from the referenced graph in the panel/configure path, `Subgraph Input`/`Subgraph
Output` interface nodes bind by `Name` through a `Value` pin, and nested evaluation
is deterministic with shared registries, subgraph default parameter binding (outer
same-name parameters override) and runtime cycle/nesting rejection. Diagnostics cover
missing/unconnected subgraphs, unknown interface types, missing pins/output nodes and
cycles. Worker job requests snapshot recursively collected subgraph texts plus the
main graph path/source (`level_pcg_subgraphs_collect`); the shared parser also tracks
node config `Graph`/`Subgraph` asset references. The PCG graph panel double-click
opens a referenced subgraph, `Back` navigates history, status reports the declared
interface, and opening/saving resets pin sync. Tests (`tests_pcg_subgraphs.odin`) cover
interface metadata/catalog, nested deterministic evaluation with parameter overrides,
missing/unconnected diagnostics, runtime cycle rejection, disk pin sync and recursive
text collection.

**Landed (2026-12-17, Phase 14 subgraph inline expansion):** `PCG_Subgraphs.odin` adds
`level_pcg_subgraph_inline_node`, which replaces a selected `PCG Subgraph` node with the
referenced subgraph's internal nodes, configs, ports and wires, splices interface input/
output wires directly (including passthrough graphs), rebases nested relative `.bgraph`
references to the parent graph directory, carries child parameter declarations into
parent metadata when the parent does not already declare the same name (outer
declarations still win), and restores the parent from a `Graph_Save` snapshot on any
failure. The graph panel exposes toolbar and Inspector `Inline Subgraph` actions wrapped
in graph undo; `For Loop` nodes, missing references/files, missing pins, unconnected
outputs and undeclared input passthroughs are rejected with diagnostics. Tests
(`tests_pcg_subgraphs.odin`) cover expansion wiring/config/evaluation equivalence,
passthrough, parameter carry-over and override precedence, error diagnostics and rollback.

**Landed (2026-12-17, Phase 14 parameter authoring):** `PCG_Parameters.odin` adds
metadata-backed graph parameter authoring helpers: deterministic definition reads,
name/value/range validation, metadata replace/remove with stale suffix cleanup,
unique-name generation, bool/int/float config scalar exposure and `$Name` reference
rewriting on rename. `PCG_Graph_Parameters_UI.odin` adds graph-panel `Parameters...` and
`Expose Config...` controls with a parameter picker, config picker and undo-wrapped
Name/Default/Min/Max/Description editor rows (`Save`/`Delete`/`Cancel`) plus live
summary status; exposed configs bind to the new parameter in one undoable edit and
renaming updates `$Name` references. `PCG_Validation.odin` reports invalid parameter
names, non-finite values, inverted min/max ranges and empty parameter metadata keys.
Tests (`tests_pcg_parameters.odin`) cover definition read/write/remove/round-trip,
conflicts and failed-edit atomicity, unique names, expose binding and deterministic
evaluation, rename reference rewriting, delete diagnostics and validation errors.

**Landed (2026-12-16, Phase 13):** `PCG_Asset_Pipelines.odin` adds the Asset Type input
node (`asset_type` pin) with variant filtering, weighted/round-robin/stable-cell picks,
transform variation ranges, align/project, density scaling, foliage seed semantics and a
named anchor socket, plus `Place on Terrain` (object-pipeline output) sampling from
terrain/bounds Scatter/Grid, input points or named level sockets with bounds/slope/project
constraints and deterministic per-placement variation. Job requests snapshot level
sockets and cooked `.bmodel` socket nodes plus provenance (`BF_Foliage` tool/part/source
id) from the asset root; PCG never opens `.bspecies`. Variant overrides persist in
`.blevel` section 24, and source hashes include asset lists and socket authoring changes.
Ghosts report variant counts and tint variant markers; CalcUI graph loading now applies
the destination graph's port compatibility policy so cross-domain wires survive save/load.
Tests (`tests_pcg_pipelines.odin`) cover the catalog/types, deterministic placement and
splat/filter/transform routing, pick modes and foliage seed streams, level and cooked
socket anchoring, missing-socket diagnostics, model metadata probing, variant override
persistence and generator socket invalidation.

**Landed (2026-12-16, Phase 11):** ghost previews now build separate transient per-bounds
ghost state in `PCG_Ghosts.odin` with bounds shape lines (box/sphere/capsule/spline/terrain
region), sampler spacing guides from evaluation sampler metadata (grid lattice,
scatter/spacing discs, spline ticks), and applied-output ghosts tinted by pipeline/splat
layer with deterministic subsampling, bounds clipping, rejected-point crosses and
per-pipeline/layer stats. Evaluation records rejected points (height/slope/splat/spacing/
probability), sampler hints and per-point splat layer/pipeline tags. Ghosts rebuild on
result install, flag toggles and live bounds drags, mark stale while jobs/debounced edits
run, keep the last completed preview and ghost during async evaluation, debounce drag
re-evaluation, enforce overlay/mesh budgets, and clear on preview disable/delete/document
reset. The PCG section exposes per-bounds Bounds/Spacing/Applied/Excluded/Density/Splat
Mask toggles, Show all ghost bounds and a ghost stats readout. Tests cover ghost content/
flags, clipping/rejections, pipeline/layer tints, budgets/determinism, no committed or
preview mutation, drag/debounce and cleanup.

**Landed (2026-12-14):** the shared foundations this plan depends on — the editor-only
`.blevel` sidecar, `Core.Level_Object_ID` and the `Level_Service_ABI` terrain queries, the
editor extension external-undo bridge and map-free preview mode, non-debug layered line and
mesh overlays (0–7), `Asset_ID` plus persistent source on MapDB entities (`ENTITY_ASSETS` in
`.bmap`, preserved by prefab unpack), the public glTF-independent cook API in
`Engine/src/Tools/asset_cook`, `Core/editor_job.odin`, runtime named-socket
attachment/resolution, and the level editor's multi-region terrain, deformation/splat and
graph tooling. PCG lives in `BF_Editor_Level`, not a separate module.

**Landed (2026-12-07):** the Phase 0–1 foundation shared with the level editor
(authoring document, service ABI, undo bridge, `.blevel` sidecar) plus layered line overlays
(0–7).

## 1. Purpose

Give the level editor a procedural content pipeline with UE5-PCG-parity authoring and
runtime feature coverage, adapted to Bifrost's Odin, editor-first architecture:

- author reusable **PCG graph assets**;
- drag one or more **PCG bounds** and graph assets into the level to apply generation in
  individual bounds, with immediate ghost previews;
- build pipelines that sample, filter, route, vary, transform and emit authoring objects or
  assets on terrain, splines, volumes and selections;
- route each object pipeline through terrain splat layers so it applies only to the layers
  it passes through;
- drive placement from **asset type inputs** with variation rules, including
  `BF_Foliage`-generated vegetation and constraint/socket-aware placement;
- preview spacing and exact applied results non-destructively, then commit or bake bounded
  output.

PCG is part of `BF_Editor_Level`. There is no `BF_PCG` module, and no separate runtime PCG
service is planned. Keep the implementation in the level extension package, split into
`PCG_*.odin` files for testability. Do not create a PCG subpackage for v1 and do not design
a module boundary that will not exist.

The plan must avoid assuming a spline authoring model, a batched instance path, a foliage
variation metadata format or a socket authoring/catalog model exist unless the row in §2
says they have landed. Runtime named-socket attachment/resolution, the spline model,
editor socket authoring/rules, cooked `.bvar` foliage variation manifests and merged-mesh
partitioned bake output have landed; full modular socket assembly and entity-less ECS/GPU
batch instancing remain future work.

## 2. What exists and what does not

| Area | Current state | Consequence |
| --- | --- | --- |
| Graph UI | CalcUI `NodeGraph` supports typed ports, node kinds, config values, serialization, copy/paste, reroute, regions, inspector and its own undo. `PCG_Graph.odin` registers the PCG kind and panel; `PCG_Graph_Info_UI.odin` adds the graph metadata editor, validation report browser and live node documentation/preview row. | Reuse it. Do not build a second graph editor. Extend node metadata for categories, parameter exposure, preview hints and documentation. |
| Graph values | `Graph_Value` supports Bool, Int, Float, Vec2, Vec3, Colour and String only. | Point sets, asset sets, surfaces, splines, volumes, meshes and subgraphs must be referenced out-of-band in the PCG data registry keyed by `Graph_Node_ID`. |
| Graph files | Terrain/material/PCG graphs are `.bgraph` text files; PCG graphs save under `assets/graphs/pcg/` with `kind="PCG"`. | Keep `.bgraph` as the source format and register `kind="PCG"` files as the new PCG graph asset type; no separate binary graph format is required. |
| Graph assets | `Core.Asset_Type.PCG_Graph` and `UI_Asset_Kind.PCG_Graph` exist; `.bgraph` `kind="PCG"` files parse shared metadata (version, name, description, source hash, node count, subgraphs, dependencies), register in the asset DB with combined hash/refs and cycle rejection, and are classified/thumbnailed/filtered by `BF_Editor`. Generators persist `graph_asset` plus path fallback; graph-panel parameter authoring/exposure UI and the graph metadata editor landed. | Keep using the shared metadata keys; graph info editing stays on the panel, not the asset DB. |
| PCG kernel | Landed in `PCG.odin` and `PCG_Asset_Pipelines.odin`: deterministic point evaluation, point-set registry, typed heavy pins, per-node stats/diagnostics, Terrain Grid, Spline Points, Height/Slope/Splat filters, Random Transform, Scatter, Spacing/Probability filters, Asset Selection, Asset Type input, Place on Terrain, Splat Layer Route and PCG Output, bounded point counts and commit caps. | Extend this kernel; do not restart it. Add user parameters, subgraphs/control flow and the wider UE5-style node catalog. |
| PCG authoring records | Landed in `.blevel` sections 11/12/17/23/24/29/30: bounds records with `graph_asset`/`graph_path`, shapes (Box/Sphere/Capsule/Spline/Terrain Region), local bounds + transform, seed, parameters, output/runtime policy, partition cell size, asset variant tags, overrides and stable-ID/entity mappings. Legacy flat generator records migrate on load; bounds parameter override editing, dedicated shape handles (including spline width/height and terrain inset), manual override select/transform/variant/delete UI and graph-panel parameter authoring have landed. | Keep the persistence and reconciliation machinery; override transforms are rebased when bounds move/rotate/scale. |
| PCG preview | Phase 11 ghosts build bounds, spacing (grid/discs/spline ticks), bounded XZ density heatmap and applied-output (pipeline/layer-tinted markers, clipped/rejected marks) buffers per bounds on overlay layers 2/2 with budgets, toggles, stale handling and cleanup; previews own the attribute store for the bounds Inspector's per-column stats/sample picker. Textured renderer ghost paths remain optional. | Keep all previews non-destructive and bounded; add a renderer ghost path only if alpha-blended textured ghosts become a requirement. |
| Level document | `BF_MapDB` `.bmap` plus editor-only `.blevel` sidecar (terrain, regions, splat, brushes, splines, PCG, prefabs, decals). `Map_DB_Service_ABI` exposes entity transforms and component/system records. | PCG bounds/instances and graph overrides persist in `.blevel`; commit spawns MapDB entities with `asset_id`/`asset_source`. |
| Terrain | Multi-region heightfields, tiled/paged generation, deformation deltas, splat-layer-id map with names and reserved base layer `0`, physics collider. `Core.Level_Service_ABI` exposes height/normal/splat queries. | Sample terrain directly inside `BF_Editor_Level`. Splat routing reads layer ids and layer names from the same snapshot; base layer means unpainted/any. |
| Splines | Landed `Spline.odin` model and `.blevel` section 10; PCG has a Spline Points sampler and one spline input binding. | Expand spline sampling/frames/workflows; add spline bounds/volume routing after the existing model. |
| Foliage | `BF_Foliage` bakes `.bmodel`/`.bmesh`/skeletal assets from tool-local `.bspecies` presets with deterministic seed streams, Randomize Seed and split trunk/branch variation reuse. Baked models carry named socket nodes and provenance. Bakes emit/merge cooked `.bvar` variation manifests beside model output (combined and split trunk/branch entries). | PCG selects baked assets by `Asset_ID` + source, expands `.bvar` manifests into tagged variant assets (`split`, `part:trunk/branch`, `variant:` and variant tags), and never reads `.bspecies`. Foliage seed semantics match `Rng.odin`. |
| Sockets | Runtime named-socket attach/detach/query/world-transform and editor socket authoring (`Sockets.odin`, `.blevel` section 19, connection rules, UI) landed. Cooked model nodes expose named sockets; PCG snapshots level sockets and `.bmodel` nodes for anchoring and enforces occupancy/connection limits, accept/reject tags, scale bounds and angle limits during placement. Full modular assembly/catalog solving remains deferred. | PCG anchors placements to named level sockets and asset socket nodes with existence diagnostics and rule-based rejections; greedy modular assembly waits for the remaining socket catalog work. |
| Asset Browser/drop | Browser recognizes `.bmodel`, `.bprefab`, `.bgraph` (PCG graphs classified from header as `.PCG_Graph`) and other types. Host places `.bmodel` directly, `.bprefab` and `.PCG_Graph` through the extension drop handler; drag shows a label ghost and calls the drag-hover hook. | Extend drag-hover/applied ghost rendering (Phase 11); route other inputs as they land. |
| Editor extension API | v24: tools, dialogs/log, viewport rect/pointer/active, external gizmo, pick provider, entity ops, sidecar IO, external undo bridge, hotkeys, map-free preview mode, frame/camera, inspector focus, refresh asset browser, viewport press handler, asset drop handler, asset drag handler. | Use these hooks; no host drag-hover addition remains for Phase 10. |
| Preview | Non-debug layered line and mesh overlays (0–7): terrain mesh 0/brush 1, PCG mesh/line 2, foliage 3. | Ghosts use PCG layers with bounded vertex budgets. If translucent textured ghost geometry is required, add a small renderer ghost-preview capability instead of overloading committed entities. |
| Scheduler | `BF_DAG` frame systems plus `Scheduler_Service.parallel_for`, external job/sync nodes and pre-frame hooks; `Core/editor_job.odin` external-node helper landed. | Per-bounds/per-generator jobs run on workers and gate `BF_Editor_Level.PCGStep`; workers never touch level state, MapDB or UI. |
| Instance output | Everything visible is a MapDB entity streamed to ECS/GPU; BF_GPU has ECS/chunk-driven indirect instancing with no entity-less batch source. PCG bake can emit deterministic XZ cell batches (`.bmesh`/`.bmodel` per cell) plus a `.bpcg` text manifest, and runtime code can parse/load/index those batches; bounds records persist editor/runtime policy and partition cell size. | Small commits remain bounded MapDB entities; larger/runtime output uses partitioned generated meshes and `.bpcg` manifests. Entity-less ECS/GPU instance buffers remain a later phase. |
| Asset writers | Public glTF-independent `Tools/asset_cook` (`cook_write_bmesh`, `cook_write_bmodel`/`groups`, `cook_write_bsk`, `cook_write_banim`, quantization/optimization/LOD/meshlets), shared container writer. | PCG bake calls the cook API directly; no writer extraction remains. |

## 3. Architecture

### `BF_Editor_Level` (owner)

Owns:

- PCG graph asset registration, node catalog, evaluators and graph kind.
- PCG bounds objects, graph instances and parameter overrides.
- Input selection (terrain, splat layers, level objects, splines, volumes, generated
  output).
- Asset-type object pipelines, variation rules and foliage/socket handoff.
- Splat-layer routing and terrain sampling.
- Evaluation scheduling inside the level `PostUpdate` system.
- Preview ghost generation, overlays and diagnostics.
- Commit into the level document, bake, manual overrides and reconciliation.

### Internal PCG code (same package)

Keep the algorithms in the `BF_Editor_Level` package for v1, in `PCG_*.odin` files. Do
not create a PCG subpackage or module; the evaluator needs direct access to terrain, splat,
selection, overlays and `.blevel` state. Existing and candidate files:

- `PCG.odin`: point/attribute types, data registry, evaluator, node catalog, deterministic
  RNG, diagnostics.
- `PCG_Graph.odin`: CalcUI graph panel, kind, serialization, graph asset integration.
- `PCG_Generators.odin`: `.blevel` records, jobs, preview state, overlays.
- `PCG_Commit.odin`: overrides, commit hooks, stable-ID reconciliation.
- `PCG_Bake.odin`: merged-asset bake through `Tools/asset_cook`.
- `PCG_Bounds.odin` (new candidate): bounds shapes, transforms, instance records, migration
  from flat generator records, gizmo and drag placement.
- `PCG_Asset_Pipelines.odin` (landed): asset-type input domain, variation rules,
  foliage/socket contract, object-pipeline placement evaluation.
- `PCG_Splat_Routing.odin` (new candidate): layer-mask value, multi-layer/base routing,
  per-pipeline layer stats and invalidation.
- `PCG_Ghosts.odin` (new candidate): bounds/spacing/applied ghost state and overlay
  assembly.
- `PCG_Params.odin` (new candidate): user parameter declarations, instance overrides,
  subgraph interfaces and control-flow typing.

If a pure data-only core becomes useful later, split it then. Do not introduce a
`BF_PCG` module.

### Host and Core changes

- `Core.Asset_Type`: add `PCG_Graph` (and register `.bgraph` files whose header has
  `kind="PCG"` in the asset DB with persistent source and metadata). Keep `.bgraph` text as
  the authoring format; no glTF-style cook step is required.
- `BF_Editor` Asset Browser: recognize PCG graph assets as placeable, show graph
  type badge/thumbnail, dispatch drops to the level extension, and expose drag-hover world
  position (or an equivalent per-frame drop ghost state) so the extension can draw the
  bounds + spacing/applied ghost while dragging. Until hover is available, show the ghost
  immediately on drop and keep the drag preview non-world until then.
- Renderer: prefer existing layered overlay lines/mesh on layer 2 for ghosts. Add a small
  ghost-preview material/pass only if alpha-blended textured asset ghosts are required;
  never render preview ghosts as MapDB entities.
- `BF_Foliage` / socket systems: publish an asset-side contract (baked variant set metadata,
  named sockets, later constraint descriptors) that PCG can consume through `Asset_ID` +
  persistent source; PCG never parses `.bspecies` or socket authoring internals.

### `BF_DAG`

`BF_DAG` schedules registered systems; it does not accept an arbitrary task graph. Use it
as follows:

- Register one `BF_Editor_Level.PCGStep` system at `.PostUpdate`, `.Editor` domain,
  beside `BF_Editor_Level.UiStep`. Order them with `EDITOR_ACCESS_LEVEL_PCG`; the scheduler
  orders by read/write masks, not arbitrary dependencies.
- Inside the step, use `Scheduler_Service.parallel_for` for point batches.
- A system callback receives `rawptr` pointing at
  `Core.Scheduler_System_Context`; cast it to read `worker_id` and `frame`.
- Use the landed `Core/editor_job.odin` helper with one `Editor_Job` per bounds instance
  (or per generator). Each job owns a BF_DAG external node, runs on its own worker, and
  attaches its completion wait to `BF_Editor_Level.PCGStep` with
  `external_wait_for_system_name` from its pre-frame hook. The step runs when all in-flight
  jobs finish; if one slow bounds instance stalls previews, add a small pool of gated step
  systems later.
- The worker must not touch level state, MapDB or UI. Snapshot inputs before starting and
  publish results through a double-buffered handoff that the step consumes.
- Frame-budgeted incremental work is still valid: advance a `PCG_Job` state machine each
  frame and check a cancellation flag between batches.

Do not create one DAG task per point or per node.

## 4. Data model

### Stable IDs

Use the landed `Core.Level_Object_ID`. Do not use `entity_index`, array slots or generated
output order for persistent identity.

```odin
// Engine/src/Core/level_service.odin
Level_Object_ID :: distinct u128
```

Current semantics are a persisted per-document counter. IDs are unique inside one
document, not globally; document that limitation. Derive generated point IDs from **bounds
instance ID**, graph instance ID, node ID, source ID and a stable sample/cell identity. A
deterministic hash is acceptable if collisions are checked. Document which sampling nodes
can preserve IDs when density changes (grid/cell/spline-distance are stable; random/Poisson
may not be). Duplicating a bounds instance creates a new bounds ID (with an optional seed
offset), so its generated points do not collide with the source instance.

When a bounds object or its transform moves, regenerate previews with stable sample/cell
identity relative to the bounds local space where possible so reconciliation can move or
reuse committed entities; seed/manual-override policy for moved bounds must be documented.
Prefer storing manual overrides in bounds-local space so moving/rotating the bounds carries
the overridden placements with it.

### Point data

Do not embed attribute maps in every point. Use columnar/shared attribute sets.

```odin
PCG_Point :: struct {
    id:         Core.Level_Object_ID,
    transform:  Core.Map_DB_Transform,
    bounds:     mth.AABB,
    density:    f32,
    seed:       u64,
    attributes: PCG_Attribute_Set_Index,
    source:     Core.Level_Object_ID,
    flags:      PCG_Point_Flags,
}
```

`PCG_Attribute_Set_Index` indexes a PCG data registry; it is not a raw pointer. Extend the
existing `LEVEL_PCG_POINT` toward this shape (the landed v1 struct already carries position,
rotation, scale, normal, density, seed, source, asset slot, attributes and flags). The
typed attribute schema has landed as `LEVEL_PCG_ATTRIBUTE_STORE` in `PCG_Attributes.odin`:
points store a row index, columns are shared per evaluation (moving into the result) and
subgraphs/loops use the same store. Rich attribute inspector UI beyond the compact schema/
sample debug text remains.

### Pins

CalcUI pin values are scalar/vector/string. Represent heavy data as type strings:

- `point_set` — spatial points with attributes.
- `asset_type` — selected asset descriptor(s) + variation rules (Asset Type input output).
- `object_pipeline` — asset-type-driven placement pipeline carrying candidate placements,
  variation metadata, splat route state and attributes; the object-pipeline domain used by
  placement, variation and splat route/filter nodes.
- `surface`
- `spline`
- `volume`
- `mesh_ref`
- `asset_ref`
- `graph_ref` — subgraph reference.
- `generated_output`

The evaluator stores each node's heavy output in the PCG data registry and passes the
handle through the graph only as metadata or in the evaluator's own map keyed by
`Graph_Node_ID`. Do not put arrays in `Graph_Value`. Filters/transform nodes that make sense
for both domains can accept `point_set` or `object_pipeline` with explicit typed overload
ports or conversion nodes.

### PCG graph asset

A graph is an asset type:

- `Core.Asset_Type.PCG_Graph` with persistent source (`.bgraph`, `kind="PCG"`), asset ID,
  version/hash, display name and optional description; graphs live under
  `assets/graphs/pcg/` (or any asset-root path).
- The file remains CalcUI's `.bgraph` text format with a `kind="PCG"` header; adding a graph
  asset type does not require a new binary container.
- The asset DB entry caches parsed/validated metadata: exposed user parameters, declared
  inputs, referenced subgraphs and asset dependencies (models/foliage assets/textures),
  node catalog version and source hash. A graph edit bumps the hash and invalidates
  instances referencing it.
- A graph asset can be referenced by many bounds instances in many levels and can be used
  as a subgraph by other graph assets. Detect subgraph cycles at load/validation.

### PCG bounds and graph instance

Replace the flat generator-as-level-record UX with draggable bounds objects while reusing
the existing record/persistence machinery:

```odin
PCG_Bounds_Record :: struct {
    id:               Core.Level_Object_ID, // stable bounds instance ID
    name:             string,
    shape:            PCG_Bounds_Shape,     // .Box, .Sphere, .Capsule, .Spline, .Terrain_Region
    local_bounds:     mth.AABB,             // box/capsule base extents
    transform:        Core.Map_DB_Transform, // world placement/rotation/scale
    graph_asset:      Core.Asset_Ref,       // PCG_Graph asset id + type
    graph_source:     string,               // persistent source fallback/resolved path
    graph_version:    u32,
    seed:             u64,
    parameters:       []PCG_Parameter_Value, // per-bounds overrides of exposed graph params
    input_refs:       []PCG_Input_Ref,      // spline/actor/selection bindings when not wired
    output_policy:    PCG_Output_Policy,
    preview_flags:    PCG_Preview_Flags,    // bounds/spacing/applied ghost toggles
    last_source_hash: u64,
    last_status:      PCG_Status,
    overrides:        []PCG_Override,       // keyed by stable point ID, bounds-local
    committed:        []PCG_Committed_Entity,
}
```

A bounds record owns one active graph instance in v1 (the record can later split into a
bounds actor with multiple graph components without changing the file envelope). One level
may contain any number of bounds records referencing the same or different graph assets.
Existing `LEVEL_PCG_GENERATOR` records migrate into bounds records (default box shape from
their AABB, same IDs/assets/committed/overrides); bump the `.blevel` version or add an
additive section preserving old readers.

Bounds shapes:

- **Box**: editable local AABB, world transform/gizmo, rotation and scale; the core PCG
  volume.
- **Sphere / Capsule**: for radial scatter/volume sampling, stored as local shape params.
- **Spline**: references a level spline ID with width/height envelope; uses spline sampling.
- **Terrain Region**: references a terrain region footprint, for landscape-wide generation.
- **Padding / falloff** fields for sampling margin and boundary clipping; `Clip to Bounds`
  is a first-class sampler/route option so graphs can also generate outside bounds when
  explicitly allowed.

`PCG_Preview_Flags`: show bounds ghost, spacing ghost, applied-output ghost, excluded
points, splat mask tint, density, per-layer colors; persisted per bounds instance and
defaulted from graph/editor preferences.

### Splat layer mask

Extend the single-layer splat filter into a first-class route value:

```odin
PCG_Splat_Layer_Mask :: struct {
    // Layer ids are resolved from the level splat layer names at evaluation start so a
    // rename does not silently change the graph. Base (id 0) is a wildcard for any layer.
    layers:     [4]u64, // 256-bit layer-id membership set, ids 1..255
    base_layer: bool,   // true means id 0 (unpainted/any) is included: wildcard behavior
    invert:     bool,   // route points/pipelines outside the mask
}
```

Semantics:

- Selecting **base layer** means "any" (unpainted base texels, and as a wildcard route for
  pipelines that should not be restricted by painted layers).
- Selecting **specific layers** (multiple allowed) matches points whose terrain splat
  texel id is one of those layers.
- Selecting base + specific layers is a union; because base is any, an explicit-only
  filter should leave base off. Provide clear UI modes (Any/Base, Selected Layers,
  Exclude Selected Layers) so the union is unambiguous.
- Layer names come from the level splat layer table; unknown names produce diagnostics and
  resolve to no matches (never silently fall back to base).
- Non-terrain samples (spline/volume/mesh points outside terrain) only match a base/any
  mask; report their layer as base in debug stats.
- Splat revision changes invalidate previews/jobs for bounds referencing splat routing.

### Asset type, variation rules and variation data

```odin
PCG_Asset_Type_Input :: struct {
    id:          Core.Level_Object_ID, // stable pipeline/input identity
    name:        string,
    assets:      []PCG_Asset_Variant,  // Asset_ID + source + weight (baked models)
    variation:   PCG_Variation_Rules,
    placement:   PCG_Placement_Rules,  // align, project, offset, yaw/scale defaults
    constraints: PCG_Constraint_Rules, // optional socket/terrain constraint references
}

PCG_Asset_Variant :: struct {
    asset_id: Core.Asset_ID,
    source:   string,
    weight:   f32,
    tags:     PCG_Tag_Set,
}

PCG_Variation_Rules :: struct {
    seed_stream:     u64, // domain tag mixed with bounds/graph/node/point seed
    pick:            PCG_Variant_Pick, // weighted random, round robin, stable per cell, etc.
    scale_min/max:   [3]f32,
    uniform_scale:   bool,
    yaw_range:       f32,
    pitch_range:     f32,
    roll_range:      f32,
    align_to_surface: bool,
    max_tilt_degrees: f32,
    sink_offset:     f32,
    density_scale:   f32,
    use_foliage_seed_semantics: bool, // match BF_Foliage deterministic stream derivation
    socket_rule:     PCG_Socket_Rule, // named socket anchor/selection, if supplied
}
```

Assets are referenced by `Asset_ID` + persistent source, exactly like model placement.
`BF_Foliage` output remains ordinary baked model/skeletal assets. Variation rules choose
among baked asset variants and per-instance transforms deterministically from the instance
seed; PCG never reads `.bspecies`. When foliage emits cooked variation metadata (a variant
set or asset-declared variation slots), PCG consumes that metadata through the asset
contract. See §9.

### Preview ghost state

Ghost state is transient (not saved in `.blevel` except per-instance preview flags):

```odin
PCG_Ghost_State :: struct {
    bounds_id:     Core.Level_Object_ID,
    bounds_lines:  [dynamic]Core.Overlay_Line_Vertex,
    spacing_lines: [dynamic]Core.Overlay_Line_Vertex,
    applied_mesh:  [dynamic]Core.Overlay_Line_Vertex,
    applied_lines: [dynamic]Core.Overlay_Line_Vertex,
    stats:         PCG_Ghost_Stats, // counts per pipeline/layer, clipped/excluded, budget
    source_hash:   u64,
    dragging:      bool,
}
```

Ghost buffers are separate from committed entities and from the final preview point result;
they are rebuilt when the bounds, graph, inputs or splat revision changes, and cleared when
the bounds is hidden/deselected as configured. Landed in `PCG_Ghosts.odin`
(`LEVEL_PCG_GHOST`/`LEVEL_PCG_GHOST_STATS`) with bounded line/mesh buffers and debounced
stale-result handling.

### Generator records

Persist in `.blevel` and show in the level extension's merged Hierarchy tab; do not create
MapDB anchor entities for bounds or generators. Use the existing sections/structure until
the bounds migration section lands:

```odin
PCG_Generator_Record :: struct {
    id:               Core.Level_Object_ID,
    name:             string,
    graph_path:       string,
    graph_version:    u32,
    input_refs:       []PCG_Input_Ref,
    parameters:       []PCG_Parameter,
    seed:             u64,
    bounds:           mth.AABB,
    have_bounds:      bool,
    output_policy:    PCG_Output_Policy,
    last_source_hash: u64,
    last_status:      PCG_Status,
    overrides:        []PCG_Override,
    committed:        []PCG_Committed_Entity,
}
```

Use a `.blevel` string table for names/paths if the record count grows; add new sections and
bump the container version if existing sections change shape. Keep graph source, preview
ghost output, committed output, manual overrides and baked output as separate concepts.

## 5. Graph model and evaluator

### Graph kind and catalog

Register a `kind="PCG"` graph with CalcUI and a node catalog in `BF_Editor_Level`.
Existing v1 nodes remain compatible; the target full UE5-PCG-style catalog:

- **Inputs / getters**: PCG Bounds (self), Terrain/Landscape, Terrain Splat Layer,
  Spline, Volume, Level Selection/Actors, Asset Type (asset pipeline input), Prefab,
  Graph Parameter, Subgraph Input/Output, Texture/asset reference (later).
- **Sampling**: Terrain Grid, Terrain Scatter, Surface/Mesh Sampler, Spline Points
  (distance/count), Volume Sampler (box/sphere/capsule), Poisson/Dart Throw, Jittered Grid,
  Cluster Scatter, Spline frame sampler, mesh-to-points.
- **Filtering**: multi-layer **Splat Layer Filter** (base wildcard/invert), Height,
  Slope/Normal, Bounds, Density, Distance, Spacing/Self-Pruning, Probability, Attribute,
  Tag, Texture/Layer mask (later), splat route-aware filters.
- **Object pipeline / placement**: Asset Type input, Variation Rules, Splat Layer Route,
  Place on Terrain/Bounds, Align to Surface/Normal, Project to Terrain, Socket/Constraint
  Placement, Select Variation/Weighted Asset Selection, Copy Attributes, per-layer routing.
- **Transform**: Set/Copy transform, Random T/R/S, Align to surface/spline, Project,
  Jitter, Offset, Scale by density, Rotate to normal.
- **Distribution / selection**: weighted asset selection, scatter, cluster, grid, spline
  distribution, asset-pipeline splat route fan-out.
- **Combine / control flow**: Merge/Union, Difference, Intersection, Copy Points, Branch,
  Switch/Select, bounded Loop/For Each, Subgraph, Reroute, Comment/Region (UI).
- **Output**: PCG Output / Placement Output, Commit point set (bounded), Spawn MapDB entity
  (bounded), Bake asset, batch instance output (future), Emit spline (later), Debug output.
- **Debug**: Point/attribute inspector, count/stat output, spacing-guide hint node.

Do not emulate UE5 Blueprint/HLSL authoring; use native Odin PCG nodes and subgraph assets.
Node metadata includes category, description, pin types, config schema, **user-parameter**
exposure, spacing-guide hints (sampler spacing/min-spacing/radius) and preview-cost hints.

Landed control flow: `Branch` (`Condition` bool) and `Switch` (`Index` int, `Case 0`..
`Case 3` plus `Default`) select lazily between typed inputs and evaluate only the chosen
input. `For Loop` mirrors a referenced `.bgraph` subgraph interface, evaluates it up to
32 iterations with a varied seed and implicit `Iteration`/`Loop Count` parameters, merges
its outputs with stable per-iteration point IDs and shares a 256-iteration budget across
nested loops.

Landed point attributes: `Set Attribute` (`Name`/`Type` plus constant or deterministic
random `Min`/`Max` values) and `Attribute Filter` (`Name`/`Type`/`Comparison`/`Value`)
operate on a columnar store in `PCG_Attributes.odin`; unknown/missing/mismatched
attributes are diagnostics and dropped points record `.Attribute` rejections.

Landed second-wave catalog: `Cluster Scatter` (cluster centers, per-cluster radius,
terrain sampling, min spacing and point budget logging), `Spline Points` `Mode`
(`Distance`/`Count` with `Count`), `Bounds Filter` (padding/invert), `Distance Filter`
(nearest `Reference` point range with spatial hash and invert), `Tag Filter`
(pipeline/layer tags with `-1` wildcards), `Align to Surface` (terrain normal sample,
optional projection/offset, max tilt, yaw preservation), `Rotate to Normal`, `Scale by
Density`, `Copy Transform` (stable-ID matched reference transforms with unmatched
drop/rejection), `Spacing Guide` (pass-through disc hint for ghosts) and `Placement
`Placement Output` (object-pipeline output sink accepted alongside `PCG Output`). Validation
reports invalid cluster/spline/spacing/distance settings; rejection reasons gained
`Distance`, `Tag` and `Transform`; `tests_pcg_node_catalog.odin` covers catalog
registration, determinism, filter/transform semantics, placement output, spacing hints
and validation.

Landed mesh sampling: `Surface Sampler` area-weighted deterministic triangle
sampling over cooked `.bmodel`/`.bmesh` assets (`Count` or area-derived
`Spacing`, `Seed`, `Offset`, optional `Align to Normal`, spacing-guide disc
hint) and `Mesh to Points` vertex conversion with optional `Merge Vertices`
welding; both resolve `Asset` sources against the worker-snapshotted asset root,
and dependency file content hashes feed the graph source hash.

### Object pipeline and Asset Type semantics

An object pipeline is the branch that starts at an **Asset Type** input node:

1. `Asset Type` input selects one or more baked assets (e.g. a foliage `.bmodel` variant
   set) and exposes variation rules. Its output pin is `asset_type`.
2. A placement node (`Place on Terrain/Bounds`, `Scatter Objects`, `Spline Objects`) turns
   `asset_type` + spatial context (bounds/terrain/points) into `object_pipeline`
   placements, evaluating sampling inside the applied PCG bounds.
3. The pipeline passes through filters, **Splat Layer Route/Filter** nodes, variation
   rules, transforms and constraint/socket nodes. Nodes apply per-placement/per-point as
   appropriate; splat routing checks the layer at each placement's terrain location.
4. An output node (`Placement Output`, `Commit`, `Bake`, `Debug`) consumes the pipeline and
   emits ghost placements / committed entities / baked geometry according to policy.

The graph panel presents each Asset Type branch as a named object pipeline with its own
color/label, branch-level counts and per-layer stats. A pipeline can also accept a
`point_set` from existing samplers as its placement source, so the existing point workflow
(terrain grid → filters → output) remains supported; equivalently, an `object_pipeline` can
be converted to/from points for filters/transforms. Keep type checks explicit and reject
connections with a reason.

### Splat layer routing

The splat route is part of the object pipeline, not a special-case hidden filter:

- `Splat Layer Filter` accepts `point_set` or `object_pipeline`, a `PCG_Splat_Layer_Mask`
  (multiple layers + base wildcard + invert) and passes only placements whose terrain splat
  layer is in the mask. Base layer means any/unpainted.
- `Splat Layer Route` is a fan-out node that splits a pipeline by layer into named outputs
  (e.g. Grass pipeline, Rock pipeline, Path pipeline), each output connected to its own
  asset type/variation/output branch. Routed pipelines carry their layer tag so preview
  ghosts and diagnostics can color/partition by layer.
- Each draggable object pipeline in the graph can be routed through one or more splat layer
  filters/routes. A pipeline with no splat route applies on any/base by default.
- Layer selection uses the level's current splat layer names; layer names/ids are resolved
  to ids at job start. Provide a UI layer picker listing the level's named layers + Base
  (Any), multi-select, and an exclude mode.
- Per-layer/pipeline counts appear in the pipeline inspector and preview stats; splat edits
  bump the splat revision and invalidate affected jobs. Unknown layers and missing splat
  data are diagnostics, not silent passes.
- Keep base-layer semantics consistent: base is the unpainted/default texel id `0`; a
  base-inclusive mask acts as "any" for pipelines not restricted to painted layers.

### Editable constants and user parameters

Use the same pattern as the terrain and material graphs: every node constant is a
`Graph_Config_Entry` with a default `Graph_Value`, so CalcUI draws it in the node body and
the Inspector edits it. Do not hide constants behind unconnected pins only.

- Supported `Graph_Value` kinds: Bool, Int, Float, Vec2, Vec3, Colour, String.
- Use `hidden_in_body` for long asset paths or other values that would widen the node.
- Use `preview` + `preview_size` for thumbnails, e.g. the selected model's texture.
- Never put point sets, spline data, asset lists, splat masks or mesh arrays in
  `Graph_Value`; expose those through typed heavy pins or the graph asset's parameter
  metadata.
- Expose selected node constants as **graph parameters / user parameters** (name, type,
  default, category, description) so each bounds instance can override them without
  duplicating the graph asset. Instance overrides are keyed by stable parameter ID/name,
  validated on load and editable in the bounds Inspector.
- Landed format: `.bgraph` metadata declares float parameters as
  `meta key="parameter:Name" value="<default>"` (or `param:Name`) with optional
  `parameter:Name.min`, `parameter:Name.max` and `parameter:Name.description` keys. Node
  config strings `$Name` or `${Name}` bind to the resolved parameter value during
  evaluation; unknown references are diagnostics. Bounds overrides are validated against
  the declarations, clamped to the declared range, unknown/invalid names are reported and
  remain clearable/resettable from the bounds Inspector. The graph panel authors
  declarations (`Parameters...` picker and Name/Default/Min/Max/Description editor rows)
  and exposes selected node scalar configs (`Expose Config...`), rewriting `$Name`
  references on rename; edits are undo-wrapped and validated by graph validation.

Register a `PCG Graph` tool keyed `pcg_graph`, dock it as a `.Center` tab like the terrain
graph, and save graphs under `assets/graphs/pcg/`. Opening a graph asset from the Asset
Browser or a bounds Inspector focuses this panel. Graph-level settings include default
seed, preview defaults, parameter declarations, description and graph version. The graph
panel exposes a `Graph Info...` editor for display name/description/version (undo-wrapped),
a live node documentation/preview readout and a persistent validation report browser
(`Prev`/`Next`/`Select`/`Close`) alongside parameter authoring.

### Type checking

Use `node_graph_set_connection_policy` and a type-compatibility callback, following
`Graph.odin` and `Material_Graph.odin`. Represent structured types with strings and
validate conversions explicitly. Add the object-pipeline/asset-type conversions and
subgraph interface type substitution. Reject invalid connections with a reason shown on
the pin/graph inspector; reject cycles and subgraph cycles.

Landed subgraph interface format: `.bgraph` metadata keys `interface:input:<Name>` and
`interface:output:<Name>` carry the pin type (`point_set`, `object_pipeline`,
`asset_type`). A `PCG Subgraph` node exposes those pins with that type; inside the
subgraph asset, `Subgraph Input`/`Subgraph Output` nodes select the matching interface
port by their `Name` config and carry data through their `Value` pin. Node evaluation
binds interface inputs to the calling graph's wires, shares point-set/asset-type
registries, and propagates declared subgraph parameter defaults with outer same-name
parameters overriding them.

### Evaluation

Pipeline per bounds instance/graph:

1. Resolve the graph asset (by `Asset_ID` + source), validate text/version/parameters.
2. Resolve parameters, instance overrides, input references, bounds shape/transform,
   splat-layer names and asset dependencies.
3. Build a dependency order from graph wires (including subgraphs).
4. Evaluate nodes into the PCG data registry, including asset-type/object pipelines and
   splat routes.
5. Validate outputs and collect diagnostics, per-node stats and per-pipeline/per-layer
   counts.
6. Publish ghost/preview output or committed/baked output; never mix ghost and committed.

Graph evaluation must be deterministic:

- Seed each node from `bounds_id`/`graph_seed`, `node_id`, `source_id`,
  variation-stream tag and point/cell identity.
- Never consume one global RNG sequence that depends on unrelated points.
- Keep worker execution order from changing results.
- Variation rules use the deterministic stream contract documented for `BF_Foliage`
  (`Rng.odin` style hash-combine streams) when `use_foliage_seed_semantics` is set so a
  given seed/bounds/point produces repeatable foliage picks and transforms.

### Scheduling and cancellation

- Evaluate inside the level PCG system, not from widget callbacks.
- Split point loops by contiguous ranges or spatial tiles and run them with
  `parallel_for`.
- Keep a `cancel_requested` flag and check it between batches.
- Store per-node timings, counts and error messages for the graph inspector and terminal.
- Use one `Editor_Job` per bounds instance/generator, each with its own external node
  gating `BF_Editor_Level.PCGStep`. The worker snapshots inputs (terrain, splat, spline,
  bounds, assets, parameters, graph text) and publishes results through a double-buffered
  handoff; it must not touch level state, MapDB or UI.
- Debounce/coalesce graph/bounds drags so live ghosts update at a bounded rate; keep the
  last completed preview/ghost visible while a new job runs and mark it stale.
- For incremental work, save a `PCG_Job` state in the extension and advance it each frame.

## 6. Graph assets, bounds and level UX

### Drag-and-apply flow

1. The Asset Browser lists PCG graph assets (`.bgraph`, `kind="PCG"`) with a graph badge
   and optional thumbnail/description.
2. Dragging a graph asset toward the viewport shows a world-space **drop ghost**: a
   translucent/wireframe bounds box at the hit terrain position with the graph's spacing
   guide and, when a cached preview is available, applied ghost placements. If the host
   hover hook is not yet available, the drag shows the browser label and creates the bounds
   with an immediate ghost on drop.
3. Dropping creates a new `PCG_Bounds_Record` at the drop point (terrain-snapped if
   available), assigns the graph asset, selects it in the merged Hierarchy and opens the
   bounds Inspector. Generation queues immediately; the ghost updates when the job
   finishes.
4. Dragging an existing bounds transforms it (gizmo), scaling/rotating shape and live
   regenerating its ghost/preview with debouncing. Moving a bounds does not auto-commit;
   committed reconciliation happens on explicit Commit or policy-driven apply.
5. Existing levels may have multiple bounds records and multiple different graph assets;
   the same graph asset can be instanced many times with independent seeds, bounds,
   parameters and overrides.

Also support placing an empty PCG bounds via a tool/menu and assigning a graph asset in the
Inspector, duplicating a bounds (new ID, same graph, optional seed offset), and dragging a
graph asset onto a selected bounds to swap its graph.

### Bounds Inspector and level integration

The bounds object appears in the merged level Hierarchy tab under a PCG/Bounds group (no
MapDB anchor entity). Its Inspector exposes UE5-PCG-style controls:

- Name, graph asset picker (with "Edit Graph" opening `pcg_graph`), bounds shape, transform
  and padding/falloff, seed, terrain/spline/actor input bindings.
- Graph parameters exposed by the asset with per-bounds overrides and reset-to-default.
- Splat route summary: layers used by each object pipeline, resolved layer names, missing
  layers warning.
- Preview toggles (Bounds / Spacing / Applied ghost / Excluded / Density / Splat masks),
  per-bounds preview visibility ("eye"), ghost opacity/sample budget where supported.
- Output policy (Preview Only, Commit Entities, Bake Assets) and generation trigger
  (Manual, On Bounds Change, On Graph Change, On Terrain/Splat Change, On Load for runtime
  later).
- Status: last status, source hash, point/pipeline/layer counts, timings, errors, Cancel,
  Generate Selected / Generate All / Clean.
- Override list (manual transforms/replacements keyed by stable point ID) with clear and
  rebase actions.
- Multiple selection: transform selected bounds together, duplicate/delete/generate, and
  copy/paste parameters between bounds.

Undo/redo covers creating/deleting/duplicating bounds, graph assignment, transform edits,
shape edits, parameter overrides, preview visibility, output policy and commit operations
via the existing external undo bridge.

### Generation triggers and invalidation

- **Manual**: explicit Generate button.
- **On Bounds Change**: debounced job when dragging/editing a bounds.
- **On Graph Change**: editing the graph asset or its referenced subgraphs/assets bumps
  source hash and schedules affected bounds.
- **On Terrain/Splat Change**: terrain height/splat revision changes invalidate affected
  bounds; first version re-evaluates the entire bounds (spatial tiling later).
- **On Load / Runtime**: editor-only preview on load; runtime execution remains opt-in
  future work.
- Cancel superseded jobs per bounds ID; never let an older job overwrite a newer result
  (compare source hash/generation token on install).

## 7. Preview ghosts and debug visualization

### Ghost modes

Ghost rendering is non-destructive and uses the PCG overlay layers (line/mesh layer 2,
with bounded buffers) plus optional renderer ghost-preview capability:

- **Bounds ghost**: dashed/translucent box/sphere/capsule/spline envelope at the bounds
  transform, with label showing graph asset name, bounds ID, seed and status. Shown for the
  selected bounds (and optionally all visible bounds).
- **Spacing ghost**: visualizes the sampling layout before/alongside the applied result:
  - grid/lattice lines or tick markers at the sampler spacing/jitter;
  - min-spacing radius discs/circles for Scatter/Poisson/Spacing/Self-Pruning nodes;
  - spline distance/count tick frames along a spline;
  - per-node sampler spacing hints come from node metadata/config; if a graph has several
    samplers, show the selected bounds' primary sampler or all sampler guides with distinct
    colors, bounded by an overlay budget.
  - While the user drags/scales a bounds, the spacing ghost updates interactively even
    before the full graph job completes.
- **Applied-output ghost**: draws what the graph will actually place inside the bounds:
  - ghost placements (transparent/wireframe/proxy geometry, or dimmed preview meshes) at
    the exact evaluated transforms, variation-chosen asset variants and orientations;
  - color/tint or labels by object pipeline and splat layer;
  - excluded/clipped points and points that failed splat/filter routes shown as dim
    crosses/discs when the corresponding debug toggle is on;
  - per-pipeline and per-layer counts and a "ghost vs committed" distinction.
  - Respect a ghost vertex/instance budget (reuse existing preview budgets); when the
    bounds has too many placements, subsample display deterministically and show "showing
    N of M".
- **Debug modes**: density heatmap, attribute inspector at points, splat layer tint/overlay,
  spline sample frames, missing-input diagnostics and node-error markers. Selecting a
  point/bounds shows source ID, seed, pipeline, splat layer and attribute values.

### Ghost behavior and performance

- Preview must never mutate committed output or spawn MapDB entities. Commit/Apply is
  explicit (or policy-driven with confirmation), and committed outputs are clearly
  distinguished from ghosts.
- Ghosts update on bounds/graph/parameter/splat changes via the debounced job; the last
  finished ghost stays visible during drag with a stale marker if needed.
- Only selected bounds (plus any explicitly pinned ghost bounds) render full applied/
  spacing ghosts by default to keep frame cost bounded; `Show All Bounds` can render
  wireframe bounds only or budgeted ghosts.
- Ghost buffers are cleared when the level closes/resets, the bounds is hidden/deleted, or
  preview is disabled; no stale ghost geometry may leak.
- If alpha-blended textured asset ghosts are desired, add a renderer preview ghost path
  (instanced transform buffer/material) as separate renderer work; line/mesh overlay ghost
  proxies are the v1 fallback.

## 8. Inputs, terrain and splines

### Terrain and splat layers

Terrain sampling stays direct inside `BF_Editor_Level` using the terrain and splat
snapshots already captured for jobs. Splat data includes texels, width/height, layer names
and a revision; the snapshot is worker-owned, so workers never read live terrain.

Initial and expanded terrain operations:

- height/normal sampling at bounds/point positions;
- terrain grid and scatter sampling;
- height/slope/normal filters;
- splat layer read + multi-layer/base-wildcard filter/route (§5);
- density/slope/splat weight masks (later), including generated world masks
  (canopy cover, moisture, dryness, understory, forest-site density, drainage/
  bank/flow) when the world-generation source lands (reference below);
- terrain region bounds and clip-to-bounds behavior.

### World-generation reference: terrain and placement (SmartImposter, MIT — adopt selectively)

SmartImposter (`src/erosion.rs`, `src/world.rs`, `src/biome.rs`, `src/globe/*.rs`)
is a standalone deterministic terrain/forest generator. Take its algorithms as
the reference for a future terrain-generation source and the masks/river data
PCG consumes; keep `BF_Editor_Level`/`BF_MapDB` as terrain owners and PCG graphs
as the authoring/placement path. Do not move the simulation into PCG graphs or
make biome presets an authoritative world store.

**Terrain generation (offline/editor source, not a runtime PCG node):**
- Coarse grid uplift + implicit stream-power erosion (Braun & Willett 2013;
  Cordonnier et al. 2016): priority-flood from the sea edge (Barnes et al. 2014)
  gives receivers + downstream-first order and drainage area `A`; each iteration
  solves `h[c] = ((h[c] + dt*U) + f*h[parent]) / (1 + f)` with
  `f = dt*Kc*K*A^m/dist` (`dt=12`, `kk=0.035`, `m=0.45`), plus hillslope
  diffusion `kd=0.02`, then rescales to max height. Cache keyed by
  version/resolution/extent.
- Rivers: cells with `A >= river_area` (12e6 m² default) trace receiver chains
  between junctions into Chaikin-smoothed polylines; width
  `1.2*(A/1e6)^0.45` clamped 3..45 m; level from the priority-flood spill;
  never rises downstream; tributary widths kept to the mouth. Real DEM mode
  (`from_heights`, GLO-30/ETOPO) runs the same drainage/river extraction without
  erosion.
- Fine terrain: graded grid (3 m cells within ±2048 m, geometric growth to
  200–300 m out to ±60 km), eroded heightfield sampled bicubically + small-scale
  ridged/fbm detail, carved river floodplains/banks, water surface + bed depth +
  bank/flow attributes and Earth-curvature drop `d²/2R`.
- For Bifrost: expose as a deterministic terrain source/tool producing the
  heightfield plus derived masks (drainage, wetness, slope, altitude, bank,
  flow, river polylines) with the cache key above; feed the terrain, splat
  layers, PCG terrain inputs and spline inputs. No runtime simulation and no
  second world store.

**Biome and placement rules (reference behaviours for world-gen/PCG):**
- Biome preset: 6 ecological roles (shade-tolerant climax, wet-ground, edge
  pioneer, clonal groves, understory tree, other) filled with species; forest
  cover, riparian width/start, tree spacing and scale; shrubs/forest plants with
  weight + habitat (Open/Edge/Under); grasses with class (Moist/Dry/Wet/Tall) +
  weight; layer covers; rocks/deadwood; 12 ground slots mapped to surface
  scans; dry tint/bias, wet scale, altitude shift, default sun/haze/exposure.
  Eight presets + snow. Species found by catalog name and skipped when absent.
- Canopy by seed-dispersal succession: founder pairs, ~10 generations (~150
  years); per-species habit (dispersal distance, seeds, shade tolerance,
  spacing, lifespan, maturity); site suitability from biome fields; crowd/
  shade filters; windthrow gaps; age-weighted variant choice (older = larger).
  Pure function of terrain + biome + radius + code hash, cached.
- Scatter layers: jittered grids (shrubs 3.4 m, plants 2.1 m, grass 2.3 m,
  boulders 5 m, deadwood 7 m); per-cell hash for jitter/roll; separate spatial
  hash for outer thinning so radius changes do not reshuffle the centre;
  vegetation weights from canopy cover/wetness/dryness/edge (understory
  `cover^1.3 * moisture`, open/edge formulas), grass Moist/Dry/Wet/Tall shares;
  boulders in fbm fields + steep slopes; deadwood under canopy; slope alignment,
  sink offset, deterministic order independent of worker count.
- Masks: near ground mask over ±2048 m at 2 m texels (R canopy cover, G
  moisture, B dryness, A understory); far mask over ±60 km (cover, moisture,
  dryness, forest-site density); optional grass-length map (under crowns, in
  hollows/rough patches) for lawn/grass LODs.
- Tile-level placement (globe): jittered candidates (5.5 m spacing), keep
  probability = landcover tree fraction (or sub-biome scatter × open), clumped
  groves; species from biome tables weighted by contour-aligned fields
  (70–260 m), altitude, wetness, cool-facing slopes; desert oasis rule along
  water; per-tree deterministic hash; fields evaluated on a coarse grid and
  interpolated; per-tile caps and deterministic tile seeds.
- Adopt the invariant that all placement is a pure deterministic function of
  (world/terrain version, biome/mix, seed, cell ID) and exposes masks/river
  splines to PCG; PCG graphs then stay declarative and authorable.

**Do not take:** Quixel/Fab scan assets, RT/path-tracing assumptions,
hard-coded biome presets as a replacement for PCG graphs, or the simulation as
a runtime system inside BF_ECS/BF_MapDB.

### Splines

The spline model has landed (`Spline.odin`, `.blevel` section 10, PCG spline input binding,
Spline Points sampler). Because PCG lives in the same package, it calls the spline sampling
code directly; do not copy spline data or add a Core service entry until a second extension
consumes it.

Spline operations:

- read control points/tangents/closed/space/width/roll/tags;
- sample by fixed distance or count;
- produce a local frame `(position, tangent, normal, binormal)`;
- spline bounds/envelope and repeated mesh placement.

Workflows: fence/rail/wall placement, road/path props, pipes/cables/conduits, vegetation
along edges, landscape masks. Do not add spline output nodes until the spline model has
stable output IDs and persistence (sampling model is landed; output emission remains later).

### Volume, selection and prefab inputs

- Volume inputs: bounds shape/volume sampling from level bounds and explicit volumes.
- Level selection/actor inputs: reference selected/level objects by stable `Level_Object_ID`
  (MapDB entities or authoring objects), snapshot transforms for workers, resolve asset IDs
  and source.
- Prefab inputs: reference landed prefab instances/assets where useful for placement or
  bounds; do not confuse placement output with prefab unpack.

## 9. Asset type inputs, variation, foliage and sockets

### Asset Type input

`Asset Type` is a first-class graph input node the user adds to a pipeline. It exposes an
asset picker (model/foliage/skeletal assets by `Asset_ID` + source), optional variant list
with weights/tags, and variation-rule editing. The node's `asset_type` output is routed
through placement nodes, filters, splat routes, variation nodes and an output node, so the
user authors the complete **draggable object pipeline** from asset type to placement. A
graph may contain several Asset Type inputs, each becoming its own named object pipeline
branch with its own splat layer routing, variation and output policy.

Placement of an asset type pipeline on terrain is bounded by the applied PCG bounds:
- `Place on Terrain/Bounds` derives candidate placements from terrain/bounds sampling and
  clips to the bounds;
- `Scatter Objects`/`Spline Objects` combine an asset type with scatter/spline sampling;
- transforms align to terrain normals, project to terrain, jitter, scale by density and
  apply variation rules;
- the output emits ghost placements for preview and bounded commit/bake output on apply.

### Variation rules

Variation rules are deterministic per-instance choices bound to an asset type/pipeline:

- weighted variant pick (including round-robin/stable-cell modes), weighted by tags/seed;
- transform variation: yaw/pitch/roll ranges, uniform/non-uniform scale ranges, align to
  surface with max tilt, sink/offset, project to terrain;
- density/scale coupling, palette/material/attribute overrides (later);
- per-variant tag filtering and splat/terrain-aware selection where configured;
- all randomness derived from a documented deterministic stream:
  `hash(bounds_id, graph_seed, node_id, asset_input_id, point/cell_id, rule_tag)`.
  Worker order must not affect picks or transforms;
- edits to bounds seed/parameters or graph rules re-evaluate deterministically and
  reconcile by stable instance ID.

Manual overrides capture an instance's transform/variant key by stable ID and survive
regeneration per policy; moving the bounds carries bounds-local overrides.

### Foliage handoff

`BF_Foliage` owns species presets (`.bspecies`), growth/branch randomization and baked
assets. It does not place vegetation in the level. The handoff contract:

- `BF_Foliage` continues to bake ordinary `.bmodel`/`.bmesh` (and skeletal) assets; these
  are selected by PCG by `Asset_ID` + persistent source.
- To let PCG "randomly set foliage" with the foliage tool's randomization semantics, add a
  cooked asset-side variation descriptor (metadata in the generated asset or a small
  variation-set/manifest asset) that lists available baked variants and their stable
  variant IDs/seed tags. PCG's `use_foliage_seed_semantics` / variation picker reads that
  descriptor (never `.bspecies`) and chooses per-instance variants deterministically using
  the same seed-stream derivation contract as `BF_Foliage`'s `Rng.odin` (combine seed with
  stable variant/instance IDs, independent streams for parts).
- Split trunk/branch assets are separate baked assets; a variation descriptor can identify
  them as a set for reuse without making species a PCG concept.
- Until cooked variation metadata lands, PCG treats each baked `.bmodel` as a single
  variant; users can list multiple manually-assigned variant assets with weights in the
  Asset Type input. This is the v1 fallback, not the final foliage-randomization contract.
- `BF_Foliage` still does not depend on PCG; PCG consumes only the cooked asset/metadata
  and never parses species files.

### Constraint and socket model

Placement can be constrained/anchored using the asset/socket contract:

- Built-in terrain/surface constraints are always available: align to normal, keep inside
  bounds, minimum spacing/self-pruning, project to terrain, slope/height limits, and
  optional surface offset.
- Asset-side sockets: models can expose named sockets (e.g. via cooked model nodes /
  `Cook_Model_Node`; runtime named-socket query APIs are landed). The Asset Type/variation
  rules can select a named socket as an anchor or align a placement's socket to a terrain/
  parent socket with offset/rotation constraints, validating socket existence and reporting
  missing sockets.
- The full **constraint socket model** (socket authoring data, socket catalog,
  compatibility/connection rules, occupancy/clearance, modular assembly/attachment
  descriptors) has not landed. Define the PCG rule/interface now (constraint references,
  socket names, offsets, acceptance/rejection sampling and diagnostics) and implement
  compatibility/occupancy/attachment solving in Phase 8/13 only after the socket
  authoring/catalog model lands. Do not embed socket rules in PCG or invent an incompatible
  socket catalog.
- Constraint failures must drop the placement with a counted reason diagnostic and appear
  in ghost/debug output (e.g. rejected by socket/slope/spacing).

## 10. Persistent output, commit, bake and runtime

### Ownership and reconciliation

- Store bounds/generator records in `.blevel`; they are authoring objects, not MapDB
  anchors.
- Show bounds/generators in the merged Hierarchy tab and edit them in the PCG details
  panel.
- Keep `graph_path`/graph source relative to the project or asset root, under
  `assets/graphs/pcg/` (or asset-root graph paths); graph asset IDs come from the asset DB.
- Keep parameter overrides and manual overrides keyed by stable IDs; store manual
  overrides bounds-local so moving a bounds carries them.
- Persist a stable-ID ↔ committed entity mapping in `.blevel`; validate entity indices on
  load because MapDB recycles them.
- Record last evaluated source hash (graph, parameters, bounds, seed, terrain/splat/spline
  revisions, asset dependency hashes) so unchanged inputs skip work.
- On regeneration reconcile by stable ID: preserve pinned items, preserve valid manual
  transforms/replacements, remove stale items only under explicit output policy, report
  conflicts when a source change invalidates an override.

### Commit

Current safe commit paths:

- Small bounded sets (`LEVEL_PCG_COMMIT_CAP` and editor entity budget): create MapDB
  entities through MapDB/editor APIs with `asset_id` and `asset_source`, persist stable-ID
  ↔ entity mapping in `.blevel`, include the chosen variant asset and transform.
- Larger/runtime sets: bake generated merged-mesh output directly through the landed public
  cook API. Setting `partition_cell_size > 0` on a bounds emits deterministic XZ cell
  batches (one `.bmesh`/`.bmodel` pair per cell) plus a `.bpcg` text manifest that runtime
  code can parse/load/index; `runtime_policy` persists editor-only vs runtime intent.

Do not silently create thousands of MapDB entities. The ECS/GPU path is one entity per
instance with a finite entity budget; entity indices are recycled and must never be the
persistent identity.

### Bake

The glTF-independent cook API has landed (`Tools/asset_cook`, shared container writer,
quantization/optimization/LOD/meshlets); PCG bake (`PCG_Bake.odin`) merges instanced
source geometry through it to `.bmesh` + `.bmodel`, honors variant assets and
object-pipeline output, and supports deterministic XZ partitioned batches with `.bpcg`
manifests when `partition_cell_size > 0`. Keep baking explicit and separate from
preview/ghost.

### Runtime, streaming and partitioning

- Keep authoring provenance out of runtime packages.
- Use instancing for repeated static geometry when an entity-less runtime representation
  exists; the current BF_GPU indirect path is ECS/chunk-driven. Partitioned
  generated-mesh batches and `.bpcg` manifest loading/indexing have landed, and
  `PCG_Runtime.odin` now exposes deterministic entity-less
  `LEVEL_PCG_RUNTIME_INSTANCES` flat instance batches (with cell lookup and manifest
  version validation) for a GPU instance buffer or future ECS batch component.
- Treat runtime graph execution as opt-in and future work: editor-time generation and
  bake remain the default. Bounds persist `runtime_policy` (`Editor_Only`,
  `Bake_For_Runtime`, `Runtime_Opt_In`) and `partition_cell_size`; load budgets and
  cell-local regeneration can consume the `.bpcg` manifest.

## 11. Incremental generation and caching

First version:

- Cache per bounds instance by graph text/asset hash, parameter values, seed, bounds shape/
  transform and input revisions (terrain, splat, spline, asset dependencies, subgraphs).
- Re-evaluate the whole graph when the hash changes; debounce drag/parameter edits.
- Keep per-node output caches only if they are cheap to invalidate correctly.
- Cancel superseded jobs and install results only when their token/hash matches.

Later:

- Add spatial tiles and node locality declarations (`point_local`,
  `neighborhood_dependent`, `global`, `stateful`).
- Invalidate only affected tiles for spline/terrain/splat edits; partition ghost/preview
  and eventually runtime output spatially.
- Do not implement fine-grained caching before the basic evaluator is deterministic and
  tested.

Landed in Phase 9: `PCG_Spatial.odin` declares node locality
(`point_local`/`neighborhood_dependent`/`global`/`stateful`), builds deterministic
spatial tile indexes for preview/ghost queries and keeps a per-source tile cache that
rebuilds only tiles intersecting an edited region. Previews own a spatial index and
ghosts report tile counts; runtime instance batches partition output by the same XZ
cells.

## 12. Diagnostics

Graph panel:

- typed pins and rejected connections with reasons,
- per-node status, timings, output counts and per-pipeline/per-layer counts, plus the
  graph panel's live selected-node documentation/preview readout, validation report
  browser and control tooltips,
- warnings/errors for missing inputs, unknown splat layer names, missing sockets/assets,
  subgraph cycles, parameter type mismatches,
- input resolution failures and cancellation state,
- node debug views / attribute display.

Bounds Inspector / viewport:

- bounds ID/name, graph asset, seed, status and source hash,
- generated points/placements, IDs, normals/bounds, density/attribute visualization where
  affordable,
- selected asset/variant, splat layer tint and per-pipeline colors,
- spacing guide and applied ghost stats (shown vs total, clipped, rejected by filter/splat/
  socket/spacing),
- diagnostics for missing inputs, graph load errors, missing variant/socket metadata and
  budget truncation.

Every node should report why it dropped or rejected input.

## 13. Implementation phases

### Phase 0 — Decisions

- PCG is owned by `BF_Editor_Level` in the same package; no separate module or subpackage.
- `.blevel` is the editor-only bounds/generator-record store, including stable-ID ↔
  committed entity mapping and overrides.
- Bounds/generators appear in the merged level Hierarchy tab; no MapDB anchor entities.
- One `Editor_Job` per bounds instance/generator.
- Add PCG tests to the `BF_Editor_Level` test package; the package is already listed in
  `Project/rbs/test_runner.odin`.
- Graph assets use `Asset_Type.PCG_Graph` and `.bgraph` text source (`kind="PCG"`); no new
  binary graph format.
- Ghosts are non-destructive preview output; commit/bake are explicit or policy-driven.

### Phase 1 — Graph foundation [landed v1]

- [done] PCG graph kind, `pcg_graph` tool panel and node catalog.
- [done] Editable node constants via `Graph_Config_Entry` (node body + Inspector).
- [done] Typed scalar/structured connections and validation.
- [done] Data registry for point sets/references.
- [done] Deterministic RNG and graph save/load under `assets/graphs/pcg/` + diagnostics.
- Remaining: user parameters/graph parameters, subgraph assets/interfaces, expanded node
  metadata (categories, spacing hints, preview cost), full UE5-style catalog (§5).

### Phase 2 — Point and spatial data [landed v1]

- [done] Point/attribute storage, terrain/spline inputs, sampling/filter/transform nodes,
  bounds and density visualization basics.
- [done] Bounding-box `Volume Grid` sampling, `Level Sockets` sampler, `Merge Points`/
  `Difference`/`Intersect` set operations, `Density Filter`, `Transform Points`,
  `Project to Terrain`, explicit point-set/object-pipeline conversion nodes, cooked mesh
  `Surface Sampler`/`Mesh to Points`, and the typed columnar attribute store with
  `Set Attribute` / `Attribute Filter` nodes plus node/preview attribute debug text.
- [done] Per-sampler stable-ID policy: `LEVEL_PCG_SAMPLER_HINT.id_stable` marks grid/
  spline/mesh/socket/scatter/cluster samplers whose point IDs survive unrelated count/
  density changes; scatter uses attempt identity and cluster uses cluster/point identity
  so growing counts preserves earlier point IDs.
- Remaining (hardening): spatial index/tiling for spacing/cluster, tile-local caching.

### Phase 3 — Generator records and preview [landed v1]

- [done] `.blevel` generator records and extras/overrides sections.
- [done] Merged Hierarchy rows and PCG details panel basics.
- [done] Parameter overrides/selection, line/mesh preview layers, `EDITOR_ACCESS_LEVEL_PCG`
  ordering and per-generator `Editor_Job` gating, status/source-hash tracking.
- [done] Debug density heatmap ghost (bounded XZ cells, density stats, `.Density` toggle).
- [done] Dedicated bounds shape handles (`level_pcg_bounds_adjust_shape_handle`/
  `level_pcg_bounds_handle_text`) wired to the panel for box extents, sphere radius,
  capsule radius/half-height, spline width/height and terrain-region inset margin.
- [done] Multi-bounds copy/paste, multi-select duplicate/delete and undo-many landed in Phase 9 (`level_pcg_copy_selected_generators`/`level_pcg_paste_clipboard_generators`, `Ctrl+Alt+C`/`Ctrl+Alt+V`).

### Phase 4 — Distribution and bounded commit [landed v1]

- [done] Asset/model selection by `Asset_ID` + source, scatter/cluster/spacing basics, small
  committed MapDB entity output with `.blevel` stable-ID mapping, stable IDs and basic
  reconciliation, asset bake through `Tools/asset_cook`.
- [done] Asset Type input pipeline domain, variation rules and explicit Commit Generator UX
  landed in Phase 13; larger/runtime output uses generated partitioned bake batches in
  Phase 7.
- Remaining: prefab/actor placement integration.

### Phase 5 — Spline workflows [landed v1]

- [done] Spline model/persistence, spline input binding, Spline Points distance and count
  sampling with local frames/orientation, spline bounds/envelope.
- [done] Repeated object placement and spline distribution via `Place on Terrain`
  `Spline` method (plus cluster placement method).
- [done] Spline sampler reports stable IDs (`id_stable`), so spline output reconciles by
  stable ID like other samplers.

### Phase 6 — Foliage distribution [landed v1]

- [done] `BF_Foliage` species authoring, deterministic seed streams, split trunk/branch
  variation reuse, baked model output; PCG can distribute baked assets via generator model
  asset lists.
- [done] Asset Type foliage variation rules, foliage seed-semantics stream selection, splat
  layer routing and socket anchoring for vegetation pipelines.
- [done] Cooked `.bvar` variation-set manifest emitted/merged by `BF_Foliage` bakes
  (`Shared/Asset_Formats/foliage_variants.odin`, `BF_Foliage/Variants_Manifest.odin`); PCG
  asset addition detects `.bvar` and expands combined variants or split trunk/branch parts
  into tagged model assets while persisting tags in `.blevel` section 29.
- Remaining: per-point variation verification metadata.

### Phase 7 — Baking and runtime [landed v1]

- [done] glTF-independent cook API/shared container writer; PCG bake merge to
  `.bmesh`/`.bmodel`.
- [done] Generated merged-mesh output for larger/runtime sets: setting
  `partition_cell_size` groups points into deterministic XZ cells, bakes one
  `.bmesh`/`.bmodel` pair per cell and writes a `.bpcg` text manifest.
- [done] `PCG_Runtime.odin` parses/loads `.bpcg` manifests and indexes batches by cell or
  world position; bounds persist `runtime_policy` (`Editor_Only`/`Bake_For_Runtime`/
  `Runtime_Opt_In`) and `partition_cell_size` in `.blevel` section 30.
- Remaining (future): entity-less ECS/GPU instance-buffer batching.

### Phase 8 — Sockets and buildings (future)

- [done] Socket authoring/rules landed (`Sockets.odin`/`Sockets_UI.odin`), and PCG
  placement enforces named-socket anchors plus occupancy/connection limits, accept/reject
  tags, scale bounds and orientation limits with `.Socket` rejections and diagnostics.
- [done] Full socket catalog/compatibility checks, constraint descriptors and bounded
  greedy modular assembly with partial-failure diagnostics landed in Phase 9
  (`PCG_Assembly.odin`). Domain-specific room/building recipes remain graph content
  composed from the assembly API.

### Phase 9 — Hardening [landed]

- [done] Spatial index/tiles, node locality declarations and partial tile-cache
  invalidation (`PCG_Spatial.odin`); previews store a spatial tile index and ghosts
  report tile counts.
- [done] Large-level budgets (`LEVEL_PCG_MAX_GENERATORS`, existing point/commit/loop/
  ghost budgets) and spatial/runtime instance build benchmarks.
- [done] Cancellation/recovery and superseded-job handling remain covered by the
  existing job stack and regression suite; serialization migration now covers
  `.bpcg` manifest version validation (v1 accepted, future/zero rejected) alongside
  `.blevel` legacy bounds migration.
- [done] Regression tests for spatial tiles, runtime instances, variation metadata,
  assembly/catalog/constraints, multi-select clipboard/undo and budgets
  (`tests_pcg_hardening.odin`).

### Phase 10 — PCG graph asset type and drivable bounds [landed v1]

- [done] `Core.Asset_Type.PCG_Graph`, `UI_Asset_Kind.PCG_Graph`, `Asset_Record`
  source hash/version metadata and shared `.bgraph` metadata parser (kind/version/name/
  description/hash/node count/subgraphs/dependencies with string unescaping).
- [done] `BF_Editor` browser header-based PCG graph classification, Graphs filter,
  node-graph thumbnail, placeable/drop dispatch, drag-hover hook (API v24) and drop
  position extraction; extension `set_asset_drop_handler`/`set_asset_drag_handler`
  handle `.bgraph` drops and draw the bounds drag ghost.
- [done] Bounds shapes Box/Sphere/Capsule/Spline/Terrain Region with local AABB +
  transform world AABB, gizmo edits, duplicate/delete, name/seed/shape controls, status
  display, Hierarchy "PCG Bounds" group, `.blevel` section 23 persistence and legacy
  generator migration.
- [done] Dedicated shape handles for box/sphere/capsule/spline width-height and terrain
  territory inset margin, wired to the bounds panel (`Adjust Handle`).
- [done] Multiple bounds and multiple graph assets per level; graph asset DB
  registration with subgraph/dependency refs, combined hash and cycle rejection;
  generation source hash includes graph and parameter hashes; graph-change scan/refresh
  re-evaluates all referencing bounds; undo/redo coverage for bounds edits.
- [done] Bounds multi-select beyond the active record landed in Phase 9 (multi
  duplicate/delete/copy/paste). Graph parameter override UI and reset landed in Phase 14.

### Phase 11 — Ghost previews (spacing and applied output) [landed v1]

- [done] Ghost state/overlay assembly on PCG layers with bounds ghost (box/sphere/capsule/
  spline/terrain region), spacing guides (grid lattice, min-spacing discs, spline ticks
  from sampler metadata), bounded XZ density heatmap and applied-output ghost
  (pipeline/splat-layer tint, clipped and rejected marks, deterministic subsampling and
  per-pipeline/layer stats).
- [done] Interactive debounced updates during bounds drag/scale and stale-result handling,
  keeping the last completed preview/ghost while jobs run; overlay/mesh budgets, per-bounds
  Bounds/Spacing/Applied/Excluded/Density/Splat Mask toggles, Show all ghost bounds, stats
  readout and cleanup on preview disable/delete/document reset.
- [done] Ghosts stay separate from committed entities; tests cover ghost content, flags,
  bounds clipping, rejected marks, pipeline/layer tints, budgets/determinism, no mutation
  of committed/preview state, drag/debounce and cleanup.
- [done] Richer attribute inspector UI (bounds panel attribute picker with per-column
  stats/sample) and preview-persisted attribute store; density cells/count are included in
  ghost stats text.
- Remaining (optional): renderer ghost-preview path only if alpha-blended textured ghosts
  are required; line/mesh overlay proxies remain the v1 fallback, so this is deferred
  rather than blocking plan completion.

### Phase 12 — Splat layer routing [landed v1]

- [done] `LEVEL_PCG_SPLAT_LAYER_MASK` (256-bit layer membership, base wildcard, invert)
  with layer names resolved from the worker terrain snapshot, unknown-layer diagnostics and
  non-terrain matches restricted to base/any masks; splat sampling now reports points outside
  the terrain footprint as non-terrain.
- [done] Splat Filter multi-layer Mode (Any / Base, Selected Layers, Exclude Selected
  Layers) with legacy single `Layer`/`.slayer` asset compatibility, point_set/object_pipeline
  type compatibility and missing-splat-data diagnostics.
- [done] Splat Layer Route fan-out with named layer outputs generated from the level splat
  table (Base plus material layers), per-output pipeline/layer tags, deterministic routing,
  unknown-output diagnostics, graph-panel Splat Mask layer picker and route-pin sync on
  layer renames/add/delete.
- [done] Splat revision (paint, layer add/delete/fill/rename) feeds the source hash for
  splat-routing graphs and the level PCG step re-evaluates only affected bounds; ghost stats
  text shows per-pipeline/layer counts.
- [done] Tests cover base wildcard, multiple selected layers, exclude mode, unknown layers,
  non-terrain/missing splat data, route fan-out pipeline/layer isolation and counts, unknown
  route outputs and renamed-layer revision invalidation (non-splat bounds stay untouched).
- Remaining: per-pipeline object branches/attributes consume route outputs once the Phase 13
  object-pipeline domain lands; duplicate layer-name labels route to the first matching slot.

### Phase 13 — Asset Type inputs, variation rules and foliage/socket handoff [landed v1]

- [done] Asset Type input node (`asset_type` pin domain with filtering, weighted /
  round-robin / stable-cell pick modes, variation ranges, align-to-surface with max tilt,
  sink offset, density scale, foliage seed semantics and anchor socket) and Place on
  Terrain (object-pipeline output from bounds Scatter/Grid, input points or level sockets,
  bounds/slope/project constraints); existing point-set workflows remain compatible.
- [done] Deterministic variation picks/transforms, variant override slots persisted in
  `.blevel` section 24, asset/socket hashes in the source hash, and ghost variant counts
  with variant marker tinting.
- [done] Cooked `.bmodel` metadata probe (named socket nodes and `BF_Foliage` provenance)
  and level socket snapshots in worker job requests; PCG never opens `.bspecies`;
  manual variant lists remain the fallback when no manifest is present.
- [done] Cooked `.bvar` variation manifests emitted by `BF_Foliage`, merged across bakes,
  expanded on PCG model-asset add, and tags persisted in `.blevel` section 29; asset tags
  feed the Asset Type variant filter.
- [done] Named-socket level and asset anchoring with existence diagnostics; terrain/surface
  constraints (bounds, max slope, project to terrain).
- [done] Socket rule checking/occupancy during placement: connection limits, accept/reject
  tags, scale ranges and orientation limits produce `.Socket` rejections and diagnostics;
  Asset Type config exposes `Enforce Socket Rules`.
- [done] Manual override operations `select`/`translate`/`rotate`/`scale`/`replace
  variant`/`delete`, bounds-transform override rebasing and panel UI wiring.
- Remaining (future): full socket catalog/compatibility solving and modular assembly;
  graph panel per-pipeline inspector beyond ghost stats; per-point variation verification
  metadata.

### Phase 14 — UE5 graph UX parity and node catalog expansion [landed]

- [done] Graph/user parameters: `.bgraph` metadata declarations (`parameter:Name` default
  plus optional `.min`/`.max`/`.description`), `$Name`/`${Name}` node config binding during
  evaluation with unknown-reference diagnostics, per-bounds override validation/clamping
  with unknown/invalid override reporting, bounds Inspector status + name/value fields +
  Set Parameter / Reset Parameters controls with undo and re-evaluation, and cached graph
  metadata (display name, description, node/dependency counts, version) shown in the graph
  status. Tests cover metadata parsing, resolve/clamp/invalid/reset, cache metadata and
  end-to-end parameter-bound evaluation (including missing-reference failure).
- [done] Subgraph assets with typed interfaces, cycle rejection and open UX:
  `interface:input:<Name>`/`interface:output:<Name>` `.bgraph` metadata, shared metadata
  input/output port lists, dynamic `PCG Subgraph` pins, `Subgraph Input`/`Subgraph
  Output` nodes, nested deterministic evaluation with parameter binding, missing/
  unconnected/unknown-type diagnostics, runtime cycle and nesting rejection, recursive
  subgraph snapshot in worker job requests, panel double-click open/Back history and
  interface status, plus `tests_pcg_subgraphs.odin` coverage.
- [done] Subgraph inline expansion: `PCG_Subgraphs.odin` adds
  `level_pcg_subgraph_inline_node`, replacing a selected `PCG Subgraph` node with the
  referenced graph's internal nodes/configs/ports/wires, splicing interface wires
  directly (including input-to-output passthrough), rebasing nested relative `.bgraph`
  references, carrying child parameter declarations into the parent when not already
  declared (outer declarations win), and rolling the parent back from a snapshot on
  failure. The graph panel exposes toolbar and Inspector `Inline Subgraph` actions under
  graph undo; `For Loop` nodes, missing references/files, missing pins, unconnected
  outputs and undeclared input passthroughs are diagnosed. `tests_pcg_subgraphs.odin`
  covers expansion equivalence, passthrough, parameter carry-over/override precedence,
  error diagnostics and rollback.
- [done] Expanded node catalog, graph validation and node debug stats:
  `PCG_Node_Library.odin` adds `Volume Grid`, `Level Sockets`, `Merge Points` (stable-ID
  dedup), `Difference`/`Intersect` (spatial proximity), `Density Filter`,
  `Transform Points` (offset/rotation/scale/density), `Project to Terrain` (offset/align),
  explicit `To Point Set`/`To Object Pipeline` conversions and `Debug Tag`.
  `PCG_Validation.odin` adds pure graph validation (unknown node types/parameters,
  unconnected required inputs, pin type mismatches, missing/duplicate outputs, cycles,
  unreachable nodes, subgraph output roots) with a graph-panel Validate toolbar action
  and log summary; evaluation rejects mismatched wire types before running. Previews
  persist per-node evaluation stats/diagnostics, the bounds panel shows node debug text
  and the graph inspector exposes a Node Stats action. Tests cover catalog registration,
  sampler/set/filter/transform/conversion/debug determinism, validation rules/types and
  preview debug round-trip.
- [done] Control flow: `Branch`/`Switch` lazy input selection with config constants,
  bounded `For Loop` subgraph iteration (clamped iterations, shared iteration budget,
  varied iteration seeds, implicit `Iteration`/`Loop Count` parameters, stable merged
  output IDs, reused subgraph interface/pin sync and double-click open) plus validation
  rules and `tests_pcg_control_flow.odin` coverage.
- [done] Point attribute schema, nodes and debug views: `PCG_Attributes.odin` adds a
  columnar shared `LEVEL_PCG_ATTRIBUTE_STORE` (`Bool`/`Int`/`Float`/`Vec3` definitions,
  per-row columns, row 0 default, copy-on-write row forks) moved into the eval result and
  shared by filters/transforms/set operations/subgraphs/loops. `Set Attribute` writes
  constants or deterministic per-point random values (`Randomize`, `Min`/`Max`) with
  type-conflict diagnostics; `Attribute Filter` compares scalar/Bool/Vec3-magnitude
  attributes via `Comparison`/`Value` with missing/mismatch/unknown-comparison
  diagnostics and `.Attribute` rejections. Per-node stats and previews carry compact
  attribute schema/sample text (`attribute_text`), the graph Node Stats action and bounds
  node debug readout surface it, validation checks `Name`/`Type`/`Comparison`, and
  `tests_pcg_attributes.odin` covers the store, catalog, deterministic set/filter,
  debug text, transform/merge preservation, diagnostics and validation.
- [done] Second-wave node catalog expansion: `PCG_Node_Library.odin` adds
  `Cluster Scatter`, `Spline Points` count mode, `Bounds Filter`, `Distance Filter`,
  `Tag Filter`, `Align to Surface`, `Rotate to Normal`, `Scale by Density`,
  `Copy Transform`, `Spacing Guide` and `Placement Output` (accepted alongside
  `PCG Output` by evaluation/validation). Rejection kinds gain `Distance`/`Tag`/
  `Transform`, and validation checks cluster/spline/spacing/distance configuration.
  `tests_pcg_node_catalog.odin` covers registration, deterministic sampling/filtering/
  transforms, placement output, spacing hints and validation.
- [done] Graph-panel parameter authoring and exposure: `PCG_Parameters.odin` adds
  deterministic metadata definition reads, name/value/range validation, replace/remove
  with stale suffix cleanup, unique-name generation, bool/int/float config exposure and
  `$Name` reference rewriting on rename. `PCG_Graph_Parameters_UI.odin` adds the
  `Parameters...`/`Expose Config...` pickers and undo-wrapped editor rows
  (Name/Default/Min/Max/Description, Save/Delete/Cancel) with live parameter summary
  status. `PCG_Validation.odin` reports invalid names, non-finite values, inverted
  ranges and empty metadata keys. `tests_pcg_parameters.odin` covers metadata authoring,
  conflicts/failed-edit atomicity, unique names, expose binding/evaluation, rename
  reference rewriting, delete diagnostics, save/parse round-trip and validation.
- [done] Mesh sampling: `PCG_Mesh_Sampling.odin` adds `Surface Sampler`
  (deterministic area-weighted cooked model/mesh triangle sampling with
  `Count`/`Spacing` modes, `Seed`, normal `Offset`, `Align to Normal` and a
  spacing-guide disc hint) and `Mesh to Points` (cooked vertex conversion with
  `Merge Vertices`, `Offset`, `Align to Normal`). Both resolve relative
  `Asset` sources against the asset root captured in worker job requests;
  graph dependency files are content-hashed into the source hash; validation
  reports missing sources, unknown modes and invalid count/spacing; tests
  (`tests_pcg_mesh_sampling.odin`) cover catalog/validation, determinism,
  offsets/alignment, merging, dependency hashing and generator asset-root
  resolution.
- [done] Graph editing quality-of-life: `PCG_Graph_Info.odin` adds graph metadata
  read/write/summary and node documentation/live-preview text helpers;
  `PCG_Graph_Info_UI.odin` adds the undo-wrapped `Graph Info...` editor
  (`Name`/`Version`/`Description`), the persistent validation report browser
  (`Prev`/`Next`/`Select`/`Close` with node selection + framing), the always-visible
  selected-node documentation/live preview row and panel control tooltips.
  `PCG_Validation.odin` adds `level_pcg_validation_issue_label`; tests
  (`tests_pcg_graph_editing.odin`) cover metadata round-trip/alias/errors, summary/docs/
  live preview text and validation issue labels.
- [done] Catalog gap nodes: `Layer Mask` (terrain splat multi-layer mask density
  scaling/drop), `Texture Mask` (cooked `.btex` channel threshold sampling via the
  worker asset root, density scaling/drop, config-ref dependency hashing), `Commit
  Output`/`Bake Output` sinks (policy-driven caps and name overrides carried through
  previews into commit/bake, unified output detection and required-input validation),
  and `Place on Terrain` `Spline`/`Clusters` distribution methods.
- [done] Richer attribute inspector: previews own a cloned attribute store; the bounds
  Inspector adds an attribute picker and per-column `n/min/avg/max/sample` readout
  (`level_pcg_attribute_store_inspector_text`).
- [done] End-to-end tests and benchmarks (`tests_pcg_e2e.odin`): graph asset -> bounds ->
  terrain/splat snapshot -> asset pipeline variation -> ghost -> commit -> bake and
  evaluator/ghost timing checks.
- [done] Post-v1 §15 items landed in Phase 9: entity-less runtime instance batches,
  socket catalog/constraint descriptors and bounded greedy modular assembly, bounds
  multi-select copy/paste, spatial tile index/caching and per-point variation
  verification metadata. Earlier §15 items (partitioned/streaming bake output, cooked
  foliage variation manifests, socket occupancy rules, dedicated spline/terrain handles,
  stable-ID policy/override rebasing, manual override UI operations) landed earlier.
  Remaining: only the optional renderer alpha-blended ghost path.

## 14. Acceptance criteria

- PCG graphs round-trip through `.bgraph` with typed connections and node constants editable
  in the node body and Inspector; graph assets are addressable via `Asset_Type.PCG_Graph`
  with persistent source/asset IDs and browser discoverability.
- Invalid connections, subgraph cycles and unknown splat layers/sockets are rejected with a
  reason.
- Dragging a PCG graph asset into the level creates a PCG bounds instance; multiple bounds
  and multiple graph assets can coexist in a level; duplicating/transforming/deleting bounds
  works with undo/redo and independent seeds/parameters.
- Preview ghosts show bounds, sampling spacing guides and the graph's applied placements/
  variations within the bounds, update on edits/drag, and never mutate committed output.
- Each object pipeline can be routed through splat layers with a multi-layer mask (multiple
  layers, base = any/unpainted, include/exclude); only matching terrain layers pass; layer
  names resolve from the level; splat edits invalidate affected results; per-pipeline/layer
  counts are visible.
- An Asset Type input with variation rules routes through placement/filter/splat/transform
  nodes and places assets procedurally on terrain inside the applied bounds; identical
  inputs/seeds produce identical picks/transforms regardless of worker order.
- Foliage distribution consumes baked `BF_Foliage` assets and (when available) asset-side
  variation metadata using the shared deterministic seed semantics; PCG has no species
  concept and never reads `.bspecies`.
- Constraint/socket placement interface and diagnostics are defined and terrain/surface
  constraints work; full socket compatibility/occupancy waits for the socket authoring/
  catalog model and no PCG code path depends on nonexistent data.
- Point attributes are typed (`Bool`/`Int`/`Float`/`Vec3`), stored columnar/shared with
  per-point row indexes, survive filters/transforms/merges/subgraphs/loops, and report
  missing/mismatched/unknown attribute diagnostics plus `.Attribute` rejections; node and
  preview debug text shows the schema and a sample value.
- Identical inputs and seeds produce identical outputs regardless of worker order; stable
  generated IDs survive unrelated graph changes and document which samplers cannot preserve
  IDs when density changes.
- Bounds/generator records, graph asset references, overrides and stable-ID ↔ committed
  entity mappings persist in `.blevel`; bounds appear in the Hierarchy tab without MapDB
  anchor entities.
- Commit does not create unbounded MapDB entities and preserves `Asset_ID` plus source;
  bake calls the cook API directly; preview does not mutate committed output and uses
  non-debug layered preview slots.
- Spline sampling calls the level extension's canonical spline code directly.
- One `Editor_Job` runs per bounds instance/generator and gates `BF_Editor_Level.PCGStep`
  through its external node; workers do not touch level/MapDB/UI state; superseded jobs
  cannot overwrite newer results.
- If the world-generation terrain source is added (§8 reference), identical
  (algorithm version, resolution, extent, seed, params) inputs produce identical
  heightfields, drainage/river polylines and masks; derived masks are exposed as
  PCG terrain inputs and no PCG graph node depends on live terrain state.
- Full UE5-style UX coverage: bounds shapes/gizmo/Inspector, multi-bounds actions, preview/
  debug toggles, graph asset drag/drop with ghost, user parameter overrides, graph editing
  and diagnostics, per-pipeline/layer stats, generation triggers/invalidation, and bounded
  budgets.

## 15. Decisions locked and remaining

Locked:

1. PCG is part of `BF_Editor_Level` in the same package; there is no `BF_PCG` module or
   PCG subpackage for v1.
2. PCG graphs are an asset type (`Core.Asset_Type.PCG_Graph`) backed by `.bgraph` source
   (`kind="PCG"`); multiple graph assets and multiple bounds instances per level are
   allowed. `BF_Editor` routes graph drops to the level extension.
3. Bounds/generator records, graph references, overrides and stable-ID ↔ entity mappings
   live in the editor-only `.blevel` sidecar; bounds/generators show via the merged level
   Hierarchy tab; no MapDB anchor entities.
4. Bounds instances are the primary level authoring object; one active graph instance per
   bounds in v1 (extensible to multiple components later); existing generator records
   migrate.
5. Preview ghosts (bounds, spacing guides and applied output) are non-destructive,
   layered-overlay/preview output; commit/bake are explicit/policy-driven.
6. Splat routing is part of object pipelines: multi-layer mask, base layer means
   any/unpainted, include/exclude, layer-name resolution and invalidation.
7. Asset Type inputs drive object pipelines with variation rules; assets are referenced by
   `Asset_ID` + source; `BF_Foliage` owns species and PCG consumes baked assets/metadata.
8. One `Editor_Job` per bounds instance/generator, each using its own BF_DAG external node
   and shared `Core/editor_job.odin` helper.
9. Preview meshes/ghosts use the non-debug layered preview ABI, not the terrain triangle
   slot.
10. PCG asset selection uses `Asset_ID` plus persistent source; MapDB entity descriptors
    carry both and `.bmap` persists them in `ENTITY_ASSETS`.
11. Graph parameter declarations live in `.bgraph` metadata (`parameter:Name` + optional
    `.min`/`.max`/`.description`); node config strings `$Name`/`${Name}` bind to resolved
    values. Bounds overrides are validated/clamped at edit and evaluation time, with unknown
    or invalid overrides reported rather than applied.
12. Subgraph interfaces live in `.bgraph` metadata (`interface:input:<Name>` /
    `interface:output:<Name>` with `point_set`/`object_pipeline`/`asset_type` values).
    `PCG Subgraph` pins mirror the interface; `Subgraph Input`/`Subgraph Output` nodes
    select ports by `Name`; worker requests carry recursively collected subgraph texts;
    missing, unconnected, invalid-type, over-nested and cyclic subgraphs are diagnostics.
13. Control flow uses node config constants and lazy port evaluation: `Branch` has
    `Condition` (bool) with `True`/`False` inputs and outputs; `Switch` has `Index` (int)
    with `Case 0`..`Case 3` plus `Default` inputs/outputs (out-of-range uses `Default`);
    untaken inputs are never evaluated. `For Loop` evaluates a referenced subgraph up to
    32 iterations with a per-iteration seed and implicit `Iteration`/`Loop Count`
    parameters, merges interface outputs with stable per-iteration IDs and shares a
    256-iteration budget across nested loops.

Post-v1 status:

1. [done] Entity-less batched runtime instance representation (`PCG_Runtime.odin`
   `LEVEL_PCG_RUNTIME_INSTANCES` flat instance batches with deterministic cell batches
   and lookup; GPU/ECS consumers upload the flat buffer without per-entity objects).
2. [done] Full socket compatibility/catalog, constraint descriptors and bounded greedy
   modular assembly (`PCG_Assembly.odin`); editor socket authoring, connection rules,
   named anchoring and occupancy/rule checks landed earlier.
3. [done] Bounds multi-select copy/paste, spatial tile/index caching and per-point
   variation verification metadata (Phase 9; `PCG_Spatial.odin`, clipboard helpers,
   variation flags/hash/verification and ghost stats).
4. Optional/deferred: renderer ghost-preview capability for alpha-blended textured
   ghosts beyond line/mesh overlay proxies (not required for v1).
5. Optional/deferred: world-generation terrain source (uplift + stream-power
   erosion, priority-flood drainage, river polylines, biome/scatter masks) as a
   deterministic terrain tool feeding heightfields/splats/PCG masks/splines
   (reference in §8; SmartImposter, MIT). No runtime simulation and no second
   world store.
