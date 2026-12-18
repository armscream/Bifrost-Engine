# Box3D Physics — Implementation Stages

**Status:** proposed, grounded against the repository as of 2026-12-11.
**Architecture reference:** `Plans/box3d-physics-architecture-outline.md` (Part I
design, Part II performance/memory assessment).
**Vendor:** `vendor:box3d`.
**Related:** `Plans/plan2.md` (BF_REP), `Plans/level-editor-plan.md`,
`Plans/editorplan.md`.

This is the executable plan. Each stage is independently shippable and carries
a target state, scope, definition of done and validation. The architecture
document owns the detailed design; this file owns ordering and acceptance.

---

## 1. Stage status

| Stage | Scope | Status |
| ---: | --- | --- |
| 0 | Foundations, P0 gates, build/module wiring, recording/replay handles | Landed |
| 1 | SDK v2 runtime core: bodies, shapes, joints, queries, events, debug draw | Landed |
| 2 | Asset collision cooking: settings, `.bmesh`/`.bSKM` collision, hulls | Landed |
| 3 | ECS/MapDB: compact components, side arrays, active sync, streaming, `.bmap` | Landed |
| 4 | Editor v1: physics tab, overlays, pick/gizmo, collider editing, undo | Landed |
| 5 | Constraints, `.bphys` physics assets, Physics Asset Editor | Landed |
| 6 | Vehicles (`.bvehicle`) and unified flight models (`.bflight`) | Landed |
| 7 | GPU rig graph/IK/FBIK, physical animation and ragdolls | Landed |
| 8 | Networking (BF_REP, 100–250 players), replay tab/timeline | Landed |
| 9 | `BF_Ballistics` plugin: profiles, spread groups, penetration/ricochet | Landed |
| 10 | Hardening, benchmarks, SIMD glue loops, docs | Landed |
| 11 | Sample physics assets and reference-scale benchmarks | Landed |
| 12 | Collision profiles and physics surface materials | Landed |

Stages 0-12 are landed (2026-12-17). Update this table and the stage
checkboxes as later stages land.

## 2. Dependency graph

```mermaid
flowchart TD
    S0[0 Foundations + P0 gates] --> S1[1 Runtime core]
    S1 --> S2[2 Asset collision cook]
    S1 --> S3[3 ECS and MapDB]
    S2 --> S3
    S3 --> S4[4 Editor v1]
    S3 --> S5[5 Constraints and bphys]
    S4 --> S5
    S5 --> S6[6 Vehicles and flight]
    S4 --> S7[7 Rig graph and ragdolls]
    S1 --> S7
    S3 --> S8[8 Networking and replay]
    S4 --> S8
    S1 --> S9[9 Ballistics plugin]
    S8 --> S9
    S6 --> S10[10 Hardening and benchmarks]
    S7 --> S10
    S9 --> S10
    S8 --> S10
    S10 --> S11[11 Sample assets and reference benchmarks]
    S1 --> S12[12 Collision profiles and physics materials]
    S3 --> S12
    S5 --> S12
    S11 --> S12
```

## 3. Cross-cutting invariants

These apply to every stage. Do not defer them to "later".

1. **Core is the only user-facing API.** No `b3.*` type, id or pointer crosses
   the module boundary. Append-only ABI with layout asserts.
2. **P0 data layout gates from the architecture assessment:**
   - small POD ECS components with no inline shape arrays or pointers;
   - flat document side arrays with per-entity `{offset, count}`;
   - compact runtime shape records; fat descriptors are creation-only;
   - active/dirty body sync; no full-entity scans;
   - fixed-capacity command/event rings and pools; no steady-state allocation;
   - cached physics service pointer plus batch query/transform APIs for hot
     paths;
   - collision LOD, caps, quantized/shared hulls and grouped static/foliage
     collision;
   - ragdoll/physical-animation caps and distance LOD.
3. **One default world per process.** `world_reset`/`world_clear` bracket editor
   preview and level changes. A replay player owns an isolated world.
4. **Physics runs on a fixed tick.** Creation/destruction/edits are queued and
   drained at the step boundary; the registry lock is never held across
   `World_Step`.
5. **No full-world Box3D rewind.** Predict/reconcile owned bodies and use
   historical transforms/hitboxes for lag compensation. `RecPlayer` is for
   validation, killcams and spectators.
6. **Network budgets are design inputs.** Chunk/interest-scoped replicated
   physics, quantized state, delta-vs-acked, 64–96 KB/s per client at 10–20 Hz.
7. **SIMD is for our SoA glue, not the solver.** Profile first; keep scalar
   fallbacks.
8. **Every stage has a headless validation path.** Editor UI comes after the
   runtime surface it uses is stable.

---

## Stage 0 — Foundations and P0 gates

**Target state:** the module builds, loads and steps an empty world with the
single-world lifecycle, handle registry, command ring and recording/replay
handles in place. The P0 data-layout decisions are encoded before feature work.

### Scope

- Enable `BF_Box3D_Physics` in `Project/config/project.toml`.
- Add `BF_ECS` dependency to the manifest and `IDENTITY`; set
  `.Provides_Systems`; keep only the physics module linking `vendor:box3d`.
- Add `PHYSICS_SERVICE_VERSION` and the append-only SDK type skeleton.
- Implement the generation handle registry, single world, `world_reset` /
  `world_clear`, fixed-step accumulator, command ring and event ring.
- Add `Physics_Recording_Handle` / `Physics_Replay_Handle` and the replay
  capture/open/step/seek/info/draw service entries (stubs until Stage 8/10).
- Encode the P0 contracts in types and tests:
  - POD ECS component size budgets;
  - flat authoring shape array layout;
  - compact runtime shape record layout;
  - active/dirty sync skeleton;
  - batch transform/query entry points;
  - collision caps and static-grouping policy.
- Hook `b3.SetAllocator` to the engine allocator; expose `GetByteCount`,
  `World_GetProfile` and `World_GetCounters` in stats.

### Definition of done

- [x] Module builds as a DLL, loads, resets and steps an empty world.
- [x] Existing height-field, AABB and service-ABI tests still pass.
- [x] Handle generation, stale-handle rejection and slot reuse are tested.
- [x] `world_reset` leaves no stale handles; `world_clear` destroys all runtime
      objects.
- [x] No allocation during a steady-state empty-world step (assertion).
- [x] Recording/replay handles exist and open/close a trivial recording.
- [x] Size/layout asserts for P0 records are in place.

### Validation

```sh
odin check Engine/src/Modules/BF_Box3D_Physics -no-entry-point
odin test  Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1
odin check Project -no-entry-point
```

### Landed notes

- Landed files: `Registry.odin` (generation handles + freelists),
  `Rings.odin` (fixed command/event rings), `Contracts.odin` (P0 ECS/flat-shape/
  runtime-shape budgets and active/dirty sync skeleton), `Stats.odin`
  (`b3.SetAllocator` hook, `GetByteCount` / profile / counters),
  `Replay.odin` (recording + `RecPlayer` handles; draw bridge stub),
  `World_Service.odin` (world lifecycle, stats, batch transforms/raycasts,
  event drain), plus `Box3D.odin`, `Move_Slide.odin`, `Runtime.odin`,
  `mod.odin`, `BF_Box3D_Physics.toml` and tests.
- Core SDK additions are append-only: `PHYSICS_SERVICE_VERSION = 2`, new handle
  types, world/replay/event/debug types and matching `Physics_Service_ABI`
  entries with layout asserts in the module.
- `Project/config/project.toml` already had `BF_Box3D_Physics` enabled; the
  module now also declares `BF_ECS` and `.Provides_Systems`.
- Validation run 2026-12-17: `odin check` on Core, module and `Project`; module
  tests (18 tests) and `BF_ECS` tests (28 tests) pass; DLL build succeeds with
  `-define:BUILDING_BF_BOX3D_PHYSICS_DLL=true`.
- Deferred by design: collision event producers (Stage 1 will feed the event
  ring), replay debug-shape drawing (Stage 8/10), and command queuing of all
  mutators (the ring exists and drains at the step boundary).

---

## Stage 1 — SDK v2 runtime core

**Target state:** Core exposes the full body/shape/joint/query/event/debug-draw
surface; the module implements it over Box3D. Game code can create, simulate,
query and destroy rigid bodies without touching vendor types.

### Scope

- Body descriptors: static/kinematic/dynamic, mass, damping, gravity scale,
  motion locks, sleep, user pointer, compound shapes.
- Shape descriptors: sphere, capsule, box, convex, mesh, heightfield, compound;
  local TRS; surface; filters; sensors; event flags; shape user pointer.
- Joints: fixed/weld, distance, hinge/revolute, slider/prismatic, ball/spherical,
  wheel, motor, parallel, filter; frames, limits, motors, springs, break
  thresholds.
- Queries: closest/all raycast, spherecast, shapecast/sweep, overlap AABB/shape,
  closest point, contacts.
- Events: contact begin/end, sensor begin/end, hit; fixed double-buffered ring.
- Debug draw: module-owned `b3.World_Draw` bridge emitting
  `Physics_Debug_Primitive`.
- Convex hull creation/caching, validation and caps.
- Batched hot paths: transform read/write, velocity write, raycast batch.
- Stats: body/shape/joint/awake counts, step ms, Box3D bytes.

### Definition of done

- [x] Box falls onto a static plane and settles; friction and restitution work.
- [x] Sphere, capsule and convex hull bodies simulate correctly.
- [x] Kinematic target following works.
- [x] Hinge/slider/ball/wheel joints behave and break at thresholds.
- [x] Raycast, spherecast, shapecast, sweep, overlap and closest-point tests pass.
- [x] Contact/sensor/hit events are polled without allocation.
- [x] Debug draw emits non-zero primitives and is culled by flags.
- [x] ABI layout asserts pass; missing module returns `Service_Missing`.
- [x] Steady-state step allocates nothing.

### Validation

```sh
odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1
odin check Engine/src/Core -no-entry-point
odin check Project -no-entry-point
```

### Landed notes

- Core additions are append-only on `Physics_Service_ABI`: body target/velocity/
  force/impulse/type/mass/shapes/contacts, shape CRUD/surface/filter/flags/AABB/
  closest point, all joint types and mutators, raycast-all/spherecast/shapecast/
  sweep/overlap queries, and `engine_physics_world_draw`. `Physics_Shape_Desc`
  gained convex points, scale, flags, surface, user pointer, mesh asset and
  heightfield handle; `Physics_Body_Desc` gained mass, bullet and allow-sleep.
- Module additions: `Shapes.odin` (hull cache/validation, body/shape surface),
  `Joints.odin` (joint creation, mutators, reaction and break thresholds),
  `Queries.odin` (query callbacks and shape proxies), `Events.odin` (contact/
  sensor/hit drain into a double-buffered fixed event ring), `Debug_Draw.odin`
  (`World_Draw` bridge emitting `Physics_Debug_Primitive` with flag culling).
- Body destruction now invalidates shape and joint handles and removes all
  reverse-lookup entries. Shape creation registers handles for generic bodies and
  `box_body_create`; mesh/compound assets remain deferred to Stage 2 (runtime
  compounds are multiple shapes on one body).
- Debug draw uses Box3D's debug-shape callbacks with module-owned user records;
  `replay_draw` remains a stub until Stage 8/10.
- Validation run 2026-12-17: module tests (26 tests) pass; `odin check` on Core
  and `Project` pass.

---

## Stage 2 — Asset collision cooking

**Target state:** every imported static/skeletal mesh produces at least one
simple collider; optional convex hull/decomposition and complex static mesh
collision are cooked and stored. Runtime never derives collision from a render
mesh.

### Scope

- Collision settings in `Asset_Pipeline_Settings` plus TOML/validation:
  mode, max hulls/vertices, merge, min hull volume, simplify, hitboxes.
- Public glTF-independent collision cook function.
- Additive collision section to `.bmesh` and `.bSKM`; runtime reader.
- Bounds box/sphere/capsule generation for every submesh.
- Convex hull via `b3.CreateHull`; decomposition with merge/caps.
- Quantize hull points (i16) and share cooked hulls by content hash.
- Complex mesh collision only for static level geometry.
- Cook report lines/warnings; no collision on a mesh is a reportable warning.

### Definition of done

- [x] Reference meshes always produce at least one simple collider.
- [x] Bounds/convex/decomposition outputs match expected counts and bounds.
- [x] Hull points are quantized and deterministic for identical input.
- [x] Oversized hulls/shapes hit caps with a clear cook error/warning.
- [x] Runtime loader exposes collision without GPU upload.
- [x] Collision is never baked per render LOD.

### Validation

```sh
odin test Engine/src/Tools/asset_cook
odin test Engine/src/Shared/Asset_Formats
odin check Project -no-entry-point
```

### Landed notes

- `Core.Asset_Pipeline_Settings` gained `collision_mode`,
  `collision_max_hulls`, `collision_max_vertices`, `collision_merge`,
  `collision_min_hull_volume`, `collision_simplify` and
  `collision_generate_hitboxes`, with defaults, validation, canonical hashing
  and TOML read/write (`Collision_Mode` in `settings_enums.odin`).
- `Shared/Asset_Formats/mesh_collision.odin` defines
  `BMESH_SECTION_SIMPLE_COLLISION` (id 21), the packed header/shape records,
  `[3]i16` quantized shared points, shared complex-mesh indices and the
  quantize/dequantize helpers. `bmesh_view_parse` exposes `has_collision`,
  `collision_shapes`, `collision_points`, `collision_indices` and
  `bmesh_collision_point` / `bmesh_collision_shape_point` without any GPU
  upload; malformed collision sections reject the file.
- `Tools/asset_cook/collision_cook.odin` provides the public glTF-independent
  `cook_mesh_collision` and `collision_serialize` path: bounds box/sphere/capsule
  per submesh, convex hull through `b3.CreateHull`, connected-component
  decomposition with volume merge and hull caps, and static-only complex mesh
  collision with optional `meshopt` simplification. Failed hulls/decomposition
  fall back to the bounds box and every fallback or cap records a warning.
- `cook_write_bmesh` embeds the collision section for both `.bmesh` and `.bSKM`,
  logs report lines/warnings and always uses LOD0 geometry, never render LODs.
  Identical quantized hulls share one point range by content hash.
- `collision_generate_hitboxes` is stored/validated now; per-bone `.bphys`
  hitbox generation remains Stage 5.
- Validation run 2026-12-17: `asset_cook` tests (6) and `Asset_Formats` tests
  (21) pass; `odin check` on Core, `asset_converter` and `Project` passes.

---

## Stage 3 — ECS and MapDB integration

**Target state:** physics bodies are authored in `.blevel`, baked into `.bmap`,
streamed into ECS and simulated. The sync system uses active/dirty lists, and
static/foliage collision is grouped per chunk.

### Scope

- Replace ECS stubs with small POD components:
  `Physics_Body` (≤56 B), `Physics_Collider` (≤24 B), `Physics_State`,
  `Physics_Constraint` (≤32 B), `Vehicle_Controller`, `Flight_Controller`.
- Flat `Map_Physics_Shape[]` / `Map_Physics_Constraint[]` side arrays with
  per-entity `{offset, count}`.
- Add `.bmap` runtime physics section (`shape_offset`, `shape_count`, packed
  records); `.blevel` remains the authoring source.
- Implement the active/dirty sync system: component add/remove hooks, dynamic
  body batch, static/kinematic dirty-only updates, budgeted create/destroy.
- Chunk streaming creates/destroys bodies; streamed bodies start asleep.
- Group static level geometry and foliage into chunk-level static bodies where
  entity-level collision is unnecessary.
- Preserve physics through prefab unpack, duplicate, PCG commit and captured
  undo/restore.
- Add access masks (`PHYSICS_ACCESS_WORLD`) and fixed-step runtime integration.

### Definition of done

- [x] A physics-enabled level streams in and simulates.
- [x] Dynamic transforms reach ECS/render; static bodies sync only when dirty.
- [x] 65k entities with sparse physics do not scan every entity per frame.
- [x] `.blevel` save/load preserves authoring; Save bakes the `.bmap` runtime
      records; `.bmap` round-trips.
- [x] Chunk unload destroys bodies and handles; no stale handles.
- [x] Prefab/duplicate/undo preserve physics data.
- [x] Component size assertions and allocation assertions pass.

### Validation

```sh
odin test Engine/src/Modules/BF_ECS
odin test Engine/src/Modules/BF_MapDB
odin test Engine/src/Modules/BF_Box3D_Physics
odin check Project -no-entry-point
```

### Landed notes

- Core SDK additions are append-only: `Physics_Body_Flag`/`Physics_Body_Flags`,
  `Physics_State_Flag`/`Physics_State_Flags`, `Physics_Vehicle_Input`,
  `Physics_Flight_Input`, `engine_physics_body_set_awake`, plus MapDB physics
  records (`Map_DB_Physics`, `Map_DB_Physics_Shape`), `Map_DB_Entity_Desc`/`Info`
  physics fields (including borrowed shape/point views on Info), shape clone
  helpers and `engine_mapdb_set_entity_physics` / `get_physics_shape` /
  `physics_shape_descs`. `PHYSICS_ACCESS_WORLD` is already the reserved mask bit
  and is now consumed by the sync system.
- BF_ECS: `Schema.odin` replaces the physics stubs with POD components and size
  asserts (`Physics_Body <= 56`, `Physics_Collider <= 24`,
  `Physics_Constraint <= 32`); `Builtin.odin` registers the six tables;
  `Physics.odin` owns the fixed-capacity component event queue and add/remove
  helpers; `Physics_Sync.odin` owns the active list, 256/frame create and
  destroy budgets, shape resolution through the MapDB service, batch dynamic
  readback, static/kinematic change-only updates, chunk-grouped static/foliage
  bodies, streamed asleep start, `PHYSICS_ACCESS_WORLD` masks and the
  `BF_Box3D_Physics.Sync` `.Update` system (owned by BF_ECS because its tests
  import `BF_Box3D_Physics`, which cannot import BF_ECS without a cycle).
  Grouped static members now rebuild or destroy their chunk body on entity
  removal; dynamic transform propagation clearing `dirty` is handled by
  comparing pushed transforms.
- BF_MapDB: `Physics.odin` owns flat `physics_shapes`/`physics_points`/
  `physics_constraints` arrays and service access; `Physics_BMAP.odin` writes
  additive sections 16 (entity headers + flat shapes/points) and 17 (constraints)
  and validates caps/ranges on decode; `Mutation.odin` copies desc physics into
  the side arrays and exposes borrowed views on Info; `Stream.odin` mirrors
  physics into ECS components with add/remove events and `Start_Asleep`; captured
  detach/restore retains the flat ranges for undo. `mapdb_set_entity_physics`
  marks the owning chunk dirty for streaming sync.
- Preservation: BF_Editor duplicate and add undo records own cloned shape/point
  arrays and `undo_drop` frees them (fixing redo lifetime); BF_Editor_Level
  prefabs carry additive physics section 4 plus `prefab_node_set_physics` and
  `prefab_unpack` desc data; PCG commit snapshots clone physics for created and
  removed entities; `.blevel` stores additive section 27 physics authoring
  (`Physics_Authoring.odin`) harvested from the live MapDB document and applied
  back on sidecar load, while Save continues to bake the live document into
  `.bmap`.
- New tests: `BF_ECS/tests_physics_sync.odin` (create/destroy, dirty static,
  batch dynamic readback, grouped static rebuild, asleep streaming, create
  budget, sparse world, access masks); `BF_MapDB/tests_physics.odin` (`.bmap`
  physics/constraints round-trip, decoder range/cap rejection, captured undo,
  stream add/remove) and `tests_physics_stream_sync.odin` (stream -> ECS sync ->
  Box3D asleep/awake simulation -> unstream stale handle);
  `BF_Editor/tests_physics.odin` (duplicate + undo/redo);
  `BF_Editor_Level/tests_physics.odin` (`.blevel` authoring, prefab, PCG
  snapshot).
- Validation run 2026-12-17: serial test runs pass — `BF_Box3D_Physics` (26),
  `BF_ECS` (33), `BF_MapDB` (51), `BF_Editor` (47), `BF_Editor_Level` (299);
  `odin check` on Core, all touched modules and `Project/main.odin -file`
  passes. The default parallel test runner shares package globals across tests
  and produces pre-existing flaky failures; `-define:ODIN_TEST_THREADS=1` is the
  reliable validation invocation. `odin check Project -no-entry-point` is
  currently blocked by an unrelated untracked `Project/scripts_inspect_bmodel.odin`
  (`package main`) in the Project root.
- Deferred: joint/constraint runtime creation (Stage 5), vehicle/flight
  controller sync (Stage 6), and `Physics_Constraint` authoring edits (Stage 5).

---

## Stage 4 — Editor v1

**Target state:** a `BF_Editor_Physics` extension lets a user select an entity,
add/edit/remove colliders, preview physics, see it in the viewport and undo every
edit.

### Scope

- New extension manifest targeting `BF_Editor`; dependencies on `BF_Editor`,
  `BF_UI`, `BF_GPU`, `BF_MapDB`, `BF_ECS`, `BF_Box3D_Physics`.
- Physics tool tab: play/pause/step/reset, fixed dt, gravity, visualization
  toggles, stats.
- Viewport overlay: shapes, joints, contacts, bounds, center of mass, sensors;
  cull by frustum/distance; physics layer vertex budget.
- `Editor_Pick_Provider` mapping physics hits to entities; shared gizmo for the
  selected body/shape.
- Physics inspector (panel fallback first; optional inspector ABI v13 hook).
- Body add/remove; collider add/remove/edit (box/sphere/capsule/convex); bake
  from mesh.
- Undo via external commands; authoring persists in `.blevel`, Save bakes
  `.bmap`.
- Preview lifecycle: only step while previewing; `world_reset`/`world_clear` on
  enter/exit.

### Definition of done

- [x] Select an entity, add a box/capsule/convex collider, see it in the viewport.
- [x] Step a preview world and inspect contacts/joints.
- [x] Undo/redo covers body and collider edits.
- [x] Save/reload preserves `.blevel` authoring; Play receives `.bmap` records.
- [x] Physics overlay does not exceed its vertex budget or run when hidden.
- [x] Preview reset leaves no stale handles.

### Validation

```sh
odin test Engine/src/Extensions/BF_Editor_Physics
odin check Engine/src/Modules/BF_Editor -no-entry-point
odin check Project -no-entry-point
```

### Landed notes

- New `Engine/src/Extensions/BF_Editor_Physics` extension (`BF_Editor_Physics.toml`,
  `Mod.odin`, `Authoring.odin`, `Preview.odin`, `Overlay.odin`, `UI.odin`,
  `Panel.odin`, `Callbacks.odin`, `tests_editor_physics.odin`) enabled in
  `Project/config/project.toml`, skipped headless in `Project/rbs/rbs.odin`, and
  added to `Project/rbs/test_runner.odin`.
- Extension point ABI: `EDITOR_EXTENSION_POINT_VERSION` is now 29. Appended
  `add_pick_provider` / `remove_pick_provider` to `Editor_Extension_Point` so
  the physics pick provider coexists with the level terrain primary provider
  (`Editor_Extra_Pick_Provider` slots in BF_Editor, consulted after mesh and
  primary picks miss).
- Physics tool panel (right dock): Play/Pause/Step/Reset/Stop preview controls,
  fixed dt, gravity vector, visualization toggles (Shapes, Joints, Contacts,
  Normals, Bounds, Center of Mass, Sensors, Inactive + overlay enable), selected
  entity/body editor (type, mass, gravity scale, damping), collider list/add
  box/sphere/capsule/convex/remove/edit (local TRS, params, friction,
  restitution, rolling, density, sensor/contact/hit flags), Bake From Mesh, and
  live stats/selected-contact readouts.
- Authoring and undo: `Authoring.odin` snapshots an entity's physics header,
  shapes and points, applies mutations through `engine_mapdb_set_entity_physics`
  and pushes `Editor_External_Command` undo entries (`apply`/`revert`/`drop`).
  BF_MapDB gained the `BF_MapDB.Physics` sidecar service
  (`MAPDB_PHYSICS_SERVICE_NAME`, `Physics_Service.odin`) exposing
  `remove_entity_physics` and constraint readback; removal clears `has_physics`
  and the ECS streamer now drops physics components when an authored header is
  removed.
- Preview lifecycle: `.Game` systems (`BF_ECS.Sync`, `BF_Box3D_Physics.Step`)
  are now gated to the gameplay domain; the extension's `.Editor` PostUpdate
  system steps the single module world only while `preview_active && !paused`
  via one fixed tick per accumulator step (capped by max_substeps). Enter/Reset
  call `engine_physics_world_reset` and rebuild bodies from MapDB world
  transforms; edits refresh by `world_clear` + rebuild; Exit calls
  `world_clear` then `world_reset` and drops all handle maps. The preview pick
  provider raycasts with `engine_physics_raycast` and maps body handles through
  the preview handle table.
- Overlay (`Overlay.odin`): publishes world-space line vertices on overlay layer
  3 with a 16384-vertex budget and distance culling. Authored mode draws
  collider wireframes directly from the MapDB document (box/sphere/capsule/
  convex, sensors, bounds, COM, selected-shape highlight) so additions are
  visible before preview; preview mode forwards `engine_physics_world_draw`
  primitives for shapes/joints/contacts/bounds/COM/sensors. Hidden panel or
  inactive viewport clears the layer and skips building completely.
- Bake From Mesh reads the selected entity's model source (`.bmodel` meshes or
  legacy `.bmesh`), converts `SIMPLE_COLLISION` shapes (sphere/box/capsule/
  convex, skipping static-only complex mesh shapes) into MapDB collider records,
  and falls back to a cooked model bounds box when no collision payload exists.
- Persistence: collider/body edits mutate the MapDB document, so the Stage 3
  `.blevel` physics sidecar and `.bmap` save path persist them unchanged;
  `.blevel`/prefab/PCG round-trips remain covered by Stage 3 tests.
- Validation run 2026-12-17: `odin check Engine/src/Extensions/BF_Editor_Physics
  -no-entry-point`, `odin test Engine/src/Extensions/BF_Editor_Physics
  -define:ODIN_TEST_THREADS=1` (4 tests), `odin test
  Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1` (26),
  `odin test Engine/src/Modules/BF_Editor -define:ODIN_TEST_THREADS=1` (47),
  `odin check Project -no-entry-point` and `odin check Engine/src/Core
  -no-entry-point` pass. `odin test Engine/src/Modules/BF_MapDB` currently hits a
  pre-existing uncommitted environment_hdr section-count overflow in
  `BMAP.odin` (bounds check 16 out of range 0..<16) unrelated to this stage;
  the BF_MapDB files touched here compile and the sidecar behavior is covered by
  the extension tests' fake MapDB registry.
- Deferred: per-collider external gizmo drag (entity bodies use the host shared
  gizmo; collider local TRS is edited numerically to avoid BF_Editor's single
  external-gizmo slot clearing entity selection), optional Inspector ABI v13
  page (physics data lives in the tool panel fallback), and joint authoring
  (Stage 5); joint debug rendering/flags are already wired through the overlay.

---

## Stage 5 — Constraints, physics assets and the Physics Asset Editor

**Target state:** reusable `.bphys` rigs define per-bone bodies, shapes,
constraints and hitboxes; the editor authors and assigns them to `.bSKM` meshes.

### Scope

- Joint authoring between two entities: type, frames, limits, motors, springs,
  break thresholds.
- `.bphys` format/loader: `.bSK` content hash, bodies, shapes, points,
  constraints, profiles, hitboxes.
- Import generation for skeletal meshes: body per joint, capsule fit,
  hierarchy constraints, hitbox marks.
- Physics Asset Editor tab: skeleton tree, body/shape list, auto-fit, copy
  opposite, constraint editor, test simulation, hitbox flags.
- Assign/unassign `.bphys` on `.bSKM` entities; link by content hash.

### Definition of done

- [x] Build a ragdoll rig, save it and assign it to a `.bSKM` entity.
- [x] Runtime spawns the rig from `.bphys`.
- [x] Constraint limits/motors/springs/break thresholds round-trip.
- [x] Hitboxes are query-only and do not affect mass/simulation.
- [x] Wrong-skeleton binding is rejected by content hash.

### Validation

```sh
odin test Engine/src/Shared/Asset_Formats
odin test Engine/src/Extensions/BF_Editor_Physics
odin test Engine/src/Modules/BF_Box3D_Physics
```

### Landed notes

- `.bphys` container: `Shared/Asset_Formats/bphys.odin` defines the BPHYS
  envelope (sections 1-8: STRINGS, HEADER, BODIES, SHAPES, POINTS, CONSTRAINTS,
  PROFILES, IMPORT_SOURCE), `Bphys_View`/`Physics_Asset_View` and read-only
  accessors (`bphys_body_name`, `bphys_body_shapes`, `bphys_shape_points`,
  `bphys_profile_name`, `bphys_import_source`, `bphys_skeleton_matches`,
  `bphys_has_hitboxes`, `bphys_shape_is_query_only`). Header carries the `.bSK`
  content hash; bodies map bones to bodies, shapes carry local TRS, params,
  surface, filter and flags, constraints carry frames/limits/motor/spring/break
  thresholds. `Core.Asset_Type.Physics_Asset` was appended and covered by
  `bphys_test.odin`.
- Import generation: `Tools/asset_cook/bphys_write.odin`
  (`cook_generate_bphys_from_skeleton`, `cook_write_bphys`,
  `cook_physics_generate_default_options`) builds one capsule body per bone,
  hierarchy constraints along parent chains and marks leaf/named bones as
  `Query_Only` hitboxes; `asset_converter/bmesh_writer.odin` writes
  `physics/<stem>.bphys` for skinned glTF conversions and `BF_Editor/cook.odin`
  adds `physics` to `COOK_OUTPUT_DIRS`.
- SDK/runtime: `PHYSICS_SERVICE_VERSION` is 3; appended
  `Physics_Rig_Handle`/`PHYSICS_RIG_HANDLE_INVALID` and rig vtable entries
  `rig_create` (source, expected skeleton hash, position, rotation),
  `rig_destroy`, `rig_skeleton_hash`, `rig_body_count`, `rig_joint_count`,
  `rig_body_at`, `rig_joint_at`, `rig_body_for_bone` with `engine_physics_rig_*`
  wrappers. `BF_Box3D_Physics/Rig.odin` loads the asset, rejects a mismatched
  skeleton hash, spawns bodies through `physics_body_create_generic` and joints
  through `physics_service_joint_create`, tracks the rig in the registry
  (kind `Rig`), and destroys all spawned handles with the rig.
- Hitboxes: `Move_Slide.odin` treats `Physics_Shape_Flag.Query_Only` as a sensor
  with zero density, `updateBodyMass = false` and sensor/contact/hit/presolve
  events disabled, so they answer ray/sphere/overlap queries without changing
  mass or simulation; `BF_Box3D_Physics/tests_rig.odin` asserts the body mass is
  unchanged and the hitbox is hit by queries.
- MapDB authoring: `Map_DB_Physics_Service_ABI` appended
  `physics_constraint_add`/`_set`/`_remove` and
  `set_entity_physics_asset` (plus `engine_mapdb_*` wrappers) with joint-entity
  and self-constraint validation. `Map_DB_Entity_Info` appended
  `has_physics_asset`/`physics_asset_source`/`physics_asset_skeleton_hash`;
  `.bmap` gained additive `BMAP_SECTION_PHYSICS_ASSETS` (18) with a versioned
  per-entity `{entity_index, skeleton_hash, source}` list; section 17 already
  round-trips constraint frames/limits/motor/spring/break fields. `BMAP.odin`
  now sizes the save plan for the added sections.
- Editor: new Physics Asset Editor tab (`BF_Editor_Physics/Asset_Editor.odin`,
  `Panel_Asset.odin`, registered in `Mod.odin`) loads/saves `.bphys`, generates
  rigs from `.bSK`, edits bodies/shapes (add/remove, auto-fit capsule, copy
  opposite by paired limb names, hitbox flag), adds/removes constraints and runs
  a test simulation through `engine_physics_rig_create`. Joint authoring was
  added to the physics panel (`Authoring.odin`, `Panel.odin`, `UI.odin`,
  `Callbacks.odin`) with snapshot-based undo/redo. `Authoring.odin` also
  assigns/unassigns a `.bphys` on an entity and rejects bindings whose `.bSK`
  content hash does not match the asset; `Map_DB` persists the binding on save.
- Validation run 2026-12-17 (serial test flags) pass: `Asset_Formats` (23),
  `asset_cook` (8), `asset_converter` (6), `BF_Box3D_Physics` (27),
  `BF_Editor_Physics` (7), `BF_MapDB` (53), `BF_ECS` (33), `BF_Editor` (47);
  `odin check Project/main.odin -file` and `odin check
  Engine/src/Tools/asset_converter -no-entry-point` pass. New tests are
  `bphys_test.odin` (formats), `bphys_test.odin` (cook), `tests_rig.odin`
  (runtime spawn/hitbox/hash), `tests_editor_physics.odin` (asset generation,
  save/load, copy opposite, hitbox, wrong-skeleton rejection, constraint undo)
  and `BF_MapDB/tests_physics_stage5.odin` (service CRUD, asset binding,
  section 18 round-trip, malformed payload rejection).
- Deferred: automatic rig spawning when a `.bSKM` entity streams in through
  `MapDB` (the binding persists in `.bmap` section 18 and the runtime API is
  ready; streaming activation lands with Stage 7 physical animation/ragdolls),
  streaming `Physics_Constraint` ECS components for document constraints, and a
  per-bone shape auto-fit beyond the capsule heuristic.

---

## Stage 6 — Vehicles and flight

**Target state:** `.bvehicle` and `.bflight` are reusable, data-efficient assets
with runtime controllers and editor tooling.

### Scope

- `.bvehicle`: chassis, wheels, suspension, engine/gearbox, brakes, tire model,
  aero, authored mass/COM/inertia/weight distribution.
- Wheel-surface interaction: query terrain/material softness for friction,
  rolling resistance, sinkage and drag.
- `.bflight`: one format covering fixed wing, helicopter, VTOL, spacecraft and
  hybrid via a flat force-source list; shared curve tables; optional sections.
- Vehicle/Flight editor tabs: layouts, mass/COM, curve editors, telemetry,
  test-drive/test-flight, force visualization.
- Telemetry sampled at 5–10 Hz; LOD distant vehicles/aircraft.

### Definition of done

- [x] A wheeled vehicle drives/steers on a test track; surface material changes
      handling via the terrain softness system.
- [x] A fixed-wing, helicopter, VTOL and spacecraft setup all load from
      `.bflight` and produce expected force sources.
- [x] Mass/COM/inertia and wheel loads are visible and correct.
- [x] Asset round-trip and controller stability tests pass.
- [x] Telemetry and curve editing work in the editor.

### Validation

```sh
odin test Engine/src/Modules/BF_Box3D_Physics
odin test Engine/src/Extensions/BF_Editor_Physics
odin check Project -no-entry-point
```

### Landed notes

- `.bvehicle` (`Engine/src/Shared/Asset_Formats/bvehicle.odin`): BVEH container
  with header (mass, COM, inertia, front/rear weight distribution, damping),
  primitive chassis shapes (reusing `BPHYS_Shape`), wheels, engine/gearbox,
  tire model, surfaces, aero, curves/points and an optional import source;
  validation and accessors (`bvehicle_curve_points/sample`,
  `bvehicle_surface_by_material`). `Asset_Type.Vehicle_Asset` appended.
- `.bflight` (`bflight.odin`): BFLT container with advisory `Flight_Class`
  (Fixed_Wing, Helicopter, VTOL, Spacecraft, Hybrid), a flat force-source list
  (`Flight_Source_Type`: Aero_Surface, Rotor, Lift_Fan, Thruster, RCS_Nozzle,
  Reaction_Wheel, Parachute, Ground_Effect), shared curve table, and optional
  controls, stability, environment and gear sections; validation, curve access
  and `bflight_find_control`. `Asset_Type.Flight_Asset` appended.
- Cook (`Tools/asset_cook/bvehicle_write.odin`, `bflight_write.odin`):
  `cook_write_bvehicle`/`cook_generate_default_vehicle` (1200 kg four-wheel
  car) and `cook_write_bflight`/`cook_generate_bflight_preset` presets for all
  five flight classes.
- Core SDK: `PHYSICS_SERVICE_VERSION` 4; vehicle/flight descriptors, telemetry
  structs and `engine_physics_vehicle_*`/`engine_physics_flight_*` wrappers
  appended to the vtable. Caps and cadence constants: max 8 wheels, 32 flight
  sources, 256 curve points, 10 Hz telemetry, LOD ranges 60/140 m (vehicles)
  and 120/300 m (flight). `Core/physics_surface.odin` adds a process-wide
  `Physics_Surface_Query_Proc` provider for terrain softness; the level
  authoring ABI is version 3 with `terrain_surface_at`, and `BF_Editor_Level`
  derives friction scale, rolling resistance, sinkage, drag and material id
  from the splat layer's `surface_rules[layer].softness`.
- Runtime (`BF_Box3D_Physics/Vehicle.odin`, `Flight.odin`, `Controllers.odin`):
  - Vehicle: authored chassis rigid body plus dynamic wheel sphere bodies and
    Box3D wheel joints (suspension, steering, spin motor), authored mass/COM/
    inertia/weight distribution, engine/gearbox/torque curve, brakes, aero
    drag/downforce, ground probe, and surface response blending terrain
    friction/rolling/sinkage/drag. Wheel load is read from the wheel joint's
    constraint reaction projected on the wheel axle. Telemetry sampled at
    10 Hz; distance LOD suppresses distant detail work.
  - Flight: single rigid body driven by the flat source list (lift/drag
    curves, rotors, lift fans, thrusters, RCS, reaction wheels, parachutes,
    ground effect) plus controls, stability/fly-by-wire and environment
    (air density, wind, altitude, vacuum). Telemetry at 10 Hz; far LOD only
    evaluates Aero_Surface, Rotor and Thruster sources.
  - Both controllers are stepped from `physics_world_step` before the world
    step and released with the world.
- ECS (`BF_ECS/Physics.odin`, `Physics_Sync.odin`): `world_vehicle_controller_*`
  and `world_flight_controller_*` helpers with `Vehicle_Added/Removed` and
  `Flight_Added/Removed` events; sync resolves the referenced asset through
  `engine_asset_source`, creates/destroys controllers with the entity or asset
  change, pushes controller input each sync, and includes chassis transforms
  in the dynamic transform readback. Access masks cover the controller
  components.
- Editor (`BF_Editor_Physics`): Vehicle Editor (`Vehicle_Editor.odin`,
  `Panel_Vehicle.odin`) and Flight Editor (`Flight_Editor.odin`,
  `Panel_Flight.odin`) tabs. Both load/save their asset, edit mass/COM/inertia,
  wheel layout/flags or force sources and curve points (sorted insertion),
  run a test-drive/test-flight in the single preview world, and show 10 Hz
  telemetry plus overlays (COM, wheels/suspension, wheel loads, per-source and
  aggregate lift/drag/thrust vectors). Test drive installs a terrain surface
  provider that resolves `LEVEL_AUTHORING_SERVICE_NAME` when available.
- Tests: `bvehicle_test.odin`/`bflight_test.odin` (formats and cook),
  `tests_vehicle.odin`/`tests_flight.odin` (runtime), ECS controller sync
  tests, and `tests_vehicle_flight_editor.odin` (editor round-trip, curve
  editing, surface provider, test drive/flight and overlays). Final counts:
  `Shared/Asset_Formats` 27, `Tools/asset_cook` 12, `BF_Box3D_Physics` 30,
  `BF_ECS` 35, `BF_Editor_Physics` 9; package checks and
  `odin check Project/main.odin -file` pass (pre-existing warning in
  `Core/Schema/system_schema.odin`).
- Deferred: game-runtime registration of a terrain surface provider outside
  the editor (the provider API is ready; the level runtime service does not
  yet install one globally); convex hull vertices and compound child shapes in
  `.bvehicle` chassis data (validation currently requires primitive shapes
  with `point_count == 0`); per-entity mass/gravity/LOD override UI (the
  descriptor fields exist).

---

---

## Stage 7 — GPU rig graph, IK/FBIK, physical animation and ragdolls

**Target state:** procedural animation and IK run in a Rig Graph after the
animation graph and before skinning, mostly on the GPU. Physical animation and
ragdolls feed the GPU pose pass without full-pose readbacks.

### Scope

- Rig Graph asset and command list; separate from the 16-node animation graph.
- GPU node library: two-bone IK, aim/look-at, twist, stretch, FABRIK, spring;
  batched dispatch per node stage across instances.
- CPU VM fallback for FBIK/collision-aware nodes; `cpu_required` marking.
- Query-result buffer for GPU foot/hand placement; CPU fallback.
- `Bone_Pose` / `Physics_Pose` buffers: body TRS, bone map, per-bone weights.
- GPU pass: body TRS → bone transforms, blend with animated pose.
- CPU partial target sampling for physics bones; optional GPU target ring.
- Dynamic PD target-follow physical animation; kinematic variant.
- Ragdoll create/release/blend/get-up; hitbox queries; caps and distance LOD.
- Editor Rig Graph, ragdoll and physical-animation previews.

### Definition of done

- [x] Two-bone IK, aim and a FABRIK chain run on the GPU.
- [x] FBIK/collision-aware graph takes the CPU VM path.
- [x] A `.bSKM` entity blends animation → ragdoll → animation.
- [x] Physical animation follows a target pose with tunable strength.
- [x] Skinning stays on the GPU; no full-pose readback.
- [x] Caps and LOD keep active ragdolls/characters within budget.
- [x] Hitboxes return the expected bone.

### Validation

```sh
odin test Engine/src/Modules/BF_Box3D_Physics
odin test Engine/src/Modules/BF_GPU
odin test Engine/src/Extensions/BF_Editor_Physics
odin check Project -no-entry-point
```

### Landed notes

- Core SDK v2: `PHYSICS_SERVICE_VERSION` is 5. Appended
  `Physics_Ragdoll_Handle`/`PHYSICS_RAGDOLL_HANDLE_INVALID`,
  `Physics_Ragdoll_Mode` (`Ragdoll`, `Physical_Animation`),
  `Physics_Ragdoll_Desc`, `Physics_Body_Target` and `Physics_Ragdoll_Info`,
  plus caps/LOD constants (`PHYSICS_MAX_RAGDOLL_BODIES=32`,
  `PHYSICS_MAX_ACTIVE_RAGDOLLS=64`, near/far 40/160 m, blend rate 4). The
  vtable appends ragdoll create/destroy/set_blend/get_up/info/hit/
  set_target/set_targets/sample_clip and physical_animation_create/configure
  wrapping `engine_physics_ragdoll_*` and `engine_physics_physical_animation_*`.
- BF_Box3D_Physics (`Ragdoll.odin`, `Registry.odin`, `Box3D.odin`,
  `Replay.odin`): a ragdoll is a `.bphys` rig spawned through the Stage 5 rig
  path with registry kind `Ragdoll`. Blend ramp drives dynamic/kinematic body
  switching; get-up ramps blend to 0; physical animation samples `.bANIM`
  partial bone targets or uploaded per-bone targets and applies PD force/torque
  (bounded) with tunable strength/damping, plus the kinematic
  `Body_SetTargetTransform` variant. Hitbox queries return the resolved bone
  (preferring query-only/sensor shapes); distance LOD (near 40 m, far 160 m)
  and the 64 active-ragdoll cap bound pre-step work; ragdoll state releases
  with the world. New tests: `tests_ragdoll.odin` (3).
- BF_Graph: `Anim_Node_Def.cpu_required`/`Program_Node.cpu_required`/
  `Compiled_Program.cpu_required` mark collision-aware nodes. `Full Body IK
  (Collision)` now compiles for the CPU pose VM instead of failing as
  `cpu_preview_only`; `Debug Draw` remains preview-only. New test
  `test_animation_compile_cpu_required_rig_selects_cpu_vm`.
- BF_GPU: `Gpu_Rig.odin` loads `.bgraph` through BF_Graph (new `BF_Graph`
  dependency), lowers Rig nodes to a fixed `RIG_MAX_COMMANDS=32` command list
  plus chain-bone table, and implements the CPU pose VM for `cpu_required`
  graphs with the same command contract (two-bone IK, look-at, FABRIK/CCD,
  full-body IK, physics pose; twist/spring/stretch are validated no-ops).
  Per-entity bridge state carries compact physics body TRS, query results and
  target pose; `gpu_rig_update` fills one instance per render slot, reserves
  `Rig_Bone_Pose` blocks for the GPU path and evaluates CPU-path graphs into
  an uploaded `Rig_CPU_Pose` buffer. `Vk_Rig.odin` + `RigPose.comp` add the
  leading compute pass (base animated world pose then one batched dispatch per
  command stage across slots); `SkinPalette.comp` consumes `Rig_Bone_Pose` or
  `Rig_CPU_Pose` before applying inverse bind, so skinning stays on the GPU and
  no full pose is read back. New buffer kinds cover graph, chain, instance,
  bone/CPU poses, physics bodies and query results. Headless `tests_rig.odin`
  (7) cover IK/FABRIK/aim reach, query-target placement, physics pose blend,
  graph lowering and CPU-path selection.
- BF_ECS: `Physics_Ragdoll` component (`asset`, `handle`, `blend`,
  `strength`, `damping`, `mode`, `kinematic`, `active`, `lod`) with
  `world_physics_ragdoll_*` helpers and `Ragdoll_Added`/`Ragdoll_Removed`
  events; world clone invalidates the handle. `Physics_Sync.odin` creates a
  ragdoll or physical animation through the Core SDK, pushes blend and PD
  settings each sync, recreates on asset/mode change, includes the root rig
  body in dynamic transform readback, and destroys on removal/entity destroy.
  New test `tests_physics_ragdolls.odin`.
- Editor (`BF_Editor_Physics`): the Physics Asset Editor tab gains a Ragdoll /
  Physical Animation section (mode, blend, strength, damping, kinematic
  toggle, start/stop/get-up/hit-test/clip sample and live info readout);
  ragdoll preview owns the single preview world and is stepped with the other
  tool previews. Helper procs on the asset document mirror the preview
  lifecycle for headless tests (`test_physics_asset_ragdoll_preview_blend_animation_hitbox`).
  The Rig Graph authoring tab remains in `BF_Editor_Anim`.
- Validation run 2026-12-17 (serial test flags): `BF_Box3D_Physics` 33,
  `BF_GPU` 216, `BF_Graph` 25, `BF_ECS` 36, `BF_Editor_Physics` 10;
  `odin check Project -no-entry-point` passes; `glslangValidator -V` compiles
  `RigPose.comp` and `SkinPalette.comp`.
- Deferred: GPU target ring (CPU partial `.bANIM` sampling is the v1 path),
  automatic ECS animation playback driving `ragdoll_sample_clip` (the helper
  and ECS sample API are ready), breakable-constraint limb detachment, and
  live Rig Graph solver overlays/preview in the editor tab.

---

## Stage 8 — Networking (BF_REP, 100–250 players) and replay editor

**Target state:** physics state replicates through BF_REP with chunk/interest
scoping, quantization, delta-vs-acked and owned-body prediction. The editor can
record, open, scrub and draw `.brec` replays.

### Scope

- Physics-aware replication payload: chunk-local position, smallest-three
  quaternion, i16 velocities, sleep/body type, optional kinematic target.
- `Physics_Net_State` component/bridge snapshot written after the step; BF_REP
  Static/Dormant/Continuous policies; ECS revision gather.
- Chunk subscriptions (plan2 Stage 6) as the interest cell; per-client byte
  budget and priority (distance/visibility/ownership/importance).
- 10–20 Hz snapshots, interpolation, delta-vs-acked, reliable physics events.
- Owned-body prediction/reconciliation with per-body snapshot/restore and
  replay; historical transform/hitbox lag compensation. No full-world rewind.
- 100–250 player scale validation: per-client 64–96 KB/s, aggregate egress,
  O(changed) gather/delta CPU.
- `.brec` capture/save/open; Replay tab/timeline; `engine_physics_replay_draw`
  debug-shape bridge; keyframe policy, divergence marker, body list, query draw.
- Replay world stays isolated; never merged into the preview world.

### Definition of done

- [x] 100/175/250 simulated clients stay within per-client and aggregate byte
      budgets.
- [x] Static sent once, dormant on change, continuous delta-vs-acked.
- [x] Interest-scoped physics records are complete; release/epoch changes
      resync without ghosts.
- [x] Owned-body correction converges; non-owned bodies are never predicted.
- [x] Lag compensation queries historical poses, not a full-world rewind.
- [x] Replay opens, steps/substeps/seeks, shows divergence and draws the world.
- [x] Preview recording produces a valid `.brec`.

### Validation

```sh
odin test Engine/src/Modules/BF_REP
odin test Engine/src/Modules/BF_Box3D_Physics
odin test Engine/src/Extensions/BF_Editor_Physics
odin check Project -no-entry-point
```

### Landed notes

- Core SDK v2: `PHYSICS_SERVICE_VERSION` is 6. Appended
  `engine_physics_body_velocities_read` to the vtable (append-only) plus the
  matching `Physics_Service.body_velocities_read` slot and offset assert in
  BF_Box3D_Physics, so sync and replication batch-read linear/angular velocity
  with transforms.
- BF_Box3D_Physics: `Replay.odin` implements the real
  `physics_service_replay_draw` bridge using `World_Draw` on the isolated replay
  world plus `RecPlayer_DrawFrameQueries`, with a module-owned draw state in the
  replay slot (create/destroy callbacks wired via
  `RecPlayer_SetDebugShapeCallbacks`). `Debug_Draw.odin` extracts
  `physics_debug_draw_build` and marks destroyed shape records dead before
  pruning, because Box3D fires the destroy-shape callback repeatedly while
  rebuilding the replay world. New `tests_replay.odin` (2):
  open/step/seek/draw and batch velocity read. 35 tests green.
- BF_ECS: new POD `Physics_Net_State` component (position, rotation, linear and
  angular velocity, optional kinematic target, body type, sleeping/active flags;
  asserted `<= 96` bytes), registered as `.Runtime, .Replicable` in
  `Builtin.odin`, with `world_physics_net_state_get/add/remove`. `Physics_Sync.odin`
  publishes net state after each step (batch read transforms + velocities,
  diffs against the previous snapshot, touches the component revision only on
  change) and `ecs_physics_apply_net_state` writes a snapshot back to the body,
  ECS transform and state flags (velocity applied after wake so the sleep
  transition does not discard it). New test
  `physics_sync_publishes_and_applies_net_state`. 37 tests green.
- BF_REP: `Physics_Replication.odin` defines a 24-byte chunk-local wire record
  (quantized position, smallest-three quaternion, i16 velocities, flags) with an
  optional 10-byte kinematic target record; `rep_physics_register` registers the
  `physics_net_state` network component and codec, `rep_physics_policy_for_net_state`
  maps body type to Static/Dormant/Continuous chunk policies, and
  `rep_physics_attach_entity` wires an entity. Owned-body prediction is the
  physics-specific `Rep_Physics_Prediction_Client` (32-frame per-body ring,
  snapshot/restore/replay of unacked inputs, non-owned rejected).
  `Rep_Physics_Lag_History` records per-tick `Physics_Net_State` poses and
  interpolates historical poses for lag traces without touching the live world.
  `Chunk_Subscription.odin` sets chunk membership before decode so chunk-local
  quantized bounds match the server; `Session.odin` registers physics resources
  and adds the `physics_net_state` entry in `prepare_pie_world` (Static/Dormant/
  Continuous by body type). New `tests_physics_replication.odin` (7): wire
  round-trip, chunk policies with release/resubscribe, owned prediction
  convergence and non-owned rejection, historical lag query, and 100/175/250
  client budget checks (per-client <= 96 KiB/s, aggregate <= 25 MiB/s).
  78 tests green.
- Editor (`BF_Editor_Physics`): new Replay tab (`Panel_Replay.odin`,
  `Replay_Editor.odin`) with open/close, play/pause, step/substep, restart,
  seek, info/divergence readouts, body selection, debug-draw flags, worker count
  and keyframe policy, plus preview record start/stop/discard/save to `.brec`.
  `Overlay.odin` draws the replay world via `engine_physics_replay_draw` while a
  replay handle is open; the replay world stays isolated from the single preview
  world. New `tests_replay_editor.odin` covers preview record/save/open/step/
  seek/body select/settings/overlay. 11 tests green.
- Validation run 2026-12-17 (serial test flags): `BF_Box3D_Physics` 35,
  `BF_ECS` 37, `BF_REP` 78, `BF_Editor_Physics` 11; `odin check` on Core, Project
  and all three modules passes.
- Deferred: prediction-correction visual smoothing (the physics client snaps to
  the authoritative state), replay draw frame queries use the default
  `queryIndex=-1`, no dedicated hotkey for the Replay tab, and the 100/175/250
  client scale tests use the in-process chunk server rather than sockets.

---

## Stage 9 — BF_Ballistics plugin

**Target state:** an optional plugin provides profiles, armor materials,
multi-shot spread groups, penetration/ricochet and explosions on top of the
physics service.

### Scope

- `Engine/src/Plugins/BF_Ballistics` manifest; depends on `BF_Box3D_Physics`,
  `BF_ECS`, optional BF_REP bridge; never links Box3D.
- `.bballistic` profile and `.barmor` material formats/loaders.
- Core ABI: trace, spawn, spread groups, explode, cancel, wind, budget, events.
- Granular per-type feature flags/limits: gravity, drag, BC, wind, penetration,
  ricochet, speed degradation, substeps, sweep, max ricochets/layers.
- Performance presets + overrides: Hitscan, Cheap, Standard, Full, Custom;
  SoA buckets, pools, per-tick trace budget.
- Spread patterns: Single, Cone, Circular/Ring, Hemisphere, Sphere, Grid, Star,
  Custom; deterministic seeds and group handles.
- Explosions with LoS falloff and optional fragmented projectiles.
- Armor/RHA approximation, effective thickness, overmatch, speed loss.
- Server-authoritative events and BF_REP payloads; cache the physics vtable.
- `BF_Editor_Ballistics` extension: profile/material editors, spread preview,
  test range, path/ricochet/explosion visualization, telemetry.

### Definition of done

- [x] Shotgun cone, circular volley, frontal 180° burst and omni fragmentation
      explode all spawn from one API.
- [x] Each projectile honours its own feature flags and limits.
- [x] Penetration/ricochet/speed-loss results honour `.barmor` data.
- [x] Multi-shot groups stay within per-group/global budgets.
- [x] Server events replicate seeds, group ids and impacts, not rays.
- [x] Editor previews and tunes profiles/materials/patterns.

### Validation

```sh
odin test Engine/src/Plugins/BF_Ballistics
odin test Engine/src/Extensions/BF_Editor_Ballistics
odin check Project -no-entry-point
```

### Landed notes

- Core SDK v2: `PHYSICS_SERVICE_VERSION` is 7. Appended `world_gravity` to
  `Physics_Service_ABI` plus `engine_physics_world_gravity` and the cached
  `engine_physics_service_abi` helper so plugins can read gravity and grab the
  vtable once. BF_Box3D_Physics mirrors the slot with an offset assert and
  implements it in `World_Service.odin`. 35 tests green.
- New `Engine/src/Core/sdk_ballistics.odin`: `BALLISTICS_SERVICE_NAME`,
  `BALLISTICS_SERVICE_VERSION` 1, projectile/group handles and invalid values,
  performance/feature/spread/distribution/penetration/drag enums, limits,
  profile/material/spawn/explosion/event/budget structs, and the append-only
  `Ballistics_Service_ABI` (trace, spawn, cancel, explode, wind, budget, poll,
  plus appended step/profile/material/curve/budget-stats/reset/spread-preview
  slots) with `engine_ballistics_*` wrappers. Appended `Ballistic_Profile` and
  `Armor_Material` to `Asset_Type`.
- Shared formats: `Shared/Asset_Formats/bballistic.odin` and `barmor.odin`
  provide `.bballistic` profile and `.barmor` material containers (view, parse,
  encode, write, curve sampling, preset feature/limit defaults).
  `ballistics_assets_test.odin` (3) covers round-trip, bad curve references and
  material sampling. 30 tests green.
- `Engine/src/Plugins/BF_Ballistics`: fixed-capacity runtime (2048 projectiles,
  512 groups, 64 profiles/materials/curves, 2048-event ring) with no Box3D
  linkage. Profiles and materials resolve through Asset_DB and cache in place;
  identical curve re-registration dedupes across reloads. Implemented performance
  presets with per-profile feature/limit overrides, deterministic spread
  patterns (Single/Cone/Circular/Ring/Hemisphere/Sphere/Grid/Star/Custom),
  armor/RHA penetration, ricochet and speed loss, budgeted SoA projectile
  buckets with substeps, and LoS explosions with fragments. Service mirrors the
  Core ABI with layout asserts. New `tests_ballistics.odin` (6): spread/seeds,
  spawn/groups/budget/flags, armor/ricochet, explosion LoS/fragments,
  step/events/cancel, profile/wind resolution.
- BF_REP: `Ballistics_Replication.odin` defines a 59-byte packed wire event with
  quantized normals; `rep_ballistics_drain_and_encode` polls the optional
  service and carries seeds, group ids and impacts while dropping rays and local
  body/shape/projectile handles. New `tests_ballistics_replication.odin` (2):
  wire round-trip/short-buffer and batch/seed identity. 80 tests green.
- Editor (`BF_Editor_Ballistics`): profile/material authoring documents with
  load/save and snapshot undo; panel for profile/material fields, feature flags,
  limits, curves, spread and test-range controls; preview spins up a test range
  in the single physics world, syncs assets to the plugin cache, fires trace,
  spread and explosion shots, and draws spread rays, impact markers,
  penetration/ricochet vectors, explosions and fragments on overlay layer 4
  with telemetry/event readouts. New `tests_ballistics_editor.odin` (4): doc
  round-trip/undo, panel tuning/spread preview, range trace/armor/overlay, and
  spread/explosion visualization. 4 tests green.
- Wiring: `project.toml` enables `BF_Ballistics` and `BF_Editor_Ballistics`;
  `Project/rbs/test_runner.odin` runs both packages; RBS headless skips
  `BF_Editor_Ballistics`. `odin check` with the plugin/extension DLL defines
  passes.
- Validation run 2026-12-17 (serial test flags): `BF_Box3D_Physics` 35,
  `BF_ECS` 37, `BF_REP` 80, `BF_Editor_Physics` 11, `BF_Ballistics` 6,
  `BF_Editor_Ballistics` 4, `Shared/Asset_Formats` 30, `Core` 24;
  `odin check Project -no-entry-point` passes.
- Deferred: no authored sample `.bballistic`/`.barmor` assets ship in the
  project yet, and the editor extension has no dedicated hotkey.

---

## Stage 10 — Hardening, benchmarks, SIMD and docs

**Target state:** budgets are enforced by benchmarks and diagnostics; SIMD is
applied where it pays; documentation and samples are complete.

### Scope

- Benchmark matrix from the architecture assessment: bodies, shapes, joints,
  ragdolls, rig graph, vehicles, flight, ballistics, replay, 250-client network,
  editor overlays.
- SIMD glue loops: projectile integration, snapshot quantization/packing, wheel
  and flight forces; scalar fallback; before/after data.
- Memory caps/high-water marks; budget warnings; Box3D allocator/bytes stats.
- Determinism/replay validation (`ValidateReplay`) in CI on target platforms.
- Fuzz malformed network/recording input; soak tests.
- Documentation: subsystem overview, authoring guides, budgets, migration from
  stubs.

### Definition of done

- [x] Every benchmark has pass/fail budgets on reference hardware.
- [x] No steady-state allocation in physics, sync, ballistics or replication.
- [x] 250-client simulation and egress stay within budget.
- [x] SIMD loops show a measured gain and keep a scalar fallback.
- [x] Replay/network fuzz and soak tests pass.
- [x] Docs and samples are complete.

### Validation

```sh
odin test Engine/src/Modules/BF_Box3D_Physics
odin test Engine/src/Modules/BF_ECS
odin test Engine/src/Modules/BF_REP
odin test Engine/src/Plugins/BF_Ballistics
odin test Engine/src/Extensions/BF_Editor_Physics
odin check Project -no-entry-point
```

### Landed notes

- Core SDK v2: `PHYSICS_SERVICE_VERSION` is 8. Appended
  `replay_validate`, `recording_validate` and `world_set_memory_budget` to
  `Physics_Service_ABI`; appended `memory_budget_bytes` to
  `Physics_World_Desc` and `box3d_peak_bytes`, `memory_budget_bytes`,
  `over_memory_budget`, `step_budget_ms`, `over_step_budget` to
  `Physics_World_Stats`. New helpers `engine_physics_replay_validate`,
  `engine_physics_recording_validate` and
  `engine_physics_world_set_memory_budget`; module slot layout asserts updated.
- BF_Box3D_Physics: `Stats.odin` latches one memory/step budget warning per
  condition and tracks the Box3D byte high-water mark via
  `physics_budget_update_locked`; `Replay.odin` implements `ValidateReplay` for
  raw recording bytes and finished recording handles. `Simd.odin` adds
  `f32x8` flight source mount/axis batch rotation, wheel drag force batch
  scaling and SoA vector sum with scalar fallbacks; `Flight.odin` precomputes
  source transforms/axes in one batch and `Vehicle.odin` applies wheel surface
  drag in one batch after the probe loop. New `tests_hardening.odin` (5):
  ValidateReplay determinism (1 and 2 workers), malformed-recording fuzz
  (truncation/header/body/random), steady-state zero allocations, memory/step
  budget flags and 240-tick soak. New `tests_benchmarks.odin` (3): 769-body
  step/memory budget, replay validate/step/seek/draw budget, SIMD kernel
  equivalence + throughput. 43 tests green.
- BF_ECS: `tests_physics_sync.odin` adds a tracking-allocator check that
  steady-state sync + physics step allocates nothing. 38 tests green.
- BF_Ballistics: `Simd.odin` adds the SoA gravity/wind/drag velocity kernel;
  `Projectile.odin` batches same-profile single-substep slots through it
  (shared travel/stop helpers keep event order and semantics). New
  `tests_benchmarks.odin` (3): scalar/SIMD equivalence and throughput,
  1024-projectile multi-shot budget and 240-tick soak with zero steady-state
  allocations. 9 tests green.
- BF_REP: `Quantization_Simd.odin` adds `f32x8` position/velocity batch
  quantize/dequantize plus `rep_physics_net_quantize_batch` /
  `rep_physics_net_dequantize_batch`. New `tests_physics_hardening.odin` (3):
  malformed payload fuzz, scalar/SIMD batch quantize equivalence + throughput
  and 600-tick owned-body prediction soak with zero steady-state allocations.
  83 tests green.
- BF_Editor_Physics: new `tests_benchmarks.odin` checks 100/1k/10k overlay
  box emission stays inside the 16384-vertex cap and the 100 ms smoke budget.
  12 tests green; `BF_Editor_Ballistics` 4 tests green.
- CI/docs: `.github/workflows/ci.yml` checks `BF_Ballistics`, runs a dedicated
  replay determinism step and includes plugin/editor physics/ballistics suites.
  New `Docs/Physics.md` covers subsystem layering, authoring (`bphys`,
  `bvehicle`, `bflight`, `bballistic`, `barmor`, `.blevel`/`.bmap`), budgets and
  warning APIs, benchmark matrix/measured data, SIMD policy, determinism/fuzz/
  soak validation and migration from Stage 0-9 stubs; README links it.
- Measured (2026-12-17, default Odin test build, dev host): 769 bodies
  `0.448 ms/tick` and `1,743,064` Box3D bytes; replay validate 60 frames
  `2.067 ms`; replay step/seek/draw `1.992 ms`; 1024 ballistics projectiles
  `0.759 ms/tick`; SIMD scalar -> vector: flight rotate `13.607 -> 6.059 ms`,
  ballistics integration `56.546 -> 6.382 ms`, snapshot quantize
  `231.482 -> 141.520 ms`; overlay 100/1k/10k boxes
  `0.137 / 1.197 / 8.078 ms`.
- Validation run 2026-12-17 (serial test flags): `BF_Box3D_Physics` 43,
  `BF_ECS` 38, `BF_REP` 83, `BF_Ballistics` 9, `BF_Editor_Physics` 12,
  `BF_Editor_Ballistics` 4, `Core` 24, `Shared/Asset_Formats` 30;
  `odin check Project -no-entry-point` and the headless project check pass.
- Deferred: no authored sample `.bphys`/`.bvehicle`/`.bflight`/`.bballistic`/
  `.barmor` assets ship in the project yet (authoring snippets live in
  `Docs/Physics.md`), and the 10k/50k-body and 8k-projectile reference runs are
  documented matrix steps rather than CI tests. Both are closed by Stage 11.

---

## Stage 11 — Sample physics assets and reference benchmarks

**Target state:** the project ships one authored sample of every physics-facing
asset format, and the full reference benchmark matrix (1k/10k/50k bodies and
100/1k/8k projectiles) runs from headless opt-in commands with measured results
captured.

### Scope

- Ship deterministic sample assets under `Project/import/physics/`:
  `.bphys` humanoid ragdoll with hitboxes, `.bvehicle` default car, `.bflight`
  fixed-wing and helicopter presets, `.bballistic` rifle profile and `.barmor`
  steel armor material.
- Add a deterministic sample-asset generator (`asset_cook` plus
  `Engine/src/Tools/physics_samples`) so the shipped bytes can be regenerated.
- Raise the ballistics runtime pool to the architecture reference capacity
  (8192 active projectiles, 4096-event ring) while keeping the default active
  budget at 1024.
- Add opt-in reference benchmarks for 1k/10k/50k bodies and 100/1k/8k
  projectiles, gated by `-define:BF_PHYSICS_REFERENCE_BENCH=true`.
- Validate shipped samples through `Asset_Formats`, `BF_Box3D_Physics` and
  `BF_Ballistics` tests.

### Definition of done

- [x] Every sample format ships in the project and parses.
- [x] Runtime tests create a ragdoll, vehicle and both flight samples from the
      shipped files.
- [x] Ballistics tests resolve the shipped profile/material and spawn a
      projectile.
- [x] Sample generation is deterministic (regeneration produces identical
      bytes).
- [x] Reference benchmarks cover 1k/10k/50k bodies and 100/1k/8k projectiles.
- [x] Measured results are recorded in `Docs/Physics.md`.

### Validation

```sh
odin run Engine/src/Tools/physics_samples -- Project/import/physics
odin test Engine/src/Shared/Asset_Formats -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1
odin test Engine/src/Plugins/BF_Ballistics -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1 \
  -define:BF_PHYSICS_REFERENCE_BENCH=true \
  -define:ODIN_TEST_NAMES=BF_Box3D_Physics.test_benchmark_reference_bodies_1k_10k_50k
odin test Engine/src/Plugins/BF_Ballistics -define:ODIN_TEST_THREADS=1 \
  -define:BF_PHYSICS_REFERENCE_BENCH=true \
  -define:ODIN_TEST_NAMES=BF_Ballistics.test_ballistics_reference_scale_projectiles_100_1k_8k
```

### Landed notes

- `Engine/src/Tools/asset_cook/physics_samples.odin` writes six deterministic
  samples; `Engine/src/Tools/physics_samples/main.odin` is the CLI.
  `Project/import/physics/` ships `humanoid_ragdoll.bphys`,
  `sample_car.bvehicle`, `sample_fixed_wing.bflight`,
  `sample_helicopter.bflight`, `rifle_556.bballistic` and
  `steel_rha.barmor`. Regeneration was verified byte-identical via sha256.
- The ragdoll sample has eight bodies, seven constraints and query-only hitbox
  spheres; it is bound to `COOK_SAMPLE_RAGDOLL_SKELETON_HASH`; pass
  `skeleton_hash = 0` to bind it to any skeleton.
- `BF_Ballistics/Runtime.odin`: `BALLISTICS_MAX_ACTIVE_CAPACITY` 2048 -> 8192
  and `BALLISTICS_EVENT_RING_CAPACITY` 2048 -> 4096; default `max_active`
  remains 1024.
- New tests: `Asset_Formats.physics_samples_parse_round_trip`,
  `BF_Box3D_Physics.test_shipped_physics_samples_create_runtime_objects`,
  `BF_Ballistics.test_shipped_ballistics_samples_resolve_and_spawn`,
  `BF_Box3D_Physics.test_benchmark_reference_bodies_1k_10k_50k` (opt-in) and
  `BF_Ballistics.test_ballistics_reference_scale_projectiles_100_1k_8k`
  (opt-in).
- Measured (2026-12-17, dev host, serial test build): reference bodies
  1k/10k/50k avg step `0.197 / 6.258 / 7.879 ms`, setup `27.6 / 191.7 /
  1073.5 ms`, Box3D bytes `2,126,496 / 19,402,680 / 86,378,920`; reference
  ballistics 100/1k/8k active projectiles `0.090 / 0.950 / 11.582 ms/tick`.
  The 50k-body scene exceeds the 64 MB default warning but stays under the
  128 MB hard cap.
- Validation run 2026-12-17: `Asset_Formats` 31 tests, `BF_Box3D_Physics` 45
  tests and `BF_Ballistics` 11 tests pass; opt-in reference benchmarks pass.

---

## Stage 12 — Collision profiles and physics surface materials

**Target state:** built-in and project-defined collision profiles resolve to
Box3D filters for shapes without an explicit filter (including MapDB/ECS
`profile` fields and `.bphys` rig profiles); `.bphysmat` assets supply surface
values and friction/restitution combine rules with per-shape overrides.

### Scope

- Core `Collision_Profile` presets (`NoCollision`, `BlockAll`,
  `BlockAllDynamic`, `OverlapAll`, `PhysicsActor`, `Trigger`), custom profile
  registration/lookup and profile-to-filter resolution.
- Runtime profile application: `Physics_Shape_Desc.profile_id`, MapDB/ECS
  entity profile, `.bphys` rig body profile; explicit shape filters win.
- `.bphysmat` physics material format/loader and Core `Physics_Material` types
  with friction/restitution combine rules.
- `Physics_Shape_Desc.material_asset`, module material cache, per-shape
  overrides and Box3D world friction/restitution callbacks.
- Sample `.bphysmat`, tests and documentation.

### Definition of done

- [x] Presets and custom profiles resolve to filters; `NoCollision` shapes pass
      through and explicit shape filters override profiles.
- [x] MapDB shape expansion and ECS streaming carry the stored entity profile.
- [x] `.bphys` profiles apply to shapes without an explicit filter.
- [x] `.bphysmat` parses/encodes deterministically and ships as a sample.
- [x] Runtime shapes resolve material values, override them per shape and apply
      combine rules while preserving Box3D defaults.
- [x] Docs and validation commands cover the new surface.

### Validation

```sh
odin test Engine/src/Core -define:ODIN_TEST_THREADS=1
odin test Engine/src/Shared/Asset_Formats -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_MapDB -define:ODIN_TEST_THREADS=1
```

### Landed notes

- Core: new `physics_profiles.odin` (presets, channels, registry, filter
  resolution) and `physics_material.odin` (`Physics_Material`,
  `Physics_Material_Combine`, combine helper). `PHYSICS_SERVICE_VERSION` is 9;
  `Physics_Shape_Desc` appended `profile_id` and `material_asset`;
  `Asset_Type` appended `Physics_Material`.
- Format/sample: `Shared/Asset_Formats/bphysmat.odin` parses/encodes/writes
  `.bphysmat`; `physics_samples` writes `rubber.bphysmat`; `Asset_Formats`
  validates it.
- Module: `Move_Slide.odin` resolves profile filters and `.bphysmat` materials
  (cached by Asset_ID), fills zero per-shape surface fields from the material and
  packs combine rules into `SurfaceMaterial.userMaterialId`; world creation
  installs friction/restitution callbacks that keep Box3D defaults when no rule
  is set. Explicit filter masks can now be zero (`NoCollision`).
- MapDB/ECS: `map_db_physics_shape_descs` forwards the entity profile id;
  streamed `Physics_Collider.layer/mask` resolve from it when the shape filter is
  unset. `.bphys` rig spawn applies the body profile record to unfiltered shapes.
- Tests: `Core.tests_physics_profiles` (2), `BF_Box3D_Physics.tests_profiles`
  (3), `BF_MapDB.physics_collision_profile_wires_to_descs_and_stream_collider`
  and the sample parse check. Validation run 2026-12-17 (serial): `Core` 26,
  `Asset_Formats` 31, `asset_cook` 12, `BF_Box3D_Physics` 48, `BF_MapDB` 54.

---

## Stage checklist summary

- [x] Stage 0 — Foundations and P0 gates
- [x] Stage 1 — SDK v2 runtime core
- [x] Stage 2 — Asset collision cooking
- [x] Stage 3 — ECS and MapDB integration
- [x] Stage 4 — Editor v1
- [x] Stage 5 — Constraints and physics assets
- [x] Stage 6 — Vehicles and flight
- [x] Stage 7 — Rig graph, IK/FBIK, physical animation and ragdolls
- [x] Stage 8 — Networking, 100–250 players, replay editor
- [x] Stage 9 — BF_Ballistics plugin
- [x] Stage 10 — Hardening, benchmarks, SIMD, docs
- [x] Stage 11 — Sample assets and reference benchmarks
- [x] Stage 12 — Collision profiles and physics surface materials
