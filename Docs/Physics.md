# Bifrost Physics Subsystem

Box3D-backed rigid body physics, ECS integration, authoring formats, ballistics
and editor tooling. This document is the Stage 12 reference for the subsystem:
overview, authoring, budgets, SIMD glue, validation and migration.

Related design documents:

- `Plans/box3d-physics-architecture-outline.md` - architecture and performance
  assessment (Part I and Part II).
- `Plans/box3d-physics-integration-plan.md` - stage plan and landed notes.

---

## 1. Subsystem overview

### Layering

| Layer | Package | Role |
| --- | --- | --- |
| Core SDK | `Engine/src/Core/sdk_physics.odin`, `physics_profiles.odin`, `physics_material.odin` | Append-only `Physics_Service_ABI` v9, handles, descriptors, stats, recording/replay, budget warnings, collision profiles, material combine rules. |
| Physics module | `Engine/src/Modules/BF_Box3D_Physics` | The only package linking `vendor:box3d`. Owns one default world, handle registry, fixed-step runtime, event ring, recording/replay, vehicles, flight, rigs, ragdolls. |
| ECS sync | `Engine/src/Modules/BF_ECS/Physics*.odin` | Compact POD components (`Physics_Body`, `Physics_Collider`, `Physics_Constraint`, `Physics_Net_State`, controllers, ragdolls) and active/dirty sync. |
| Replication | `Engine/src/Modules/BF_REP/Physics_Replication.odin` | Chunk-local quantized net state, Static/Dormant/Continuous policies, owned-body prediction, historical lag queries. |
| Ballistics | `Engine/src/Plugins/BF_Ballistics` | Optional plugin; profiles, armor materials, spread groups, penetration/ricochet, explosions. Never links Box3D. |
| Editor | `Engine/src/Extensions/BF_Editor_Physics`, `BF_Editor_Ballistics` | Physics tab, physics asset editor, vehicle/flight tuning, replay timeline, ballistics test range. |

### Invariants

1. Core is the only user-facing API. No `b3.*` type, id or pointer crosses the
   module boundary. `PHYSICS_SERVICE_VERSION` is 9; existing fields stay frozen
   and new entries append at the end.
2. One default world per process. `world_reset` / `world_clear` bracket
   preview and level changes. A replay player owns an isolated world.
3. Physics runs on a fixed tick. Creation/destruction/edits are queued; the
   registry lock is never held across `World_Step`.
4. No full-world Box3D rewind. Owned bodies are predicted/reconciled; lag
   compensation uses recorded historical poses.
5. Every stage has a headless validation path.

### Core service surface (v9 additions in Stage 12)

- `Physics_Shape_Desc`: appended `profile_id` and `material_asset`.
- Core collision profiles: `Collision_Profile`, presets `NoCollision`,
  `BlockAll`, `BlockAllDynamic`, `OverlapAll`, `PhysicsActor`, `Trigger`,
  `engine_physics_collision_profile_*` lookup/register/filter helpers.
- Core material types: `Physics_Material`, `Physics_Material_Combine`, `.bphysmat`
  asset support and `Asset_Type.Physics_Material`.
- Earlier Stage 10 additions (`Physics_World_Stats` budget fields,
  `replay_validate`, `recording_validate`, `world_set_memory_budget`) remain
  append-only.

---

## 2. Authoring guides

### Runtime bodies and shapes (code)

```odin
import Core "<...>/Core"

shape := Core.Physics_Shape_Desc {
    type           = .Box,
    local_position = {0, 0, 0},
    local_rotation = quaternion(w = 1),
    half_extents   = {0.5, 0.5, 0.5},
    friction       = 0.6,
    restitution    = 0.1,
    density        = 1.0,
}
body := Core.engine_physics_body_create(Core.Physics_Body_Desc {
    body_type    = .Dynamic,
    position     = {0, 4, 0},
    shapes       = &shape,
    shape_count  = 1,
    mass         = 2.0,
    allow_sleep  = true,
})
```

Use `engine_physics_body_transforms_read` / `_write` and
`engine_physics_body_velocities_read` / `_write` for batches. Do not call the
single-body wrappers in hot loops.

### Collision profiles and physics materials

A shape resolves its Box3D filter from an explicit `filter`/`use_filter` pair,
otherwise from `profile_id`. Stored profiles in `.bphys` and the MapDB entity
`profile` field feed this path automatically. Built-in presets are looked up by
name; `engine_physics_collision_profile_register` adds project profiles.

```odin
shape.filter = {} // no explicit filter: use the profile
shape.profile_id = Core.PHYSICS_COLLISION_PROFILE_BLOCK_ALL_DYNAMIC

material := Core.Physics_Material {
    surface = {friction = 0.8, restitution = 0.4, density = 1.0},
    friction_combine = .Average,
    restitution_combine = .Maximum,
}
shape.material_asset = material_asset // .bphysmat asset source
```

`.bphysmat` stores surface values plus friction/restitution combine rules
(`Default`, `Average`, `Minimum`, `Maximum`, `Multiply`). Non-zero per-shape
surface values override the material. World friction/restitution callbacks apply
the rules; `Default` keeps Box3D's geometric-mean friction and maximum
restitution.

### Collision cooking (`.bmesh` / `.bSKM`)

Collision is always cooked from LOD0. Settings live in the asset import
settings (`Collision_Mode`: None, Bounds_Box, Bounds_Sphere, Bounds_Capsule,
Convex_Hull, Convex_Decomposition, Complex_Mesh). Mesh collision is valid only
on static/kinematic bodies; the runtime rejects mesh shapes on dynamic bodies.

### Physics assets (`.bphys`) and hitboxes

Authored in the Physics Asset Editor tab: bodies, shapes, joints, profiles and
ragdoll/hitbox data. Hitbox/ragdoll preview uses the single preview world;
`engine_physics_ragdoll_*` and `engine_physics_physical_animation_*` drive the
runtime. Caps: 32 bodies per ragdoll, 64 active ragdolls, near/far LOD at
40 m / 160 m.

### Vehicles (`.bvehicle`) and flight (`.bflight`)

- `.bvehicle`: one dynamic chassis, up to 8 wheel bodies with Box3D wheel
  joints, suspension/steering/spin motors, surface response table and curves.
  Telemetry is sampled at 5-10 Hz; LOD starts at 60 m / 140 m.
- `.bflight`: one rigid body driven by up to 32 force sources (aero surface,
  rotor, lift fan, thruster, RCS nozzle, reaction wheel, parachute, ground
  effect), shared curves and controls. Telemetry is sampled at 5-10 Hz; LOD
  starts at 120 m / 300 m.

Tune assets from the Vehicle and Flight editor tabs; both preview in the single
physics world and restore the previous world on exit.

### Ballistics (`.bballistic`, `.barmor`)

- `.bballistic` profiles select a performance preset (`Hitscan`, `Cheap`,
  `Standard`, `Full`, `Custom`) and may override feature bits and limits:
  gravity, drag, ballistic coefficient, wind, penetration, ricochet, speed
  degradation, material penetration, substep, swept query, deterministic
  spread.
- `.barmor` armor materials supply RHA equivalence, hardness, softness,
  ricochet angle/retention/scatter, overmatch, normalization, spall and curves.

```odin
group, spawned, res := Core.engine_ballistics_spawn(Core.Ballistics_Spawn_Desc {
    profile   = profile_asset,
    origin    = muzzle,
    direction = aim_dir,
    speed     = 850,
    seed      = 12345,
    spread    = Core.Ballistics_Spread_Desc {
        pattern         = .Cone,
        distribution    = .Random,
        count           = 8,
        outer_angle_deg = 1.5,
        seed            = 12345,
    },
})
```

Use the Ballistics editor tab test range to preview spread, impacts,
penetration/ricochet vectors, explosions and fragments. Server code replicates
seeds, group ids and impacts, not rays.

### Sample physics assets

The project ships deterministic sample assets under `Project/import/physics/`:

- `humanoid_ragdoll.bphys` - eight-body humanoid ragdoll with capsule
  simulation shapes, query-only hitbox spheres and joint constraints. Its
  `skeleton_hash` is `COOK_SAMPLE_RAGDOLL_SKELETON_HASH`
  (`0x53414D504C450001`); pass `skeleton_hash = 0` to bind it to any skeleton.
- `sample_car.bvehicle` - default four-wheel car (1200 kg, drive/steer/brake,
  suspension, tire and surface table).
- `sample_fixed_wing.bflight` and `sample_helicopter.bflight` - flight presets
  exercising aero surfaces/thrusters and multi-rotor sources.
- `rifle_556.bballistic` - Standard profile with G7 drag, penetration and
  ricochet curves and deterministic spread.
- `steel_rha.barmor` - armor material id 1, 1.15 RHA/mm, 20 mm nominal
  thickness and a ricochet-angle curve.
- `rubber.bphysmat` - friction 1.0, restitution 0.8, rolling friction 0.05,
  density 1.1 with average friction and maximum restitution combine rules.

Regenerate them (bytes are deterministic):

```sh
odin run Engine/src/Tools/physics_samples -- Project/import/physics
```

The `Asset_Formats`, `BF_Box3D_Physics` and `BF_Ballistics` test suites parse
the shipped files and create runtime objects from them.

### Levels and maps

- `.blevel` is the authoring document. Physics body/collider/constraint edits
  capture snapshots and are undoable.
- `.bmap` is the baked runtime output. Physics records are flat side arrays
  (`BMAP_Physics_Entity` with `shape_offset`/`shape_count`; shapes carry local
  TRS, parameters, surface, filter and flags).
- ECS streaming creates/destroys bodies per chunk. Static collision is grouped
  by chunk; foliage collision follows the static grouping policy.

---

## 3. Budgets and diagnostics

Reference targets from the architecture assessment (8-core desktop, 30-60 Hz):

| Area | Target budget |
| --- | ---: |
| Physics step (client) | 2.0-4.0 ms |
| Physics step (server 30 Hz) | 4.0-8.0 ms |
| ECS/physics sync | 0.3-0.8 ms |
| Vehicles/flight | 0.1-0.5 ms |
| Ballistics (1k full-sim projectiles) | 0.2-1.0 ms client, 2.0-6.0 ms server |
| Replication snapshot/gather/delta | 1.0-3.0 ms |
| Runtime physics memory (default / hard cap) | 64 MB / 128 MB |
| Replay keyframe ring (default / hard cap) | 32 MB / 64 MB |
| Per-client state bandwidth | 64-96 KB/s at 10-20 Hz |
| Server egress at 250 players | 12.5-25 MB/s |

### Runtime budget warnings

`Physics_World_Stats` exposes `box3d_bytes`, `box3d_peak_bytes`,
`memory_budget_bytes`, `over_memory_budget`, `step_budget_ms` and
`over_step_budget`. The module samples Box3D bytes and the last step profile
after every step and latches one warning per condition (`log.warnf`) so a
long-running session does not spam logs.

Set a budget per world through `Physics_World_Desc.memory_budget_bytes`, or at
runtime:

```odin
Core.engine_physics_world_set_memory_budget(32 * 1024 * 1024)
stats: Core.Physics_World_Stats
Core.engine_physics_world_stats(&stats)
```

### Headless benchmark and smoke tests

The benchmark matrix from the architecture assessment is covered by smoke tests
in the module packages, with generous CI bounds and full budgets documented
above. Each test logs a `[BENCH]` line with the measured value.

| Scenario | Test | CI budget |
| --- | --- | ---: |
| 769 bodies (512 static, 256 dynamic, 1 ground) | `BF_Box3D_Physics.test_benchmark_bodies_shapes_and_memory_budget` | 50 ms/step |
| Record/replay 60 frames, validate, seek, draw | `BF_Box3D_Physics.test_benchmark_replay_validate_seek_and_draw` | 5000 ms |
| Flight source transforms (32 x 20k iterations) | `BF_Box3D_Physics.test_simd_glue_kernels_equivalence_and_throughput` | 1000 ms |
| Ballistics 1024 active projectiles | `BF_Ballistics.test_ballistics_benchmark_multi_projectile_budget` | 100 ms/step |
| Ballistics SIMD integration (64 x 5000 iterations) | `BF_Ballistics.test_ballistics_simd_integration_equivalence` | 1000 ms |
| Physics snapshot batch quantize (128 x 2000 iterations) | `BF_REP.rep_physics_batch_quantize_simd_equivalence_and_throughput` | 1000 ms |
| 100/1000/10000 editor overlay boxes | `BF_Editor_Physics.test_physics_editor_overlay_vertex_budget_and_benchmark` | 100 ms, 16384 vertex cap |
| 100/175/250 client replication budgets | `BF_REP.rep_physics_scale_*_clients_budget` | 96 KiB/s client, 25 MiB/s aggregate |
| Reference bodies 1k/10k/50k (10% dynamic) | `BF_Box3D_Physics.test_benchmark_reference_bodies_1k_10k_50k` | opt-in; 50/100/500 ms step budget |
| Reference ballistics 100/1k/8k projectiles | `BF_Ballistics.test_ballistics_reference_scale_projectiles_100_1k_8k` | opt-in; 20/20/80 ms step budget |
| Steady-state allocation checks | `BF_Box3D_Physics.test_physics_steady_state_step_allocates_nothing`, `BF_Ballistics.test_ballistics_soak_no_steady_state_allocation`, `BF_REP.rep_physics_soak_and_allocation_free_prediction` | 0 allocations |
| Replay determinism and malformed input | `BF_Box3D_Physics.test_replay_validate_reports_no_divergence`, `test_replay_fuzz_malformed_recordings_is_safe`, `BF_REP.rep_physics_fuzz_malformed_payloads_is_safe` | pass, no crash |

The 1k/10k/50k-body and 100/1k/8k-projectile matrix rows are opt-in so the CI
suite stays short:

```sh
odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1 \
  -define:BF_PHYSICS_REFERENCE_BENCH=true \
  -define:ODIN_TEST_NAMES=BF_Box3D_Physics.test_benchmark_reference_bodies_1k_10k_50k
odin test Engine/src/Plugins/BF_Ballistics -define:ODIN_TEST_THREADS=1 \
  -define:BF_PHYSICS_REFERENCE_BENCH=true \
  -define:ODIN_TEST_NAMES=BF_Ballistics.test_ballistics_reference_scale_projectiles_100_1k_8k
```

Measured on the development host (2026-12-17, default Odin test build; remeasure
on target hardware before locking production budgets):

| Measurement | Result |
| --- | ---: |
| 769 bodies, 30 ticks | 0.448 ms/tick, 1,743,064 Box3D bytes |
| Replay validate (60 frames, 10,968 bytes) | 2.067 ms |
| Replay open/step/seek/draw | 1.992 ms, 117 draw primitives |
| Flight transform batch, scalar -> SIMD | 13.607 ms -> 6.059 ms (2.2x) |
| Ballistics integration, scalar -> SIMD | 56.546 ms -> 6.382 ms (8.9x) |
| Physics snapshot quantization, scalar -> SIMD | 231.482 ms -> 141.520 ms (1.6x) |
| 1024 active projectiles | 0.759 ms/tick |
| Editor overlay 100 / 1000 / 10000 boxes | 0.137 / 1.197 / 8.078 ms |
| Reference bodies 1k / 10k / 50k (10% dynamic, 4 workers) | 0.197 / 6.258 / 7.879 ms/tick; setup 27.6 / 191.7 / 1073.5 ms |
| Reference body Box3D bytes 1k / 10k / 50k | 2,126,496 / 19,402,680 / 86,378,920 bytes |
| Reference ballistics 100 / 1k / 8k active projectiles | 0.090 / 0.950 / 11.582 ms/tick |

The 50k-body reference scene exceeds the 64 MB default warning threshold but
stays under the 128 MB hard cap; 8192 active projectiles fit in the raised
plugin pool (8192 projectile slots, 4096-event ring), while the default active
budget remains 1024.

---

## 4. SIMD glue policy

Box3D already vectorizes its solver. Only our SoA glue loops use `core:simd`;
every kernel keeps a scalar fallback and an equivalence test.

| Kernel | Location | Call site |
| --- | --- | --- |
| Velocity integration (gravity, wind, drag) | `BF_Ballistics/Simd.odin` | `ballistics_step_locked` batches same-profile single-substep slots |
| Snapshot quantization/dequantization | `BF_REP/Quantization_Simd.odin` | `rep_physics_net_quantize_batch` / `_dequantize_batch` for chunk-local record batches |
| Flight source mount/axis transforms | `BF_Box3D_Physics/Simd.odin` | `flight_step_locked` precomputes source transforms and axes before force evaluation |
| Vehicle wheel drag force scaling | `BF_Box3D_Physics/Simd.odin` | `vehicle_step_locked` applies per-wheel surface drag in one batch |

Rules:

- Prefer SoA layouts and `f32x8`; keep scalar tails for any remainder.
- Never SIMD ABI calls, handle validation, branch-heavy gameplay logic, or
  Box3D internals.
- SIMD reduces CPU time, not network bytes. Bandwidth still comes from
  quantization, delta-vs-acked and interest filtering.
- Compare scalar vs SIMD in tests and fail on a large regression; log the
  measured timings.

---

## 5. Determinism, replay validation and hardening

- `engine_physics_recording_validate(handle, worker_count)` and
  `engine_physics_replay_validate(data, worker_count)` run Box3D's
  `ValidateReplay`: a fresh world is created, ops are replayed and embedded
  state hashes are compared. CI runs the determinism test on every OS target.
- `.brec` recordings are debug/validation artifacts. Default keyframe memory is
  bounded by `replay_set_keyframe_policy`; a replay player owns an isolated
  world.
- Malformed recordings and network payloads are fuzzed deterministically:
  truncation, header corruption, random bytes and all-0xFF flags must fail or
  decode to finite clamped state without crashing.
- Soak tests cover 240 physics ticks, 240 ballistic ticks and 600 prediction
  ticks with periodic authoritative reconciliation.
- Stabilisation is checked with `mem.Tracking_Allocator`: steady-state world
  stepping, ballistics stepping and owned-body prediction must allocate zero
  times after warmup. Box3D's own first-step pool growth is excluded by warmup.

## 6. Migration from the Stage 0-9 stubs

- Old `Physics_Collider.shape: Asset_Ref` stubs were replaced by body-owned
  `Physics_Shape_Desc` records and flat authoring side arrays
  (`Physics_Authoring_Shape_Span`); use `engine_physics_shape_*` for edits.
- Bodies, shapes, joints, vehicles, flights, recordings and replays are
  generation handles (`{index: u32, generation: u32}`). Never decode or persist
  raw Box3D ids; handles are invalid after destroy or `world_reset`.
- Recording/replay entries that were Stage 0 stubs now wrap Box3D recording and
  `RecPlayer`; use `replay_validate` for headless checks.
- `Physics_Service_ABI` is append-only. Rebuild all modules/plugins against the
  new Core SDK when `PHYSICS_SERVICE_VERSION` changes; caches of the vtable
  (for example `BF_Ballistics`) are refreshed on module registration.
- Ballistics moved from ad-hoc trace stubs to `.bballistic`/`.barmor` assets,
  fixed-capacity pools (8192 projectiles, 512 groups, 4096-event ring) and a
  cached physics vtable. The plugin must never link `vendor:box3d`.
- The editor tabs are the supported authoring path; direct `.blevel` edits
  still round-trip through the same document model and undo snapshots.

### Validation commands

```sh
odin test Engine/src/Core -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_MapDB -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_ECS -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_REP -define:ODIN_TEST_THREADS=1
odin test Engine/src/Plugins/BF_Ballistics -define:ODIN_TEST_THREADS=1
odin test Engine/src/Extensions/BF_Editor_Physics -define:ODIN_TEST_THREADS=1
odin test Engine/src/Extensions/BF_Editor_Ballistics -define:ODIN_TEST_THREADS=1
odin check Project -no-entry-point
```
