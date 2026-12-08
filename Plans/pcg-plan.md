# Bifrost Procedural Content Generation (PCG) — Repository-Aligned Plan

**Project:** Bifrost Engine
**Primary language:** Odin
**Owner:** `Engine/src/Extensions/BF_Editor_Level` (extension) for authoring and evaluation
**Host editor:** `Engine/src/Modules/BF_Editor`
**Graph UI:** `BF_UI` + vendored CalcUI `NodeGraph`
**Status:** revised against the current repository.
**Landed (2026-12-07):** only the Phase 0–1 foundation shared with the level editor
(authoring document, service ABI, undo bridge, `.blevel` sidecar) plus layered line overlays
(0–7). No PCG graph execution, node families or generator objects are implemented yet; PCG
lives in `BF_Editor_Level`, not a separate module.

## 1. Purpose

Give the level editor a procedural content pipeline: sample space, filter, distribute,
transform and emit authoring objects or assets.

PCG is part of `BF_Editor_Level`. There is no `BF_PCG` module, and no separate runtime
PCG service is planned. Keep the implementation in the level extension package, split
into `PCG_*.odin` files for testability. Do not create a PCG subpackage for v1 and do not
design a module boundary that will not exist.

The plan must still avoid assuming sockets, splines or a batched instance path exist.

## 2. What exists and what does not

| Area | Current state | Consequence |
| --- | --- | --- |
| Graph UI | CalcUI `NodeGraph` supports typed ports, node kinds, config values, serialization, copy/paste, reroute, regions, inspector and its own undo. | Reuse it. Do not build a second graph editor. |
| Graph values | `Graph_Value` supports Bool, Int, Float, Vec2, Vec3, Colour and String only. | Point sets, surfaces, splines and meshes must be referenced out-of-band, not stored in pin values. |
| Graph files | Terrain/material graphs are `.bgraph` text files saved beside the project or asset root. | PCG graphs can use the same file format and `kind="PCG"`. |
| Graph evaluation | `Graph.odin` has a per-node evaluator switch for the terrain scalar graph. | PCG needs a node registry with evaluators and a data registry, not one giant switch. |
| Level document | MapDB `.bmap` entities only. Terrain/splat/brush data live in extension globals and persist in the editor-only `.blevel` sidecar. | Generator records persist in the editor-only `.blevel` sidecar. |
| MapDB entity assets | `Map_DB_Entity_Desc` / `Info` carry a model source, not an `Asset_ID`; prefab unpack drops the prefab's `asset_id`. | Add `Asset_ID` plus persistent source to the entity boundary before PCG treats asset references as IDs. |
| Terrain | `LEVEL_TERRAIN`, grid mesh, sculpt/splat. | PCG can sample it directly inside `BF_Editor_Level`. |
| Splines | Do not exist. | Add the spline model before spline sampling nodes. |
| Foliage | No foliage tool yet. | `BF_Foliage` authors vegetation; PCG distributes its baked assets. |
| Sockets | Do not exist. | Defer socket nodes and modular assembly. |
| Scheduler | `BF_DAG` is a frame system scheduler. `Core/Scheduler_Service` exposes `parallel_for`, external job/sync nodes (`external_create/signal/reset/wait_for_system_name`) and pre-frame hooks. | Long jobs run on their own worker and attach to a PCG step through the external-node API; work is not submitted into the frame DAG itself. |
| Preview | Layered line buffers (`overlay_layer_lines_set`, 0–7) plus one global triangle buffer. The triangle path is terrain-specific, terrain-material-aware and compiled only in `ODIN_DEBUG`. | Preview points in a dedicated line layer. The locked preview path is a non-debug layered preview mesh, not the terrain slot. |
| Instance output | Everything visible is a MapDB entity streamed to ECS/GPU. BF_GPU has indirect instancing, but it is ECS/chunk-driven and has no entity-less batch source. | Committing one entity per generated point does not scale; a batch instance source is separate work. |
| Asset writers | Private to `Tools/asset_converter` and coupled to glTF conversion types. | Baking generated assets needs a glTF-independent public cook API. |

## 3. Architecture

### `BF_Editor_Level` (owner)

Owns:

- PCG graph kind, node catalog and evaluators.
- PCG generator records and parameter overrides.
- Input selection (terrain, level objects, splines, volumes, generated output).
- Evaluation scheduling inside the level `PostUpdate` system.
- Preview overlays and diagnostics.
- Commit into the level document.
- Manual overrides and reconciliation.

### Internal PCG code (same package)

Keep the algorithms in the `BF_Editor_Level` package for v1, in `PCG_*.odin` files. Do
not create a PCG subpackage or module; the evaluator needs direct access to terrain,
selection, overlays and `.blevel` state. Candidate files:

- `PCG_Data.odin`: point/attribute types and registries.
- `PCG_Nodes.odin`: node catalog and evaluator registry.
- `PCG_Graph.odin`: CalcUI graph panel, kind and serialization.
- `PCG_Generators.odin`: `.blevel` records, overrides and commit.

If a pure data-only core becomes useful later, split it then. Do not introduce a
`BF_PCG` module.

### `BF_DAG`

`BF_DAG` schedules registered systems; it does not accept an arbitrary task graph. Use it
as follows:

- Register one `BF_Editor_Level.PCGStep` system at `.PostUpdate`, `.Editor` domain,
  beside `BF_Editor_Level.UiStep`. Order them with a new `EDITOR_ACCESS_LEVEL_PCG` access
  mask; the scheduler orders by read/write masks, not arbitrary dependencies.
- Inside the step, use `Scheduler_Service.parallel_for` for point batches.
- A system callback receives `rawptr` pointing at
  `Core.Scheduler_System_Context`; cast it to read `worker_id` and `frame`.
- Use one `Editor_Job` per generator. Each job owns a BF_DAG external node, runs on its own
  worker, and attaches its completion wait to `BF_Editor_Level.PCGStep` with
  `external_wait_for_system_name` from its pre-frame hook. The step runs when all in-flight
  generator jobs finish; if one slow generator stalls previews, add a small pool of gated
  step systems later.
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
document, not globally; document that limitation. Derive generated point IDs from
generator ID, node ID, source ID and a stable sample/cell identity. A deterministic hash
is acceptable if collisions are checked. Document which sampling nodes can preserve IDs
when density changes (grid/cell/spline-distance are stable; random/Poisson may not be).

### Point data

Do not embed attribute maps in every point. Use a columnar or shared attribute set.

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

`PCG_Attribute_Set_Index` indexes a PCG data registry. It is not a raw pointer.

### Pins

CalcUI pin values are scalar/vector/string. Represent heavy data as type strings:

- `point_set`
- `surface`
- `spline`
- `volume`
- `mesh_ref`
- `asset_ref`
- `generated_output`

The evaluator stores each node's heavy output in the PCG data registry and passes the
handle through the graph only as metadata or in the evaluator's own map keyed by
`Graph_Node_ID`. Do not try to put a `[]PCG_Point` into `Graph_Value`.

### Generator records

Persist in `.blevel` and show in the level extension's merged Hierarchy tab; do not
create MapDB anchor entities for generators.

```odin
PCG_Generator_Record :: struct {
    id:              Core.Level_Object_ID,
    name:            string,
    graph_path:      string,
    graph_version:   u32,
    input_refs:      []PCG_Input_Ref,
    parameters:      []PCG_Parameter,
    seed:            u64,
    bounds:          mth.AABB,
    have_bounds:     bool,
    output_policy:   PCG_Output_Policy,
    last_source_hash: u64,
    last_status:     PCG_Status,
    overrides:       []PCG_Override,
    committed:       []PCG_Committed_Entity,
}

PCG_Committed_Entity :: struct {
    stable_id:    Core.Level_Object_ID,
    entity_index: u32, // live MapDB reference; validate on load, never persistent identity
}
```

Use a `.blevel` string table for names/paths if the record count grows; add it as a new
section and bump the container version if the existing sections change shape.

Keep generator source, preview output, committed output, manual overrides and baked
output as separate concepts.

## 5. Graph model and evaluator

### Graph kind and catalog

Register a `kind="PCG"` graph with CalcUI and a node catalog in `BF_Editor_Level`:

- Inputs: level selection, terrain, spline, volume, mesh reference, generated output.
- Sampling: random surface, grid, Poisson, mesh/terrain sampling, spline by distance or
  count, volume.
- Filtering: density, slope, height, splat layer, distance, bounds, tags, attribute,
  probability, spacing.
- Transform: set/copy, random T/R/S, align to surface/spline, project, jitter.
- Distribution/selection: weighted asset selection, scatter, cluster, grid, spline
  distribution.
- Output: commit point set, spawn MapDB entity (bounded), generate asset (after cooking
  API), emit spline (later).

### Editable constants

Use the same pattern as the terrain and material graphs: every node constant is a
`Graph_Config_Entry` with a default `Graph_Value`, so CalcUI draws it in the node body and
the Inspector edits it. Do not hide constants behind unconnected pins only.

- Supported `Graph_Value` kinds: Bool, Int, Float, Vec2, Vec3, Colour, String.
- Use `hidden_in_body` for long asset paths or other values that would widen the node.
- Use `preview` + `preview_size` for thumbnails, e.g. the selected model's texture.
- Never put point sets, spline data or mesh arrays in `Graph_Value`.

Register a `PCG Graph` tool keyed `pcg_graph`, dock it as a `.Center` tab like the terrain
graph, and save graphs under `assets/graphs/pcg/`.

### Type checking

Use `node_graph_set_connection_policy` and a type-compatibility callback, following
`Graph.odin` and `Material_Graph.odin`. Represent structured types with strings and
validate conversions explicitly.

### Evaluation

Pipeline per generator:

1. Load/validate graph text.
2. Resolve parameters, input references and asset dependencies.
3. Build a dependency order from graph wires.
4. Evaluate nodes into the PCG data registry.
5. Validate outputs and collect diagnostics.
6. Publish preview or committed output.

Graph evaluation must be deterministic:

- Seed each node from `graph_seed`, `node_id`, `source_id` and point/cell identity.
- Never consume a single global RNG sequence that depends on unrelated points.
- Keep worker execution order from changing results.

### Scheduling and cancellation

- Evaluate inside the level PCG system, not from widget callbacks.
- Split point loops by contiguous ranges or spatial tiles and run them with
  `parallel_for`.
- Keep a `cancel_requested` flag and check it between batches.
- Store per-node timings, counts and error messages for the graph inspector and terminal.
- Use one `Editor_Job` per generator, each with its own external node gating
  `BF_Editor_Level.PCGStep`. The worker snapshots inputs and publishes results through a
  double-buffered handoff; it must not touch level state, MapDB or UI.
- For incremental work, save a `PCG_Job` state in the extension and advance it each frame.

## 6. Inputs and splines

Splines are a new level-extension feature. Because PCG lives in the same package, it calls
the spline sampling code directly; do not copy spline data or add a Core service entry
until a second extension consumes it.

Initial spline operations:

- read control points and tangents,
- sample by fixed distance,
- sample by count,
- produce a local frame `(position, tangent, normal, binormal)`,
- read width, roll, tags and attributes.

Initial workflows:

- fence/rail/wall placement,
- road/path props,
- pipes/cables/conduits,
- vegetation along edges (later),
- landscape masks (later).

Do not add spline output nodes until the spline model has stable IDs and persistence.

## 7. Foliage integration

There is no `BF_Vegetation` module. Vegetation authoring is the separate `BF_Foliage`
extension.

Species are tool-local to `BF_Foliage`: they are parameter tunings inside that tool and
do not enter the level document, the asset DB or PCG. The only thing that leaves the tool
is its generated asset output (`.bmodel`/`.bmesh` and `.bsk`/`.banim` for skeletal).

Boundary:

- PCG selects **asset references** by `Asset_ID` plus persistent source, exactly like any
  other model placement.
- PCG emits placement points and per-point variation.
- `BF_Foliage` does not place anything in the level.
- PCG does not know what a species is; it knows a baked model asset.

Until `BF_Foliage` produces assets, PCG can distribute ordinary MapDB model entities as a
test path.

## 8. Sockets and modular assembly

There is no socket system. Defer:

- socket queries,
- attachment transforms,
- occupancy/clearance,
- greedy modular assembly,
- procedural buildings.

When a socket model exists, add a query service and PCG nodes that consume it. Do not
embed socket rules in PCG.

## 9. Persistent generator objects and output ownership

- Store generator records in `.blevel`; they are authoring objects, not MapDB anchors.
- Show generators in the level extension's merged Hierarchy tab and edit them in a PCG
details panel.
- Keep `graph_path` relative to the project or asset root, under `assets/graphs/pcg/`.
- Keep parameter overrides and manual overrides keyed by stable IDs.
- Persist a stable-ID ↔ committed entity mapping in `.blevel`; validate entity indices on
  load because MapDB recycles them.
- Record the last evaluated source hash so an unchanged graph/inputs can skip work.
- On regeneration, reconcile by stable ID:
  - preserve pinned items,
  - preserve valid manual transforms/replacements,
  - remove stale items only under the explicit output policy,
  - report conflicts when a source change invalidates an override.

## 10. Preview, commit and bake

### Preview

- Draw generated points as line crosses, bounds and normals in a dedicated PCG overlay line
  layer (`overlay_layer_lines_set`), not the level tool's layer 0.
- Draw asset geometry through the locked non-debug layered preview mesh
  (`overlay_layer_mesh_set`), not the terrain triangle slot.
- Respect the overlay budget; do not allocate one mesh per point.
- Show point count, density, attribute summary and node timings.
- Show input/source IDs and diagnostics.
- Preview must never mutate committed output.

### Commit

Current safe commit paths:

- Small bounded sets: create MapDB entities through the editor's entity ABI, with
  `Asset_ID` plus source, and persist the stable-ID ↔ entity mapping in `.blevel`.
- Larger sets: wait for a batched PCG instance representation or generated asset cooking.

Do not silently create thousands of MapDB entities. The current ECS/GPU path is one
entity per instance and has a finite entity budget. Entity indices are recycled, so they
must never be the persistent identity.

### Bake

Bake is blocked on the glTF-independent cook API. The `.bmesh`, `.bmodel`, `.bsk` and
`.banim` writers are private to `Tools/asset_converter` and coupled to glTF conversion
types. Extract them into a reusable cook library with cooked-mesh inputs, reuse
`Asset_Pipeline_Settings`, and add a shared container writer before implementing bake.

## 11. Incremental generation and caching

First version:

- Cache per generator by graph text hash, parameter values, seed and input revision.
- Re-evaluate the whole graph when the hash changes.
- Keep per-node output caches only if they are cheap to invalidate correctly.

Later:

- Add spatial tiles and node locality declarations (`point_local`,
  `neighborhood_dependent`, `global`, `stateful`).
- Invalidate only affected tiles for spline/terrain edits.

Do not implement fine-grained caching before the basic evaluator is deterministic and
tested.

## 12. Runtime and memory

- Keep authoring provenance out of runtime packages.
- Use instancing for repeated static geometry when a runtime representation exists. The
  current BF_GPU indirect path is ECS/chunk-driven; an entity-less batch source is
  separate work.
- Do not create one ECS entity per point.
- Partition generated output spatially when chunk/streaming support is added.
- Treat runtime graph execution as opt-in and future work. Most level generation is
  editor-time and baked.

## 13. Diagnostics

Graph panel:

- typed pins and rejected connections,
- per-node status, timings and output counts,
- warnings/errors,
- input resolution failures,
- cancellation state.

Viewport:

- generated points and IDs,
- normals and bounds,
- density/attribute visualization where affordable,
- selected asset,
- spline samples and frames when splines exist,
- failures for missing inputs or graph load errors.

Every node should report why it dropped or rejected input.

## 14. Implementation phases

### Phase 0 — Decisions

- PCG is owned by `BF_Editor_Level` in the same package; no separate module or subpackage.
- `.blevel` is the editor-only generator-record store, including the stable-ID ↔ committed
  entity mapping.
- Generators appear in the merged level Hierarchy tab; no MapDB anchor entities.
- One `Editor_Job` per generator.
- Add the PCG tests to the `BF_Editor_Level` test package and that package to
  `Project/rbs/test_runner.odin`.

### Phase 1 — Graph foundation

- PCG graph kind, `pcg_graph` tool panel and node catalog.
- Editable node constants via `Graph_Config_Entry` (node body + Inspector), with
  `hidden_in_body` and `preview`/`preview_size` thumbnails.
- Typed connections and validation.
- Data registry for point sets and references.
- Deterministic RNG.
- Graph save/load under `assets/graphs/pcg/` and diagnostics.

### Phase 2 — Point and spatial data

- Point/attribute storage.
- Terrain/level/spline/volume inputs.
- Sampling, filtering and transform nodes.
- Bounds and density visualization.

### Phase 3 — Generator records and preview

- `.blevel` generator records and string table as needed.
- Merged Hierarchy rows and a PCG details panel.
- Parameter overrides.
- Dedicated line layer and layered preview mesh.
- `EDITOR_ACCESS_LEVEL_PCG` ordering and per-generator `Editor_Job` gating.
- Last-status and source-hash tracking.

### Phase 4 — Distribution and bounded commit

- Asset/model selection by `Asset_ID` plus source.
- Scatter, cluster and spacing.
- Small committed MapDB entity output with a `.blevel` stable-ID mapping.
- Stable IDs and basic reconciliation.

### Phase 5 — Spline workflows

- Spline sampling nodes.
- Repeated mesh placement.
- Spline-aligned distribution.
- Spline output only after the spline model is stable.

### Phase 6 — Foliage distribution

- Distribute baked `BF_Foliage` model assets.
- Landscape/splat filters.
- Per-point variation from stable point identity.

### Phase 7 — Baking and runtime

- glTF-independent cook API shared with geometry and foliage.
- Batched instance representation or generated mesh output.
- Editor-only vs. runtime evaluation policy.

### Phase 8 — Sockets and buildings (future)

- Only after a socket model exists.
- Greedy assembly first.
- Constraint-driven rooms/buildings later with bounded search and partial-failure
  diagnostics.

### Phase 9 — Hardening

- Cache invalidation.
- Large-level budgets.
- Cancellation and recovery.
- Performance benchmarks.
- Serialization migration and regression tests.

## 15. Acceptance criteria

- PCG graphs round-trip through `.bgraph` with typed connections and node constants that
  are editable in the node body and the Inspector.
- Invalid connections are rejected with a reason.
- Identical inputs and seeds produce identical outputs regardless of worker order.
- Stable generated IDs survive unrelated graph changes; the documentation states which
  samplers cannot preserve IDs when density changes.
- Generator records and the stable-ID ↔ committed entity mapping persist in `.blevel`.
- Generators appear in the level Hierarchy tab without MapDB anchor entities.
- Preview does not mutate committed output and uses non-debug layered preview slots.
- Commit does not create unbounded MapDB entities and preserves `Asset_ID` plus source.
- Spline sampling calls the level extension's canonical spline code directly.
- Foliage distribution uses baked model assets from `BF_Foliage`; PCG has no species
  concept.
- One `Editor_Job` runs per generator and gates `BF_Editor_Level.PCGStep` through its
  external node.
- No PCG code path depends on a nonexistent module or socket system.

## 16. Decisions locked and remaining

Locked:

1. PCG is part of `BF_Editor_Level` in the same package; there is no `BF_PCG` module or
   PCG subpackage for v1.
2. Generator records and stable-ID ↔ entity mappings live in the editor-only `.blevel`
   sidecar; generators are shown via the merged level Hierarchy tab.
3. `BF_Foliage` owns species; PCG distributes baked assets only.
4. One `Editor_Job` per generator, each using its own BF_DAG external node and the shared
   `Core/editor_job.odin` helper.
5. Preview meshes use the non-debug layered preview ABI, not the terrain triangle slot.
6. PCG asset selection uses `Asset_ID` plus persistent source; MapDB must carry `Asset_ID`.

Remaining:

1. Batched runtime instance representation: new ECS component, GPU instance buffer, or
   generated merged mesh.
2. Whether PCG graphs become asset DB entries or stay path-referenced `.bgraph` files.
3. Which manual-override operations ship first and how they are selected in the UI.
4. The per-sampler stable-ID policy when density or distribution parameters change.
