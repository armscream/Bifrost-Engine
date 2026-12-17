# Character Controller Demo (`CCdemo`) — Design and Implementation Plan

**Status:** complete — stages 1-17 landed; no remaining work
**Level:** `Project/import/maps/CCdemo.bmap` (built from cropped `terraintest` terrain + `human-character` instances/`entity-spawn` node)
**Related plans:** `Plans/box3d-physics-architecture-outline.md`,
`Plans/box3d-physics-integration-plan.md`, `Plans/editorplan.md`,
`Plans/nodegraphplan.md`

---

## 1. Goals

Build the start of a reusable character-controller demo:

- A `human-character` entity archetype (an instance definition containing
  components and systems):
  - components:
    - skeletal `Render_Model` (Ch36 asset)
    - `Character_Mover` (capsule + movement config)
    - first-person `Camera` component attached to the head socket
    - third-person `Camera` component driven by a `Spring_Arm` component
    - `Character_Move_Intent` (per-frame movement / look intent)
  - systems:
    - `Character_Movement` (enabled)
    - `Camera_Rig` (enabled)
    - `AI_Wander` (enabled, supplied by the `BF_Agent` module)
- Components AND entity systems are first-class:
  - component schema and system schema registries
  - entities can have attachable, enabled, configured systems with archetype
    defaults plus per-instance overrides
- Characters are ECS entities instantiated at runtime from the same
  `human-character` definition used by the level/editor.
- Multiple characters exist in the scene. The local client takes control
  ("possesses") one at a time and cycles characters with `Y`.
- `TAB` cycles the possessed character's camera views (first-person ↔
  third-person spring-arm).
- Camera boom/spring arm is a generic engine object:
  - attaches a camera to a socket
  - orbit rotation around the socket with MMB + mouse movement
  - mouse-wheel zoom with exposed min/max arm lengths
  - optional spring/damping (off = rigid follow)
  - projection-independent (orthographic remains an editor camera mode /
    optional camera setting, not a property of the boom)
- First-person camera is a normal camera attached directly to the head socket
  and uses regular captured mouse look.
- All control functionality is gated by client possession of a character.
- `CCdemo` shows bottom-of-screen control hint labels only while the local
  client is controlling a character; nothing is shown in the editor viewport
  or when no character is possessed.
- `BF_Box3D_Physics` stays generic: bodies/shapes with entity handles,
  entity descriptions, and `move_and_slide`; no character concepts inside the
  physics module.
- Editor entity hierarchy and inspector expose components and systems,
  configure them, and can add components/systems from available types via a
  fuzzy-search picker.
- Map-scoped UI and map-change events: async map travel emits events so UI
  (and editor panels) can update/remove/hide/restore; UI/HUD can be gated by
  active map.
- Navigation/navmesh service plus AI wander for non-possessed
  `human-character` entities (pick random reachable waypoints, move to them,
  pick new ones).
- NPC AI and navigation/navmesh live in a new `BF_Agent` engine module (e.g.
  navmesh generation/queries, `AI_Wander`, and future perception/steering/
  behavior trees).
- Core SDK `entity-spawn` node: configures what entities to spawn, how many,
  spawn frequency, whether the player character can spawn there, random XZ
  radius, and places spawned entities ON terrain.
- SDK additions:
  - first-class input mapping contexts, action binding and rebinding
  - component + system schema registries and runtime system attachments
  - asynchronous map travel, map-change events, and map-scoped system/UI
    gating
  - navigation/navmesh query service
  - `entity-spawn` node/archetype and spawner system
  - minimal HUD/control-tips drawing with optional map scope

---

## 2. Non-goals / deferred

- Editor viewport HUD or play-in-editor HUD embedding. Control tips are a
  game-build HUD only.
- Full Box3D Stage 2–4 work (asset collision cooking, full ECS physics
  streaming sync, editor physics tools).
- Nodegraph/script/animation graph work; direct animation clip playback is
  sufficient for this milestone.
- Networking/possession replication (the possession API should be shaped so
  networking can drive it later).
- Networked or loading-screen map travel UI (event hooks exist so a project
  can build one later).
- Recast/Detour voxel navmesh backend and multi-level/indoor navmesh support;
  the nav service ABI is backend-agnostic so it can be added later.
- Offline/navmesh baking tools; nav cells are built lazily from terrain and
  collider data at runtime.
- Sophisticated AI (behavior trees, perception, squad coordination); this
  milestone only needs `AI_Wander` inside `BF_Agent`.

---

## 3. Engine / SDK additions

### 3.1 Input SDK: mapping contexts, actions, bind/rebind

Goal: `Project` never imports `BF_Input`; all input is defined through Core
SDK types and procedures.

Add `Engine/src/Core/input.odin` (or extend `Core/SDK.odin` input section):

- SDK mirrors of the generic runtime types:
  - `Input_Value_Type` (`Bool`, `Float`, `Vec2`, `Vec3`)
  - `Input_Action_Value`
  - `Input_Raw_Source` (`Keyboard_Key`, `Mouse_Button`, `Mouse_Axis`,
    `Mouse_Delta`, `Mouse_Wheel`, `Gamepad_*`, ...)
  - `Input_Binding` (`source`, `id`, `invert`)
  - `Input_Modifier` / `Input_Trigger`
  - `Input_Action_Desc`, `Input_Mapping_Desc`, `Input_Context_Desc`
  - `Input_Context_Handle`

Extend `Input_Service_ABI` append-only (nil-check all new entries):

- Action registration:
  - `engine_input_action_register(desc) -> bool`
  - `engine_input_action_exists(name) -> bool`
- Context lifecycle:
  - `engine_input_context_register(desc) -> Input_Context_Handle`
  - `engine_input_context_destroy(handle)`
  - `engine_input_context_set_priority(handle, priority)`
  - `engine_input_context_push(player_index, handle) -> bool`
  - `engine_input_context_pop(player_index, handle) -> bool`
  - `engine_input_context_active(player_index, handle) -> bool`
- Binding / rebinding:
  - `engine_input_context_bind(ctx, action, binding, modifiers?, triggers?)`
  - `engine_input_context_rebind(ctx, action, old_binding, new_binding)`
  - convenience wrappers for key/mouse-button/mouse-axis/wheel bindings
  - `engine_input_action_rebind(ctx, action, scancode)` for the common
    single-key case, or equivalent explicit old/new binding call
- Reads:
  - `engine_input_action_value(player, action) -> Input_Action_Value`
  - `engine_input_action_bool/float/vec2/vec3`
  - `engine_input_action_triggered`, `engine_input_action_held_for`
  - raw mouse helpers retained (`mouse_button_down`, `mouse_delta`,
    `mouse_wheel`, `set_mouse_capture`, `mouse_captured`)

`BF_Input` changes:

- Implement the new vtable entries in `Service.odin` / a new SDK facade file.
- Add `Mouse_Wheel` as a bindable raw source and expose wheel delta to
  actions.
- Fix `input_runtime_resolve`:
  - honour active-context `priority` (higher priority wins when two contexts
    map the same action)
  - reset actions to defaults when no mapping drives them
  - support multiple bindings / composite axis contributions cleanly
- Migrate engine-owned camera/debug bindings to explicit contexts
  (`Engine.Camera`, `Engine.DebugView`).
- Keep legacy `bind_key`/`rebind_key` working over an internal default context.
- Tests: context stack, priority override, push/pop, edge triggers, rebinding,
  player isolation, wheel binding, missing context/action defaults.

**Landed (stage 1):**
- `Engine/src/Core/input.odin`: typed action/context/binding/modifier/trigger
  SDK types and procedures; `Input_Service_ABI` extended append-only in
  `Core/SDK.odin`.
- `BF_Input/Sdk.odin`: action/context registration, handles, bind/unbind/
  rebind, typed reads, trigger/held-time reads.
- `BF_Input/Runtime.odin`: context priority override, default resets when
  unmapped, equal-priority composite contributions, per-player event fanout,
  volatile mouse wheel/delta reset, corrected trigger edge behavior.
- Mouse wheel is a bindable source (vertical/horizontal ids 0/1); raw wheel
  and mouse delta events emitted by `BF_GPU`; mouse wheel helper added.
- `Engine.Camera` and `Engine.DebugView` explicit contexts replace legacy
  bindings for engine camera/debug controls; editor camera hotkeys rebind
  through `Engine.Camera`; legacy `bind_key`/`rebind_key` kept working.
- Tests in `BF_Input/tests_sdk.odin`; `odin test
  Engine/src/Modules/BF_Input` (9 tests) and `odin test Engine/src/Core`
  (14 tests) pass; Core/BF_Editor/BF_GPU/Project check cleanly.

### 3.2 Camera: projection-independent camera, socket attachment, spring arm

Keep camera = transform + projection. Add missing projection fields to
`Camera_Config` (`orthographic`, `ortho_height`, `aspect`, `fov_y`) and expose
`engine_camera_set_projection`/`set_fov`. Perspective is the demo default;
orthographic remains available for editor camera modes and optional cameras.

Add **camera socket attachment** (`Core/camera.odin` or `Core/socket.odin`)
for the first-person camera:

- `Camera_Socket_Handle` / `Camera_Socket_Config`:
  - `camera: Camera_Handle`
  - `target: Entity_Handle`, `socket: string`, `local_offset: [3]f32`
  - optional `local_rotation`, `inherit_socket_rotation`
  - optional `use_view_angles` so first-person look can use view yaw/pitch
    instead of animated head bone rotation
- `engine_camera_attach_socket(camera, config) -> Camera_Socket_Handle`
- update each frame from the resolved socket world transform.

Add **camera boom / spring arm** (`Engine/src/Core/camera_boom.odin`):

- `Camera_Boom_Handle`
- `Camera_Boom_Config`:
  - `camera: Camera_Handle` (boom drives this camera's pose; projection stays
    on the camera)
  - `target: Entity_Handle`, `socket: string`, `socket_offset: [3]f32`
  - `yaw`, `pitch` (orbit around the socket; pitch clamped)
  - `arm_length`, `min_arm_length`, `max_arm_length`
  - `zoom_step` / zoom sensitivity
  - `spring_enabled`, `spring_stiffness`, `spring_damping` (or lag speed)
  - `follow_socket_rotation` (false by default; orbit uses boom yaw/pitch)
  - `orbit_sensitivity`
- API:
  - `engine_camera_boom_create(camera, config) -> Camera_Boom_Handle`
  - `destroy`, `is_valid`, `attach`, `detach`
  - `set_yaw_pitch`, `orbit(dx, dy)`
  - `set_arm_length`, `get_arm_length`, `zoom(delta)` (clamped to min/max),
    `set_zoom_limits`
  - `set_spring`, `snap`, `step`
- Behaviour:
  - anchor = socket world transform × socket offset
  - camera position = anchor − forward(yaw, pitch) × current arm length
  - camera target = anchor
  - spring optionally smooths anchor/arm length; with spring disabled the
    camera follows rigidly
  - boom input is bindable through the input SDK context/action API
- Engine update system order:
  - gameplay/ECS movement updates entity transforms before CPU socket queries
  - camera boom/socket cameras update at `.PostUpdate` before
    `Render_Extract`
  - renderer extraction and editor orthographic modes unchanged

  **Landed (stage 5):**
  - `Core/camera.odin`: projection-independent camera fields (`orthographic`,
    `ortho_height`, `aspect`) plus lens/projection/FOV and view-angle SDK calls.
  - `Core/socket.odin`: `Camera_Socket_Handle`/`Config` attachment that follows
    the resolved socket (with entity-transform fallback) and optional view
    angles.
  - `Core/camera_boom.odin`: spring arm with orbit, clamped zoom/arm length,
    rigid or spring follow, socket rotation following, snap and per-frame
    `.PostUpdate` attachment stepping (`Engine.CameraAttachments`).
  - `Core/controller.odin`: local controller possession, release, query,
    cycling through camera-rig characters, input context and view index.
  - `BF_ECS/Camera.odin`: component-driven `Camera_Rig` builds Core cameras and
    socket/boom attachments from `Camera`/`Spring_Arm` components, activates
    the possessed entity's selected enabled view by `view_order`, gates
    first-person look/orbit/zoom on possession, and cleans up with the entity.
  - Tests: Core projection/socket/boom/possession tests and BF_ECS camera rig
    integration tests pass.

### 3.3 Component and system schemas + `human-character` archetype

To make characters and cameras component/system-based and editor-visible:

- Core component schema registry (`Core/component_schema.odin`):
  - stable component type key (e.g. `"render_model"`, `"character_mover"`,
    `"camera"`, `"spring_arm"`)
  - display name, default values, ECS component binding
  - field descriptors for inspector generation:
    `name`, type (`bool`, `f32`, `i32`, `vec3`, `quat`, `colour`, `string`,
    `asset`, `socket`, `enum`), range/step, read/write offsets or
    serialize/deserialize hooks
- Core system schema registry (`Core/system_schema.odin`):
  - stable system type key (e.g. `"character_movement"`, `"ai_wander"`,
    `"entity_spawner"`, `"camera_rig"`)
  - display name/category, default enabled
  - config field descriptors using the same field descriptor types as the
    component schema
  - required/queried components (e.g. `AI_Wander` requires
    `Character_Mover` + `Transform`; `Character_Movement` consumes
    `Character_Move_Intent` + `Character_Mover`)
  - execution stage (`.Update` / `.FixedUpdate` / `.PostUpdate`)
  - execution domain (`.Game` / `.Editor` / `.Any`); game-only entity systems and
    their ECS stage runners mark `.Game` so the scheduler omits them from
    editor builds (PIE still includes them)
  - map-scope defaults
  - runtime binding to a scheduler system registered for that key; modules
    register their schema entries and systems at load time
- Entity system attachments:
  - components hold data; systems are entity-level behaviors that can be
    attached, enabled/disabled and configured per entity
  - defaults come from the archetype; instances can override enable state and
    config fields
  - a global scheduler system iterates entities carrying the attachment whose
    components satisfy its requirements, using each entity's config
  - attaching a system without required components is flagged in the editor
    and skipped at runtime (warning once, no crash)
- Built-in authored component types for this milestone:
  - `Transform` (existing base fields)
  - `Render_Model` (asset source, animation defaults)
  - `Character_Mover` (capsule radius/half-height, move speed, turn speed,
    gravity scale, jump speed, step height, slope limit, ground snap)
  - `Character_Move_Intent`: world-space move direction, jump flag, look
    yaw/pitch target; cleared each frame; written by the player input system
    only when possessed, or by `AI_Wander` for unpossessed entities
  - `Camera`:
    - name/id, enabled, view order
    - projection (perspective default; orthographic optional)
    - `fov_y`, near/far, aspect
    - attach mode: socket (`first_person`) or spring arm (`third_person`)
    - socket name, socket offset, optional inherit socket rotation/use view
      angles
    - referenced `Spring_Arm` component name/id for spring-arm mode
  - `Spring_Arm`:
    - name/id, socket, socket offset
    - yaw/pitch, arm length, min/max arm length
    - spring enabled/stiffness/damping
    - orbit/zoom sensitivity and zoom step
- Built-in systems for this milestone:
  - `Character_Movement` (core runtime): consumes `Character_Move_Intent` +
    `Character_Mover`; calls generic physics `move_and_slide`; rotates entity
    to movement direction; updates grounded/velocity state. Shared by player
    and AI characters.
  - `Camera_Rig` (core/engine camera update): updates socket cameras and camera
    booms per possessed entity / camera components.
  - `AI_Wander` (provided by the new `BF_Agent` module): for entities not
    possessed by any controller; uses `Nav_Service_ABI` to pick random
    reachable waypoints within radius, path there, and write
    `Character_Move_Intent`. Config: radius, speed, idle min/max, arrival
    radius, seed. Skips possessed entities and resumes on release.
  - `Entity_Spawner` (core runtime): implements the `entity-spawn` node
    runtime (section 3.10).
- `human-character` archetype:
  - components:
    - `Transform`
    - `Render_Model` (Ch36 skeletal model)
    - `Character_Mover`
    - `Spring_Arm` ("ThirdPersonArm")
    - `Camera` ("ThirdPerson", spring-arm mode referencing ThirdPersonArm)
    - `Camera` ("FirstPerson", socket mode on `mixamorig1_Head` with eye
      offset)
    - `Character_Move_Intent`
  - systems:
    - `Character_Movement` (enabled)
    - `Camera_Rig` (enabled)
    - `AI_Wander` (enabled, from `BF_Agent`)
  - consequence: non-possessed `human-character` instances wander
    automatically; possessed ones are driven by player input.
  - level entities can be instances of `human-character` with per-instance
    overrides; runtime spawns additional instances from the same archetype.

### 3.4 Persistence and runtime ECS realization

- MapDB document storage:
  - add per-entity component records (offset/count side arrays matching the
    Box3D plan's flat document data layout)
  - add a versioned `COMPONENTS` section to `.bmap`
  - add a versioned `SYSTEMS` section to `.bmap` storing per-entity system
    attachments (system type key, enabled flag, config field values)
  - editor-only authoring extras in `.blevel`
  - mutation API: add/remove/get/set component; add/remove/get/set/enable
    system attachment and its config; archetype assignment; per-instance
    overrides
  - undo support through existing editor external-command/undo hooks
- MapDB streamer:
  - when streaming a MapDB entity, create the runtime ECS entity and add all
    authored components and system attachments
  - existing chunk streaming/transform sync behavior preserved
- Runtime ECS SDK (`ECS_Service_ABI` in Core, implemented by `BF_ECS`):
  - spawn/destroy entity from archetype or descriptor
  - get/set transform (write local + world in one call so sockets and
    cameras see the change the same frame)
  - add/get/set/query components without importing `BF_ECS`
  - get/add/remove/set/query system attachments and their config/enable state
  - query entities by component/archetype/system attachment
  - associate physics body handles with entities
- Runtime entity rendering:
  - ensure runtime-spawned ECS entities (including those without MapDB chunk
    membership) are included in renderer extraction, or register them into
    the visible chunk path in a way streaming cannot evict them
  	- verify per-entity animation playback, socket resolution and shadows for
  	  multiple Ch36 instances

  **Landed (stage 2):**
  - `Core/component_schema.odin`, `Core/system_schema.odin`: component/system
    schema registries, generic field values/descriptors, built-in authored
    component and system schemas, `human-character` archetype and the
    host-shared `schema_registry` interface.
  - `Core/ecs.odin` + `BF_ECS/Sdk.odin`, `Authored.odin`, `EntitySystems.odin`:
    `ECS_Service_ABI` entity/transform/named-component/system-attachment/archetype
    /physics-body operations plus global `ECS.EntitySystems*` stage runners with
    required-component validation and warn-once skipping.
  - `BF_MapDB`: versioned `COMPONENTS` / `SYSTEMS` `.bmap` sections, generic
    component/system/archetype mutation API, and streaming/dirty-sync of authored
    components, systems and archetype tags into runtime ECS entities.
  - Tests: Core schema registry tests, BF_ECS SDK/entity-system runner tests and
    BF_MapDB component/system round-trip + streaming tests pass.

### 3.5 Generic physics (`BF_Box3D_Physics` stays character-agnostic)

Core SDK physics additions (append-only to `Physics_Service_ABI`):

- Generic body/shape descriptions with entity association:
  - `Physics_Body_Desc`:
    - `entity: Entity_Handle` (optional association)
    - body type (`Static`, `Kinematic`, `Dynamic`)
    - transform, shapes, filters, mass/damping/motion locks, user data
  - `Physics_Shape_Desc`:
    - sphere, capsule, box (convex/mesh later) with local transform,
      surface material, collision filter
  - `Physics_Move_Result`:
    - resolved position, velocity, `grounded`, ground/wall normals, hit count
- API:
  - `engine_physics_body_create(desc) -> Physics_Body_Handle`
  - `engine_physics_body_destroy(handle)`
  - body transform/velocity/entity lookup getters/setters
  - `engine_physics_move_and_slide(handle, motion, dt, filter?) -> Physics_Move_Result`
    - generic swept move + slide against static world geometry (terrain
      heightfield, static bodies)
    - no character/controller terminology inside the physics module
  - generic raycast/shape-cast queries as needed by camera/spawn/nav logic
- Fixed-step runtime system:
  - `BF_Box3D_Physics` registers a module step system with fixed accumulator
    and substep cap
- Runtime terrain collision:
  - engine bootstrap mounts the active map's terrain as a static Box3D
    heightfield after map load; stores/destroys it on map swap/release
  - expose `engine_runtime_terrain_height_at(x, z)` for spawn/placement queries
  - large tiled terrain: materialize up to a cap initially; per-tile physics
    colliders deferred
- ECS-side character movement (not physics module):
  - `Character_Mover` stores capsule config, physics body handle,
    grounded/velocity state
  - `Character_Movement` system queries
    `Transform + Character_Mover + Character_Move_Intent`, calls
    `engine_physics_move_and_slide`, writes back entity transform, rotates the
    character around +Y toward movement direction, updates grounded state
  - physics body created/destroyed with the entity via SDK entity descriptors

  **Landed (stage 4):**
  - `Core/sdk_physics.odin`: append-only `Physics_Service_ABI` additions for
    generic body/shape descriptors, entity association, capsule
    `move_and_slide`, velocity/entity getters/setters and world raycast, with
    `engine_physics_*` wrappers; `PHYSICS_ACCESS_WORLD` access word in Core.
  - `BF_Box3D_Physics`: generic sphere/capsule/box body creation, body records
    with entity/capsule data, swept capsule `move_and_slide` (plane solve +
    grounded/wall normals), world raycast and a fixed-step DAG system with
    accumulator/substep cap. Tests cover terrain sliding, raycast, entity
    association and fixed-step capping.
  - `Core/runtime_terrain.odin`: runtime terrain collider mount/release from
    map load/release, materialize cap for large tiled maps, and
    `engine_runtime_terrain_height_at` bilinear queries.
  - `BF_ECS/Character.odin`: `Character_Movement` runtime bound to the
    `character_movement` schema, consuming/clearing `Character_Move_Intent`,
    creating/destroying kinematic capsule bodies with entities, sliding,
    turning around +Y and recording grounded/velocity state; integration test
    with the physics module passes.

### 3.6 Client possession / control gating

Add an SDK/ECS possession layer:

- ECS runtime components:
  - `Player_Controller` / `Controller`: local client index, possessed
    `Entity_Handle`, input context handle
  - `Possessed` tag or controller lookup to find the controlled entity
- SDK:
  - `engine_controller_possess(controller, entity) -> bool`
  - `engine_controller_release(controller)`
  - `engine_controller_possessed(controller) -> Entity_Handle`
  - `engine_controller_is_possessing(controller, entity) -> bool`
  - `engine_controller_next(controller)` to cycle possessable characters
- All gameplay control systems must early-out unless the entity is possessed
  by this client:
  - input → `Character_Move_Intent`
  - camera look / boom orbit / zoom
  - mouse capture
  - control-tips HUD
- Unpossessed characters are AI-wandering; no camera binding or control hints
  leak into non-possessed states. Possession suppresses `AI_Wander` writes for
  that entity and resumes them on release.

### 3.7 Async map travel, map-change events, map-scoped gating/UI

SDK additions:

- `Map_Travel_Options` (`map_name` or path, optional load flags)
- `Map_Travel_Status` (`Idle`, `Loading`, `Ready`, `Swapping`, `Failed`)
- `engine_map_travel(map_name_or_path, options?) -> bool`
- `engine_map_travel_status() -> Map_Travel_Status` (with error/progress)
- `engine_map_travel_cancel()`
- `engine_active_map_name() -> string`
- `engine_active_map_id() -> u64` (map generation/identity)
- `engine_map_is_active(name: string) -> bool`
- Map-change notification API:
  - `Map_Change_Event { phase, old_name, new_name, old_id, new_id, error }`
  - `Map_Change_Phase`: `Travel_Started`, `Travel_Ready`, `Map_Swapped`,
    `Travel_Failed`
  - `engine_map_subscribe(callback) -> subscription_handle`
  - `engine_map_unsubscribe(subscription)`
  - callbacks invoked on the main thread at safe points

`BF_MapDB` travel implementation:

1. Request on main thread: resolve `<asset_root>/maps/<name>.bmap` or explicit
   path; reject if a travel is already in flight; keep current map active;
   emit `Travel_Started`.
2. Background worker: read + parse the `.bmap` into a staged document/arena;
   validate chunk-size agreement; resolve/request required assets.
3. Staged readiness: asset requests queued; terrain data materialized / staged;
   renderer terrain descriptor and physics heightfield parameters prepared;
   emit `Travel_Ready`.
4. Swap on a safe main-thread point once staged data is ready:
   - switch active map identity (name, handle/generation, revision)
   - mount new terrain source / physics collider
   - release old streamer/document/terrain/physics collider after the new map
     is installed
   - stale entity indices/handles from the old map become invalid
   - emit `Map_Swapped`
5. Failure keeps the current map intact, reports the error, and emits
   `Travel_Failed`.
6. Chunk-id collision note: staged map entities cannot share the global ECS
   chunk index with the active map. Initial implementation stages document +
   assets + terrain asynchronously, then performs a single main-thread unload/
   install/stream swap. If that causes an unacceptable first-frame hitch, add a
   map-scoped staging entity namespace so chunks can be spawned before swap.

Map-scoped system gating:

- Scheduler-level system filter so systems only execute while specific maps
  are active:
  - register/configure a system with include/exclude map names
    (`engine_register_system_scoped` or
    `engine_system_set_map_scope(system_name, include, exclude)`)
  - scheduler checks active map identity before executing/costing the system
  - no filter = runs on every map as today
  - map scope strings are cloned at registration; gating evaluation is
    allocation-free and updated on map changes
- Demo systems (character controller, camera rigs, HUD, cycling) are gated to
  `CCdemo`.

Map-scoped UI:

- Game HUD and editor extension panels/tools can declare include/exclude map
  scope.
- On travel events:
  - `Travel_Started`/`Travel_Ready`: UI may show busy/loading state or
    disable map-specific controls
  - `Map_Swapped`: HUD service automatically clears/hides map-scoped HUD;
    project HUD rebuilds/updates; editor map-scoped panels/tools hide/close;
    hierarchy/inspector refresh; selection referencing old-map entities is
    cleared; old-map undo entries are safely invalidated
  - `Travel_Failed`: current map remains, UI restores

### 3.8 HUD / control tips SDK

Game code cannot import CalcUI/BF_UI directly. Add a minimal screen-space HUD
overlay SDK in Core (e.g. `Core/hud_service.odin`, implemented by BF_GPU or
BF_UI):

- simple text lines / rectangles in normalized or pixel coordinates, anchored
  bottom-left/bottom-center
- per-frame set/clear API (`engine_hud_clear`, `engine_hud_text`, ...),
  no-op/false in editor/headless or when no renderer/UI host exists
- optional map scope on HUD registration; map-specific HUD is gated by active
  map and automatically cleared/updated on map-change events
- editor build does not draw game HUD in the editor viewport
- Project-side HUD only set while `CCdemo` is active and the local client is
  possessing a character; hidden otherwise

### 3.9 Navigation / navmesh (in `BF_Agent`)

Greenfield; no navmesh exists today (only a `Navigation` capability enum and
ECS chunk `.Navigable` flag). Recommend a terrain-aware grid navmesh first,
with a backend-agnostic ABI implemented inside `BF_Agent`:

- `Engine/src/Modules/BF_Agent` implements Core SDK `Nav_Service_ABI`
  (no separate `BF_Nav` module; NPC policy lives in game code).
- Grid nav built from terrain heightfield + static colliders:
  - configurable nav bounds and cell size (e.g. 0.5–1.0 m)
  - sample terrain height per cell; walkable slope/step checks
  - rasterize static collider footprints; erode by agent radius
  - 8-connected cell graph, A* path, optional path smoothing
- Alternatives: Recast/Detour voxel navmesh is more general for multi-level /
  indoor arbitrary geometry but much larger scope; a waypoint graph is too
  limited on open terrain. Keep `Nav_Service_ABI` backend-agnostic so a
  Recast-style backend can be added/replaced later.
- Large / streamed worlds: tiled map terrain is sampled through the MapDB
  tiled terrain source instead of materializing the heightfield. Large nav
  grids (or any tiled source) use bounded 64x64 cell pages built lazily with
  LRU eviction and sparse A* state, so memory stays O(pages + visited nodes)
  rather than O(world grid). Small flat grids retain the fast full-grid build.
- `Core/nav.odin` API:
  - `Nav_World_Handle`, `Nav_Query_Filter` (agent radius/height, walkable
    slope, step height, area mask, plus `slope_cost`/`obstacle_cost` path
    preference weights)
  - `nav_query_filter_character` (capsule fit with uniform path cost) and
    `nav_query_filter_vehicle` (wider profile preferring flatter terrain and
    lower obstacle density)
  - build/rebuild/release + readiness/status
  - `engine_nav_find_path`
  - `engine_nav_nearest_walkable`
  - `engine_nav_random_reachable_point(origin, radius, seed, filter)`
  - `engine_nav_is_walkable`
  - optional raycast/wall check
  - path result lifetime documented
  - async build after terrain/physics mount; queries fail safely while
    pending; rebuild on terrain edit
- `BF_Agent` exposes this through Core SDK `Nav_Service_ABI`; project-owned
  AI systems consume it through Core SDK queries, while spawn placement and
  player queries also use `nearest_walkable` / terrain height sampling via
  Core.

### 3.10 `entity-spawn` node (Core SDK)

- Core SDK entity kind/archetype `entity-spawn` with `Entity_Spawner`
  component + `Entity_Spawner` core runtime system.
- Config fields:
  - target entity/archetype definition (e.g. `human-character`)
  - `spawn_count` / initial count
  - `max_active`
  - `spawn_frequency` / interval
  - `spawn_radius` (random XZ/disk around node)
  - `place_on_terrain` (default true)
  - `allow_player_spawn` (bool)
  - `spawn_on_start`
  - `seed`
  - optional `min_spacing` / despawn on unload
- Runtime behavior:
  - active only while the node's map is active (map scope)
  - timer spawns up to `max_active` at the configured interval
  - choose random horizontal position within radius; sample terrain/nav
    height, validate walkable, place entity resting ON terrain (capsule
    half-height) so it does not fall through
  - spawn through the same SDK archetype spawn path
  - track spawned entity handles per node and clean up on node removal/map
    unload
  - defer/retry if terrain/nav not ready; stats/event for spawn failures
  - `allow_player_spawn = true` makes the node eligible for player character
    spawn/possession selection (SDK helper for controller to select a spawn
    node / spawn the player there); `false` excludes it
- Editor:
  - hierarchy row for `entity-spawn` node
  - generated inspector config fields
  - optional radius/player-spawn marker visualization
  - undo/persistence via entity+component records

### 3.11 `BF_Agent` module (navigation)

Navigation is separated from generic engine/runtime behavior into one module;
NPC/gameplay policy belongs in project code:

- Location: `Engine/src/Modules/BF_Agent` (module metadata, service/vtable
  registration, tests, build inclusion in project config).
- Provides:
  - navmesh build/query implementation (`Nav_Service_ABI`, section 3.9)
  - future low-level navigation features (e.g. tiled navmesh backends)
- Core SDK surface:
  - append-only `Nav_Service_ABI` for navigation queries/rebuilds
- Dependencies:
  - nav builds from terrain heightfield + static collider/query data exposed
    via Core SDK; no direct game or ECS gameplay imports
- Encoded traversal profiles (section 3.9):
  - character capsule: enforce clearance/slope/step fit with uniform path cost
  - vehicle/wider profile: larger clearance plus A* cost preferences for
    flatter terrain and lower obstacle density
- Availability:
  - if `BF_Agent` is not enabled/built, nav queries return false/invalid
    handles safely and systems using navigation skip safely
- Tests: `odin test Engine/src/Modules/BF_Agent`

Project-owned `AI_Wander` remains an `ai_wander` entity system schema, bound
through `Engine.bind_entity_system_runtime` to `Project.AIWander` in
`Project/ai_wander.odin`. It retains per-entity anchor/target/path/idle/RNG
state, random reachable waypoints, `Character_Move_Intent` steering, and
possession pause/resume using Core navigation queries. Tests live at
`odin test Project`.

---

## 4. Editor additions (component and system authoring)

**Landed (stage 3):**
- `BF_Editor_Level/Hierarchy.odin`: authored component and system attachment
  child rows (type + optional instance name, system enable indicator), row
  expansion persistence across rebuilds, selection sync that keeps component/
  system rows selected, and component/system selection forwarding to the
  Inspector focus hook.
- `BF_Editor/schema_inspector.odin`: schema-driven component and system sections
  below the base Inspector rows (bool, numeric, vec3, quat, enum, string/asset/
  socket fields), collapsible headers, remove controls, required-component and
  runtime-availability warnings, fuzzy-search add pickers for components and
  systems with defaults from schema, and MapDB writes through native undo.
- `BF_Editor/undo.odin`: `Undo_Authored` component/system snapshots with
  field-edit coalescing.
- Core ABI: `Editor_Extension_Point` v17 (`focus_inspector_component` /
  `focus_inspector_system`), `UI_Widget_Service` v22 (`tree_expanded`); BF_UI/
  CalcUI expose tree item expansion.
- Tests: `BF_Editor_Level/tests_hierarchy.odin` labels; Core and
  BF_Editor_Level suites pass.

### 4.1 Level hierarchy panel

Extend `BF_Editor_Level/Hierarchy.odin` (CalcUI tree already supports parent
indices, expansion and selection):

- Entity rows remain as today (roots/children, brushes, terrain markers).
- `entity-spawn` nodes are visible as entities in the hierarchy.
- For entities that carry components/systems, show expandable child rows:
  - one row per authored component, labelled by type + optional component
    name (e.g. `Character_Mover`, `Spring_Arm: ThirdPersonArm`,
    `Camera: ThirdPerson`, `Camera: FirstPerson`)
  - one row per attached system, clearly distinguished (e.g. icons/labels
    such as `System: AI_Wander`, enable indicator)
  - camera and spring-arm components are visible as attached component rows
    under their `human-character` entity
  - expansion state persisted/restored across tree rebuilds
  - selecting a component/system row selects the owning entity and tells the
    Inspector which section to focus/open
- Hierarchy rebuild signature must account for add/remove/rename/enable edits
  of both components and systems.

### 4.2 Inspector panel

Turn the hardcoded Inspector into base sections + generated component
sections + generated system sections:

- Keep Name / Transform / Model / Culling Settings base rows.
- Below them, build one collapsible section per component from the Core
  `Component_Schema` field descriptors:
  - numeric fields, vec3, bool checkboxes, enum combos, asset/socket pickers,
    colour fields
  - component header shows type + name; optional enable toggle
- Build one collapsible section per attached system from `System_Schema`:
  - enable toggle + generated config fields (e.g. `AI_Wander` radius/speed/
    idle, `Character_Movement` config, `Entity_Spawner` config)
  - warning badge if required components are missing (runtime skips it)
- Add/Remove controls:
  - Add/Remove component controls for components allowed on the entity/
    archetype
  - Add/Remove system controls for systems allowed on the entity, with
    required-component validation
  - both use a fuzzy-search picker built on existing CalcUI/BF_UI
    `make_search_field`: filtered to allowed/available types, keyboard
    selectable, default values populated from schema, undoable
- Edits write through MapDB component/system mutation APIs and the existing
  editor undo stack; changes update live editor preview/renderer state.
- For `human-character`, inspector edits cover:
  - components: `Render_Model` asset/animation defaults, `Character_Mover`
    capsule + movement tuning, each `Camera` component (view name/order,
    projection/fov/near/far, socket/boom mode, socket/offset), `Spring_Arm`
    (socket/offset, yaw/pitch, arm length, min/max zoom, spring enable/
    stiffness/damping, orbit/zoom sensitivity)
  - systems: `Character_Movement`, `Camera_Rig`, `AI_Wander`
- Archetype instances expose per-instance overrides; reset/revert to
  archetype defaults where practical.

### 4.3 Persistence

- Save/load `.bmap` components and system attachments through the
  `COMPONENTS` and `SYSTEMS` sections.
- Sidecar `.blevel` keeps any editor-only component/system/authoring state.
- Map streaming creates runtime ECS components and system attachments from
  the same records, so editor configuration and runtime behavior cannot
  diverge.
- Undo/redo covers component add/remove/edit, system add/remove/config/enable
  edits, and archetype instance changes.

### 4.4 Map-scoped editor UI

- Extension panels/tools can declare include/exclude map scope.
- On map travel events:
  - `Travel_Started`/`Travel_Ready`: map-scoped panels/tools hide or disable
  - `Map_Swapped`: map-scoped panels refresh/hide/close; hierarchy/inspector
    refresh for the new map; stale selection referencing an old-map entity is
    cleared; old-map undo entries are safely invalidated
  - `Travel_Failed`: editor UI restores with current map state intact

---

## 5. Project / game side

### 5.1 Level and assets

- Rename existing level files:
  - `Project/import/maps/Ch36.bmap` → `Project/import/maps/CCdemo.bmap`
  - `Project/import/maps/Ch36.blevel` → `Project/import/maps/CCdemo.blevel`
- Update `Project/config/project.toml`: `startup_map = "CCdemo"`; enable
  - enable required modules (`BF_Box3D_Physics`, `BF_Agent`) as appropriate;
  update editor startup map if configured.
- Keep `CCdemo` as terrain/environment map. Replace any baked static Ch36
  character node with 2–3 placed `human-character` instances and/or an
  `entity-spawn` node configured for `human-character` (e.g. count, interval,
  radius, `place_on_terrain = true`, `allow_player_spawn = true`) so multiple
  characters exist and `Y` cycling works.
- Ensure nav builds from terrain + static colliders for `CCdemo`.
- Cook Ch36 skeletal model/assets into `Project/import`; verify model,
  skeleton, clip and sockets (`mixamorig1:Head`, `mixamorig1:HeadTop_End`)
  resolve.

### 5.2 Project code (uses only `Engine` SDK)

- `Project/demo_input.odin`
  - register `"Gameplay"` context/actions via SDK:
    - movement (W/A/S/D)
    - `Player.NextCharacter` (Y)
    - `Camera.NextView` (TAB)
    - third-person orbit (MMB + mouse movement)
    - camera zoom (mouse wheel)
    - first-person mouse look (captured mouse delta)
  - bind/rebind through SDK context APIs only; no BF_Input import.
- `Project/demo_characters.odin`
  - local client controller takes possession of a `human-character` entity
    when entering `CCdemo`, selecting an eligible spawn node/instance
    (`allow_player_spawn` / default placement); later a select/possess action
    or network can call the same SDK.
  - `Y` cycles possession through human-character entities in the level.
  - writes `Character_Move_Intent` (camera-relative WASD) only for the
    possessed entity; does nothing when unpossessed.
  - response and camera retarget only run while possessed.
- `Project/game_camera.odin`
  - for the possessed entity, instantiate runtime camera objects from its
    `Camera` and `Spring_Arm` components:
    - third-person: engine `Camera_Boom` attached to head/eye socket, with
      MMB orbit yaw/pitch, arm length zoom clamped to `Spring_Arm` component
      min/max, optional spring
    - first-person: engine camera socket attachment at `mixamorig1_Head` with
      eye offset, normal captured mouse look
  - `TAB` cycles active `Camera` component/view on the possessed character.
  - mouse capture is enabled only while possessed and in first-person mode,
    released on view change, release, or UI focus.
- `Project/demo_hud.odin`
  - game-only HUD system gated by active map `CCdemo` and possession; HUD
    registered with map scope and clears/updates on map change.
  - draws bottom control labels:
    `WASD Move  •  TAB Camera  •  Y Character  •  MMB Orbit / Wheel Zoom (Third Person)  •  Mouse Look (First Person)`
  - clears/hides when no character is possessed or map changes; never shown
    in editor viewport.
- `Project/demo_map.odin` (new)
  - map travel trigger/utility built on `engine_map_travel`.
  - subscribes to map-change events; updates/removes map-scoped game UI and
    restores controls on `Travel_Failed`.
  - performs map-scoped setup when `CCdemo` becomes active (and optional QA
    travel key).
- `Project/ai_wander.odin` (new)
  - project-owned wander policy for the `ai_wander` entity system, bound with
    `Engine.bind_entity_system_runtime("ai_wander", "Project.AIWander", ...)`.
  - uses Core navigation SDK character-capsule queries, seeded waypoint
    selection, possession pause/resume, and cleans up per-entity state.
- `Project/main.odin`
  - register input contexts, controller/possession, camera component system,
    character input system, HUD system, and map-scoped systems, all scoped to
    `CCdemo` and game domain.
  - built-in systems (`Character_Movement`, `Camera_Rig`, `Entity_Spawner`)
    come from core/engine runtime; project binds `ai_wander` to its own
    `Project.AIWander` runtime and does not import `BF_Agent` directly.
  - clean up on shutdown.

---

## 6. Relation to existing plans

- **Box3D plans:** implement a generic subset only:
  - Stage 0 foundations (module enabled, fixed-step module system, tests)
  - Stage 1 bodies/shapes with entity association + `move_and_slide` +
    heightfield terrain queries
  - runtime terrain collider mount
  - character behavior lives in ECS, not physics
  - `BF_Agent` nav builds from terrain heightfield + static collider data.
- **Editor plan:** extends DP5 (Inspector) with schema-driven component/system
  sections and fuzzy-search add pickers; DP14 (Level Editor hierarchy) with
  component/system rows; adds map-scoped panels/tools and authoring
  persistence for components/systems/archetypes. No editor HUD changes.
- **Nodegraph plan:** deferred; no animation/script graph required for this
  milestone. Schema registries share the catalog style used by the nodegraph
  plan; future AI behavior graphs can live in `BF_Agent` and use that
  substrate.

---

## 7. Implementation order

1. [DONE] Input SDK contexts/actions/bind/rebind/wheel + BF_Input fixes;
   migrate engine contexts; tests.
2. [DONE] Component + system schema registries + MapDB component/system
   storage/streaming + ECS SDK entity/component/system operations +
   `human-character` archetype.
3. [DONE] Editor hierarchy component/system rows + schema-driven Inspector sections +
   fuzzy-search add pickers + undo/persistence.
4. [DONE] Generic physics `move_and_slide`, fixed-step system, runtime terrain
   collider; `Character_Move_Intent` + `Character_Movement` system.
5. [DONE] Camera socket attachment + camera boom; component-driven camera rig + view
   switching + possession.
6. [DONE] Async map travel + map-change events + map-scoped system/UI gating +
   HUD SDK.
7. [DONE] `BF_Agent` module: `Nav_Service_ABI` navmesh (terrain grid build +
   queries, character/vehicle traversal profiles); project-owned `AI_Wander`
   system bound via Core SDK.
8. [DONE] `entity-spawn` node + `Entity_Spawner` system + player spawn selection.
9. [DONE] Assemble `CCdemo` (level instances/entity-spawn/nav config, project
   scripts/input/HUD/map, validation).
10. [DONE] Direct animation playback SDK/service and Ch36 locomotion clip
    switching (Idle/Run), verified in the Ccdemo runtime.
11. [DONE] Single-player offline default and speed-aware Ch36 walk playback
    verification in `CCdemo`.
12. [DONE] Camera hidden-bone group arrays + FP Free-look/Orient-to-Camera,
    Character_Mover Orient-to-Movement/Strafe, steep-slope ragdoll slide,
    compact main menu + Escape toolbar with Controls/Options/Graphics panels,
    Idle.fbx retargeted clip and speed-weighted Idle->Run blending.
13. [DONE] Rendered-camera movement basis for WASD and third-person cursor
    world look-at.
14. [DONE] Normalize +Z-facing glTF/Mixamo character rigs at skin load
    (root/head frames, head inverse bind, clip frames) so rendering, sockets,
    look-at and character facing all agree on -Z forward.
15. [DONE] Left Alt (`Player.ToggleFreeLook`) toggles the FirstPerson camera
    between Free-look and Orient to Camera.

---

## 8. Validation / acceptance

- SDK/input:
  - game/project code has no direct `BF_Input`/`BF_ECS` imports.
  - contexts push/pop and priority override behave correctly; actions can be
    bound and rebound through SDK calls.
- Editor:
  - `CCdemo` hierarchy displays `human-character` entities and `entity-spawn`
    nodes; expanding shows components (including cameras and spring arm) and
    attached systems.
  - Inspector lists/adds/configures components and systems via fuzzy search;
    config persists to `.bmap`, reloads, and undoes; runtime honors enabled/
    config (e.g. disabling `AI_Wander`, changing radius/speed).
  - Inspector edits component config (camera fov/projection/socket, spring arm
    min/max zoom/spring, character mover tuning); edits save to `.bmap` and
    reload; undo/redo works.
  - editor viewport shows no control-tips HUD.
  - with `BF_Agent` unavailable, `ai_wander` is flagged unavailable instead
    of crashing.
- Map travel:
  - map events fire for travel start/swap/fail; map-scoped systems stop on
    map swap; map-scoped HUD/editor UI hide/update; failed travel preserves
    current map and restores UI.
- Navigation/AI:
  - `BF_Agent` nav world becomes ready after terrain/physics mount; path,
    random reachable point, and walkable queries return correct results on
    terrain.
  - character capsule profile enforces capsule fit with uniform path cost
    (ignores obstacle density/incline preference); wider vehicle profile
    enforces larger clearance and prefers flatter terrain and routes away
    from obstacles.
  - every unpossessed `human-character` wanders to random reachable waypoints
    and picks new ones on terrain; stops when possessed and resumes on
    release; no character falls through terrain.
- `entity-spawn`:
  - spawns configured count at the configured interval within radius ON
    terrain, respects `max_active`, cleans up on node removal/map unload;
    `allow_player_spawn = false` excludes node from player spawn, `true`
    allows it.
- Runtime:
  - single-player builds default to `Offline`; `CCdemo` renders the active ECS
    world, not an empty listen-server local client world.
  - `CCdemo` boots, terrain collides, multiple Ch36 characters stream/spawn
    as ECS entities.
  - Ch36 characters play the retargeted `Idle.bANIM` (baked from
    `Project/assets/Idle.fbx`) while stationary and blend into the `Run` (walk)
    clip with horizontal movement (speed threshold ignores settling jitter; the
    `Run` playback rate scales with horizontal speed within the configured
    limits). Stationary characters do not inherit horizontal drift from
    ground-snap sliding on walkable slopes; slopes steeper than the configured
    mover `slope_limit` (default 45 degrees) enter a ragdoll slide (control
    disabled, downhill gravity slide) until reaching walkable ground.
  - First-person cameras hide configured `hidden_bones` groups from the
    attached skinned mesh (default Head + HeadTop_End) and expose the group list
    in the editor Inspector; no head/hand mesh clips the near plane.
  - Character_Mover `Orient to Movement` keeps turning the character toward
    movement; `Strafe` moves camera-relative without changing facing. First
    person camera `Orient to Camera` follows camera yaw only (not pitch) while
    `Free-look` rotates independently within a character-relative yaw
    constraint.
  - Escape opens the in-game toolbar (MAIN MENU / CONTROLS | OPTIONS | GRAPHICS
    / QUIT); MAIN MENU returns to an empty startup menu, QUIT closes the app.
    Controls rebinds listed actions by pressing a key; Graphics exposes all
    `Graphics_Settings` fields (paged, with +/-); Options toggles HUD hints and
    health bars. The startup menu is a compact vertical PLAY / CONTROLS /
    OPTIONS / GRAPHICS / EXIT column; PLAY opens the map list and selecting a
    map row outlines it, with OPEN loading the selected Ccdemo map.
  - client can take control of a character; controls do nothing when not
    possessed.
  - WASD moves the possessed character on terrain, character rotates to
    movement direction.
  - `Y` cycles active character and retargets camera views.
  - `TAB` cycles first-person (head socket) and third-person (spring arm).
  - `ALT` toggles first-person Free-look (`look_mode` 0) and Orient to Camera
    (`look_mode` 1) on the FirstPerson camera component.
  - first-person uses captured mouse look; third-person MMB+mouse orbits
    around socket; mouse wheel zooms arm within exposed min/max limits;
    optional spring smooths follow.
  - control-tips HUD appears at bottom only while controlling in `CCdemo`;
    hidden otherwise.
  - async map travel loads a new map in background and unloads current after
    swap; failure preserves current map; map-scoped systems only run on their
    maps.
- Tests:
  - `odin test Engine/src/Core`
  - `odin test Engine/src/Modules/BF_Input`
  - `odin test Engine/src/Modules/BF_Box3D_Physics -define:ODIN_TEST_THREADS=1`
  - `odin test Engine/src/Modules/BF_ECS`
  - `odin test Engine/src/Modules/BF_MapDB`
  - `odin test Engine/src/Modules/BF_Agent`
  - `odin check Project -no-entry-point`
  - build/run Debug and Editor profiles; manual control pass in `CCdemo`.

---

## 9. Status log

- **Stage 1 — Input SDK: done.** Core input SDK surface, BF_Input facade and
  resolver fixes, mouse wheel source/events, legacy compatibility, explicit
  `Engine.Camera`/`Engine.DebugView` contexts, engine/editor binding migration,
  and serialized input tests landed; all input and Core tests pass.
- **Stage 2 — Schemas, MapDB and ECS SDK: done.** Component/system schema and
  archetype registries, MapDB COMPONENTS/SYSTEMS persistence and streaming, ECS
  SDK entity/component/system operations, and `human-character` archetype
  landed with tests.
- **Stage 3 — Editor authoring: done.** Scene Hierarchy component/system rows
  with expansion persistence and Inspector focus routing; schema-driven
  Inspector sections with add/remove pickers, warnings, and native undo; Core
  extension point v17 and widget service v22 additions landed with tests.
- **Stage 4 — Generic physics and character movement: done.** Core physics
  SDK body/shape/move_and_slide/raycast additions, Box3D generic bodies and
  capsule slide, fixed-step runtime system, runtime terrain collider + height
  query, and `Character_Move_Intent` + `Character_Movement` bound to the
  schema with body lifecycle and tests all landed.
- **Stage 5 — Cameras, rig and possession: done.** Projection/lens APIs, camera
  socket attachment, camera boom/spring arm with orbit/zoom/spring and
  `.PostUpdate` attachment stepping, controller possession/view APIs, and the
  component-driven `Camera_Rig` system landed with Core and BF_ECS tests.
- **Stage 6 — Async map travel, map-scoped gating and HUD: done.** Core map
travel/status/cancel/list/identity APIs and main-thread change events landed
  (`Map_Change_Event` phases start/ready/swapped/failed, subscribe/unsubscribe);
  BF_MapDB stages `.bmap` parsing on a worker and swaps documents atomically
  with failed travel/swap preserving the active map; BF_DAG and BF_ECS gate
  systems/schemas by map scope (demo entity systems scoped to `CCdemo`); HUD
  service ABI + BF_UI game-only CalcUI overlay host with map-scoped layers;
  editor map-event handling (undo/selection/hierarchy refresh on swap, map-scoped
tool visibility, travel-busy hide) and Core/BF_DAG/BF_MapDB tests landed.
- **Stage 7 — `BF_Agent` navigation and AI: done.** Core navigation SDK
  (`Core/nav.odin`: append-only `Nav_Service_ABI` with safe wrappers) and the
  `BF_Agent` module landed with terrain-aware grid navmesh: incremental async
  build from map terrain heightfield or explicit heights, slope/step checks,
  static box footprint rasterization, clearance erosion by agent radius,
  8-connected A* with path smoothing, nearest walkable, deterministic random
  reachable point, walkability/line queries, and default-world
  tracking/rebuild on map changes. `Character_Movement` honors intent
  magnitude as a speed multiplier so AI speed config applies. Project
  defaults/config, test runner, CI check/test lists and
  `odin test Engine/src/Modules/BF_Agent` coverage updated.
- **Stage 7 revision — navigation profiles and project-owned AI: done.**
  `Agent_Service_ABI` removed; `BF_Agent` is navigation-only. `Nav_Query_Filter`
  gained `slope_cost`/`obstacle_cost` with character-capsule (uniform cost) and
  wider vehicle (flatter terrain / lower obstacle density preference) helpers;
  path smoothing respects traversal cost. `AI_Wander` moved to
  `Project/ai_wander.odin`, bound through new
  `Engine.bind_entity_system_runtime` (`Core.Entity_System_Context`) and
  `ai_wander` schema runtime `Project.AIWander`, with Project integration
  tests. All Core, BF_ECS, BF_Agent and Project tests/checks pass.
- **Stage 8 — `entity-spawn` node, spawner system and player spawn selection: done.**
  Core spawn SDK (`Core/spawn.odin`: `Spawner_Config`, defaults, config parsing,
  `Spawner_Stats`/`Spawn_Failure`) and the `entity-spawn` archetype with an
  enabled `entity_spawner` system landed. The `Entity_Spawner` runtime
  (`BF_ECS/EntitySpawner.odin`, bound by BF_ECS) spawns the target archetype on
  the initial count and configured interval within radius, samples nav/terrain
  height to place characters on the surface, validates walkability, respects
  `max_active`/`min_spacing`, defers and retries while terrain/nav is not ready,
  records stats, and cleans spawned entities up on node removal/map unload.
  Player spawn selection helpers find the lowest-handle eligible
  `allow_player_spawn` node and spawn/track the player there through the ECS
  service ABI; the editor hierarchy tags `entity-spawn` rows. Core/Schema and
  BF_ECS tests cover archetype config, spawning/caps, cleanup, nav deferral,
  runtime terrain fallback and player spawn selection.
- **Stage 9 — `CCdemo` assembly: done.** `Project/import/maps/CCdemo.bmap`
  was rebuilt from `terraintest` terrain cropped to 128 cells (256 m at 2 m
  cells) so the nav grid fits the `BF_Agent` cell budget; the old `Ch36.bmap`
  (an asset test map with no terrain) was removed and `Ch36.blevel` renamed to
  `CCdemo.blevel`. The map contains two placed `human-character` entities and
  an `entity-spawn` node configured for `human-character` (count 2, max active
  5, radius 10, `place_on_terrain`, `allow_player_spawn`). `project.toml` now
  starts on `CCdemo` and enables `BF_Box3D_Physics`; `editor.toml` startup map
  updated. Ch36 assets were re-cooked so `skeletons/ch36.bSK` carries joint
  names and `human-character` points at `models/Mesh.bmodel` with socket
  `mixamorig1:Head`. BF_ECS fixes: runtime-spawned archetype entities join a
  visible chunk (`Chunk_Membership`/`Spatial_State` plus chunk index), entity
  destroy clears chunk membership, and `Camera_Rig` publishes `look_yaw`/
  `look_pitch` on `Character_Move_Intent`; `BF_Box3D_Physics` exports its DLL
  entry point under the rbs-generated `BUILDING_BF_BOX3D_PHYSICS_DLL` define;
  Core `Input_Key` gained `Y`/`Tab`. Project code added `demo_input.odin`,
  `demo_characters.odin`, `demo_hud.odin`, `demo_map.odin`, rewrote
  `game_camera.odin` and `main.odin` (all Core-SDK-only, game-domain systems,
  possession-gated input, camera-relative movement, map-scoped HUD/events and
  fail-restore, optional F5/F6 QA travel). Tests/checks: Core, Core/Schema,
  BF_ECS, BF_Input, BF_MapDB, BF_Agent, BF_Box3D_Physics, Project tests and
  Project checks (default/editor/headless) pass. Manual interactive control
  pass in the Debug profile remains for a desktop run.
- **Stage 9 revision — paged large-scale navigation: done.** `BF_Agent` nav
  now supports large-scale terrain without materializing the whole world into
  RAM: tiled maps are sampled on demand through `engine_mapdb_terrain_source`
  with a bounded LRU cache of decoded source tiles; nav grids above the legacy
  cell budget (or any tiled map) store cells in lazily built 64x64 pages with a
  bounded LRU page cache, halo-local chamfer clearance, and sparse paged A*
  state/heap/path storage. Small flat grids keep the existing asynchronous
  full-grid build and query path. `BF_Agent` tests cover a 4096x4096 tiled nav
  grid (bounded pages/tiles, path/nearest/line queries, obstacle erosion, map
  rebuild).
- **Stage 9 revision — `CCdemo` manual control pass: done.** Runtime fixes:
  camera/socket/boom/controller state now lives behind service-registry shared
  structs (`Core.CameraState`, `Core.Controllers`) so host stepping and module
  `Camera_Rig` see the same state; flat heightfield terrain is published to the
  renderer on boot and travel swap; Ch36 skeleton cooking preserves non-joint
  ancestors (the `Armature` transform) as appended joints so rest pose and clips
  keep the source hierarchy; F5/F6 QA travel keys moved to an always-active
  `MapTravel` input context so the return trip works without possession. Ch36
  was re-cooked from `ch36_run.gltf` (66 joints incl. `Armature`; `Idle`/`Run`
  clips). Manual Debug run verified: HUD, WASD terrain movement, `Y` character
  cycle, `TAB` first/third-person views, first-person captured look, MMB orbit,
  wheel zoom, and F6/F5 travel (terrain remount, possession release/reacquire,
  HUD and character restored after async model reload). Caveat: `terraintest`
  has no entities/camera, so F6 shows the pre-existing fallback camera view
  (placed below its terrain) while mount/swap still succeed; F5 returns to
  `CCdemo`. Tests/checks pass with `-define:ODIN_TEST_THREADS=1` (default
  multi-threaded test runner races shared package test globals): Core,
  Shared/Asset_Formats, BF_Input, BF_Box3D_Physics, BF_ECS, BF_MapDB, BF_Agent,
  Project tests; Project and asset_converter checks.
- **Stage 10 — Direct animation playback and Ch36 locomotion clips: done.**
  Restored the Core animation service SDK (`Core/animation_service.odin`) and
  implemented its direct playback provider in BF_GPU
  (`Animation_Service.odin`, registered as `BF_Anim.Service`): named clip
  playback, weighted clip blending, seek, pause and playback rate over the
  per-entity skin playback table. Added `Project/demo_animation.odin`
  (`Project.DemoAnimation`, `.PreRender`) which detects horizontal transform
  movement for every `human-character` and switches between the Ch36 `Idle`
  and `Run` clips, retrying when the renderer has not bound the skin yet.
  BF_GPU animation-service tests cover named playback, pause/resume, speed,
  seek, blend and missing clips; Core, BF_GPU and Project checks/tests pass.
- **Stage 10 revision — runtime verification and idle threshold: done.**
  Removed the redundant `Engine_Runtime_ABI` cast in
  `Core/engine_runtime.odin` so the Debug profile builds cleanly with the
  current Odin toolchain, and verified `Project.DemoAnimation` runs in the game
  DAG with the Ch36 skin exposing `Idle` and `Run`. Movement detection now
  uses the engine frame dt and a horizontal speed threshold instead of raw
  per-frame position delta, so settling/physics jitter no longer pins a
  stationary possessed character to `Run`. Rebuilt Debug and captured
  `CCdemo`: stationary characters return to `Idle` and moving characters play
  `Run`. Core tests (23) and Project check pass.
- **Stage 11 — Offline single-player default and Ch36 walk playback: done.**
  Changed `DEFAULT_NETWORK_SETTINGS.default_mode` back to `.Offline` so normal
  single-player game runs (including `CCdemo`) keep rendering the active ECS
  world instead of switching the renderer to an unpopulated listen-server local
  client world; `BF_REP` listen/client sessions remain opt-in through
  `[network_settings]`, `--listen` or `--connect`. `Project.DemoAnimation` now
  selects `Idle`/`Run` through tested helpers, scales the `Run` playback rate to
  horizontal speed (`5 m/s` reference, clamped `0.5–2.0`) via
  `engine_anim_set_speed`, and retries clip binding until the renderer exposes
  the skin. Added Project animation-selection tests and a Core default-session
  test. Verified Debug build/capture with default settings: `CCdemo` shows
  Ch36 characters with the `Idle`/`Run` clips bound and moving characters play
  the `Run` walk cycle. Core tests (24, single-threaded), Project tests (3),
  and `odin check Project -no-entry-point` pass.
- **Stage 12 — Main menu, AI health bars and first-person presentation: done.**
  Added a game startup main menu overlay (`Project/main_menu.odin`) shown on an
  empty world: Play button plus a save list discovered from
  `<asset_root>/maps/*.bmap` and filtered to `CCdemo`; selecting an entry travels
  asynchronously into that map, controls/HUD are suppressed while the menu is
  active, and `BF_SKIP_MENU` / `BF_MAP` / `BF_MAP_PATH` bypass the menu. Added
  first-person head hiding: Core animation ABI `set_hidden_bone` plus
  `engine_anim_set_hidden_bone`/`engine_anim_clear_hidden_bone`, BF_GPU
  `hidden_joint` on skin playback/instances with vertex rejection in the skinning
  shader, and `Camera_Rig` hiding the first-person `Camera` socket bone while
  `attach_mode == 1` (cleared for third-person, deactivation and destroy). Added
  input mouse-position ABI/implementation for menu hit testing and fixed BF_UI
  HUD label text ownership. Added health bars above non-possessed
  `human-character` entities (full green until a health component exists). Fixed
  idle T-pose presentation: the cooked `Idle.bANIM` is a static rest pose, so
  `Project.DemoAnimation` holds `Run` frame 0 paused while stationary and plays
  `Run` with speed-scaled playback while moving; Ch36 walk animation verified in
  captures. Added Project menu/HUD/animation tests and a BF_GPU hidden-bone test.
  Validation: `odin check Project -no-entry-point`, `odin test Project
  -define:ODIN_TEST_THREADS=1` (6 tests), BF_GPU hidden-bone test,
  `./rune.exe build DEBUG`, and menu/gameplay captures pass; Ch36 characters
  animate with the walking clip and AI characters show health bars.
- **Stage 12 revision — control release, slope drift, editor domain gating: done.**
  `BF_Input` now clears latched raw key/mouse levels on `Window_Focus_Lost` and
  `BF_GPU` forwards key-up events even when UI keyboard capture starts between
  press and release, so actions cannot stick after a press. `Character_Movement`
  locks horizontal position when movement intent is zero so downward ground-snap
  sliding along sloped terrain no longer drifts or keeps `Run` active after input
  release; a sloped-terrain regression test covers stationary capsules. Demo
  animation explicitly anchors and pauses `Run` at frame 0 while idle (`Idle.bANIM`
  is a static T-pose). ECS schema systems and stage runners mark `.Game` so AI
  movement systems are skipped in editor builds until PIE, matching the DAG domain
  filter; `Project.DemoAnimation` remains `.Any` so editor previews show the
  standing pose. WASD project axes remain inverted relative to raw `BF_Input`
  levels, health bars/first-person head hiding and the Play -> Maps menu flow are
  unchanged. Added BF_Input focus-loss and BF_ECS slope regression tests; BF_Input
  (10), BF_ECS (23), Project (6) tests, BF_GPU/Project checks, and Debug capture
  pass. Fixes the lingering movement / always-running-animation failure.
- **Stage 13 — camera hidden bones, modes, slope ragdoll, menus and Idle:
  done.** Core added `.String_List` component fields (cloning/MapDB
  persistence and Inspector text editing), camera `hidden_bones` array,
  `look_mode` (Free-look/Orient to Camera) and Character_Mover
  `orientation_mode` (Orient to Movement/Strafe); extended the animation ABI
  with multi-bone `set_hidden_bones`; BF_GPU serializes up to eight hidden
  joints in playback/instances and the vertex shader hides vertices weighted to
  any of them (head/head-top hidden in first person). Camera rig now applies
  the hidden-bone list whenever a first-person socket view is active, turns the
  character yaw in Orient-to-Camera mode, and clamps free-look yaw relative to
  the body. Character movement skips facing turns in Strafe mode and detects
  ground slopes beyond `slope_limit` (including >60 degree wall-contact slopes)
  to enter a control-disabled ragdoll gravity slide until walkable ground.
  Project added the deterministic last-key scancode input service query,
  `engine_quit_request`, HUD game-capture suppression, compact vertical main
  menu (PLAY/CONTROLS/OPTIONS/GRAPHICS/EXIT + map list selection), Escape
  toolbar (MAIN MENU / CONTROLS|OPTIONS|GRAPHICS / QUIT), controls key
  rebinding, options toggles, paged all-field graphics panel, and Idle/Run
  speed-weighted animation blending. The converted `Idle.fbx` clip was retargeted
  from its 53-joint source onto the 66-joint `ch36.bSK` skeleton (translation
  scale 100x, Hips root-axis correction) and written as `Idle.bANIM`; runtime
  loads `Idle` and `Run` and shows Ch36 in the Idle stance (no T-pose) in the
  Debug capture. Tests: BF_GPU hidden-bone/blend subset (2), BF_Input (10),
  BF_ECS (25 incl. strafe + steep-slope ragdoll), BF_MapDB (43 incl.
  String_List round-trip), Core (24), Project (9); Project checks (game and
  RUN_EDITOR) and `rune build DEBUG` pass. Main-menu capture verified the
  compact vertical column; gameplay capture verified Idle pose and skin clips
  `Idle`/`Run`.
- **Stage 14 — first-person head hiding/look-at, movement controls, graphics
  widgets: done.** Movement input signs were restored to camera-relative forward
  (`W`) and right (`D`) so WASD matches the look yaw; `turn_speed` default and
  the `CCdemo` mover are 18; `Jump` (Space) writes `character_move_intent.jump`
  and `Player.ToggleOrientation` (Left Control) switches Character_Mover
  `orientation_mode` between Orient-to-Movement and Strafe. The local `CCdemo`
  map also carries `orientation_mode=0`, `turn_speed=18` and the FirstPerson
  camera fields (`inherit_socket_rotation=true`, `use_view_angles=false`,
  `look_mode=0`, `hidden_bones` = Head/HeadTop_End/Neck). Core added the
  cross-DLL `Engine_State.game_ui_active` binding (API version 4) so BF_GPU,
  BF_ECS and BF_Editor share game-menu UI capture: the renderer hides the cursor
  on relative-mouse capture and Escape menus release capture and suppress look.
  The animation ABI gained `set_look_at`; BF_GPU adds `Look_At.odin`
  (head tracks the active view; Neck/Spine2/Spine1 receive descending 0.35 /
  0.20 / 0.10 rotations with the head taking the remainder), packs up to four
  local overrides into `Gpu_Skin_Instance`, applies them in `SkinPalette.comp`
  and the CPU socket evaluator, and `Camera_Rig` drives the chain from the
  third-person boom or first-person view angles. Hidden-bone rendering now
  outputs a smooth hidden flag from `TraditionalVertexBody.glsl` and discards
  mixed hidden triangles in Traditional, depth-prepass, shadow and outline-mark
  fragments, fixing stretched/clipped first-person walking artifacts. The
  paged graphics panel now uses dropdown menus for V-Sync, frame limit, AA,
  shadow/particle/terrain quality and checkboxes for boolean toggles (numbers
  keep `-`/`+`). Tests: BF_GPU 200 pass (new 3 look-at solver/packing tests),
  Project 10 pass (new graphics widget/menu test); shader compile 6 changed
  shaders OK; `rune build DEBUG`, `odin check Project`, and Debug captures
  verified Ch36 standing Idle, walking Run, clean first-person head/neck
  hiding with head look-at, AI health bars and the compact main menu.
- **Stage 15 — rendered-camera movement basis and third-person cursor look-at:
  done.** `Project/game_camera.odin` now derives the camera-relative movement
  forward/right basis from the active rendered camera view-projection matrix
  (with the published intent yaw as fallback), so WASD follows the actual
  on-screen camera view. Added `Project.MouseLookAt` (PreRender) which traces
  the free third-person cursor through the active camera into the world with
  unprojection and physics raycasting (skipping the controlled capsule) and
  aims the procedural head look-at at that world point; first-person and
  captured MMB orbit keep centered camera aim. Added pure movement/camera-ray
  tests in `Project/tests_demo_movement.odin`. `odin check Project
  -no-entry-point` and Project tests (11) pass; unrelated in-progress BF_ECS
  working-tree edits were left untouched.
- **Stage 16 — character rig forward-basis normalization (input inversion fix):
  done.** Root cause of the still-inverted controls: the cooked Ch36 rig is
  authored +Z-forward (glTF/Mixamo convention: rest toes and face along +Z,
  and the head joint's local -Z points out of the back of the head), while
  engine character facing, third-person camera placement, socket cameras and
  the look-at solver all assume -Z-forward. The body therefore faced backwards
  relative to movement and camera, and the head look-at (including the
  cursor-targeted third-person look-at) aimed opposite the mouse. Added
  `Engine/src/Modules/BF_GPU/Skin_Rig_Basis.odin`, which detects +Z-facing
  humanoid rigs from the rest-pose foot->toe horizontal direction at skin load
  and normalizes them: the root local frame is premultiplied by a 180-degree Y
  rotation (rotating the skinned result and sockets in model space; inverse
  binds untouched), the head joint local frame is rotated by the same 180
  degrees in its own space with the head inverse bind and child locals
  compensated so the rendered pose is unchanged while the head's local -Z
  becomes the face direction, and the same edits are applied to every decoded
  clip frame. `BF_GPU/Skin_Loader.odin` computes the plan and applies it to
  rest/IBM/CPU-source/clip data before upload or socket evaluation. Added CPU
  tests in `BF_GPU/tests_skin_basis.odin`; BF_GPU tests (202) and
  `odin check Project -no-entry-point` pass. Rebuilt Debug and recaptured
  `CCdemo`: the third-person camera now sits behind the character with its back
  to the camera (previously its front was shown), so WASD facing and head/gaze
  look-at agree with the camera and cursor. No cooked asset regeneration was
  needed.
- **Stage 17 — Left Alt first-person free-look toggle: done.** Added
  `Core.Input_Key.LeftAlt` (SDL scancode 226) and project action
  `Player.ToggleFreeLook` bound to Left Alt, listed in the Controls rebind
  panel and shown in the HUD hint. Pressing it while possessing flips the
  `FirstPerson` camera component's authored `look_mode` via
  `engine_ecs_component_set` (0 = Free-look, 1 = Orient to Camera), matching
  the existing strafe-mode toggle pattern; `Camera_Rig` already reads
  `look_mode` dynamically. `odin check Project -no-entry-point` passes and the
  Debug profile rebuilds cleanly.
- **Plan complete:** all stages 1-17 are landed; no remaining planned work.
