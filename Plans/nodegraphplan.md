# Nodegraph Plan

Status: current as of 2026-12-16.

**Landed (2026-12-16):** S1 Script catalog and graph panel. `BF_Editor_Level/Script_Graph.odin` registers the `Script` execution kind and a 78-type catalog (entries On Begin Play/On Tick/On Event/On Interact/Run Once, flow Branch/Sequence/Do Once/Gate/Flip Flop/Multi Gate/For Loop/While Loop/Return/Pass Through, variables, inputs, math/logic/vector nodes ported from the CalcUI blueprint catalog, Output, and v1 host effects Log/Get Transform/Set Transform/Spawn Entity/Destroy Entity/Set Material Parameter). The panel is a `.Center` tool tab with New/Open/Save dialogs writing `assets/graphs/script/script.bgraph`; the kind's allowed-node list drives the filtered palette, `allow_cycles = true` matches the blueprint VM guard model, and type matching is case-insensitive exact like the example. CalcUI `Graph_Kind_Allows_Type` now rejects exec node types when the active kind is not execution, so programmatic creation matches the palette filter. Tests in `tests_script.odin` cover catalog/kind/palette filtering, exec-type rejection in dataflow kinds, and `.bgraph` round-trip of types, config and wires. The runtime evaluator remains S2.

**Landed (2026-12-16):** S2 Script runtime. New runtime module `Modules/BF_Graph` with `BF_Graph.toml`, module IDENTITY (`Runtime`, `Scripting`) and an enabled entry in `Project/config/project.toml`; it imports only Core and never BF_UI/CalcUI. `graph.odin` owns the GUI-free graph document and values, `parse.odin` reads the CalcUI `.bgraph` text (`version=1`, nodes/ports/configs/wires, tolerant of unknown node types), `catalog.odin` registers the 78 Script definitions explicitly through `Graph_Catalog` (lazy heap-backed init behind a mutex, no `@(init)` globals) with all flow, variable, input, math/logic/vector, Output and host-effect evaluations, and `runtime.odin` runs instances with Begin Play/Tick/Event/Interact/Run Once entry dispatch, persistent variables and node state, Return, step budget, data-cycle/execution-depth/type/missing-value/unknown-type diagnostics, a bounded execution trace, optional host-interface hooks for S3, and `Runtime_Run_Auto` by revision. Tests in `tests_runtime.odin` (added to `Project/rbs/test_runner.odin`) cover the catalog, Branch/Sequence/Do Once/Gate/Flip Flop, For/While loops, variables and instance isolation, step budget, data cycle, missing value, type mismatch, depth limit, auto-run revision skipping, all entry kinds, `.bgraph` parsing and unknown node types; the module also builds as a DLL in Debug and Release without the editor. Host bridge and ECS remain S3.

**Landed (2026-12-16):** A1a Animation/Rig catalogs, compiler and editor graph panels. `Modules/BF_Graph/animation_catalog.odin` defines the shared Animation and Rig catalogs (Animation state machine/states/transitions, clips/poses/cached poses, 1D/2D/bool/layer/additive blends and samples, pose graph, root motion, events, sync groups/phase, curves/attributes/morphs/parameters, Rig pose I/O/transforms/IK/aim/secondary/queries/limits plus shared constants/math/vector/quaternion helpers) with explicit lazy `Animation_Catalog`/`Animation_Catalog_Shutdown`, `Graph_Add_Anim_Node` and `Animation_Type_Compatible`; `graph.odin`/`parse.odin` now retain `meta` rows (`Graph_Get_Metadata`, `Graph_Set_Metadata`, `Graph_Parse_Text`). `Modules/BF_Graph/animation_compiler.odin` compiles `.bgraph` to the versioned `Compiled_Program` (node/link, state/transition, typed parameter, clip name+stable id, event, sync group, cached pose, curve/attribute/morph channel, chain, bone mask, query, and embedded/shared Rig subprogram tables) with deterministic topological ordering and node-anchored diagnostics for invalid kind, unknown/unsupported/`cpu_preview_only` nodes, invalid wires, missing inputs, type mismatches, data cycles, missing/multiple sinks, missing/none/duplicate default states, invalid transitions, duplicate/unreachable states, invalid/unresolved clips/bones/rigs, recursive or wrong-kind rigs, duplicate/unknown cached poses, sync leader/group errors, parameter type conflicts, invalid configs/events/channels and budgets; invalid graphs produce no program. `Core/animation_service.odin` appends typed parameters, root motion, event polling, montage commands, character state and replication snapshot ABI/helpers (v2), and `Core/Editor/preview_viewport.odin` adds the preview viewport service ABI types/helpers (no provider yet). New editor-only `Extensions/BF_Editor_Anim` registers Animation Graph and Rig Graph `.Center` panels built from the BF_Graph catalog descriptors, saves/loads under `assets/graphs/animation/` and `assets/graphs/rig/`, and validates the live graph through `BF_Graph.Compile_Graph` (with a Rig file resolver) logging node-anchored diagnostics. Tests in `BF_Graph/tests_animation_compile.odin` cover the catalogs, valid locomotion graph with bool transition/1D blend/Pose Graph Look At rig, clip identity by name, metadata, and the validation diagnostics; `BF_Editor_Anim/tests_anim_graph.odin` covers kind filtering, panel/round-trip catalog parity, save/load/validate through CalcUI and the embedded Look At rig. Preview actor/viewport providers, external UI textures, the Animation Player panel and embedded previews remain A1b.

**Landed (2026-12-16):** S3 Script host bridge and ECS. `Core/Schema/component_schema.odin` registers the authored `script` component (`graph_path` string) for the inspector, `.blevel` persistence and the ECS SDK. `Modules/BF_ECS/Script.odin` adds `Script_World_State` to `World`, per-entity `Script_Instance` records behind a stable `Script_Instance_Handle`, the `ECS.Script` Update/Game system ticking instances in stable entity order (sorted by entity id), activation with `Runtime_Begin_Play` on first tick, deactivation on component removal/entity destroy (deferred when a script destroys its own entity) and `.bgraph` size/mtime revision reloads (0.25 s poll or `world_script_poll_reloads`; a path change reactivates). The single `BF_Graph.Host_Interface` is implemented as Host API v1: terminal log, transform read/write (`self`/`owner` or spawn token, Euler radians), archetype/model spawn with token output, token destroy and material-parameter storage queryable through `world_script_material_parameter_get` (renderer shader binding is not wired yet). `BF_ECS` declares a `BF_Graph` dependency. Tests in `BF_ECS/tests_script.odin` cover activation, spawn/move/log host effects, reload with a stable instance handle, removal stopping the instance, spawn/destroy cleanup and material-parameter recording.

**Landed (2026-12-16):** A1b preview actors, preview viewports, external UI GPU textures and Animation Player panel. `BF_GPU/Preview_Actor.odin` implements `new_preview_actor_service` registered as `BF_GPU.PreviewActors`: it creates renderer-owned preview entities that parse cooked `.bmodel`/`.bmesh` geometry (matching `Asset_Loader`'s submesh and dequant selection, LOD0), `.bSK` skeletons (with a `skeletons/` fallback for legacy model paths) and matching `animations/*.bANIM` clips, evaluates a CPU studio pose/palette with the existing `Socket.odin` blending and Look At composition, uploads preview vertex/index buffers and a device-address palette buffer, and routes live-animation-service calls for preview entities (`play_clip`, `blend_clips`, `set_time`, `pause`, `set_speed`, hidden bones, `look_at`). `BF_GPU/Preview_Viewport.odin` registers `new_preview_viewport_service` as `BF_GPU.PreviewViewports`: up to `PREVIEW_VIEWPORT_MAX` (4) independent offscreen RGBA8+D32 targets with sanitized orbit cameras, dirty resize/target recreation, retired target/actor clean-up, external texture ids (`PREVIEW_TEXTURE_ID_BASE+`), and the `Passes/Preview/Preview.{vert,frag}` skinning pass (push constants: `mat4 viewProj` + buffer reference = 72 bytes) recorded by `render_pass_preview` before the UI overlay. `Core/UI/ui_draw.odin` (v3) and `ui_widgets.odin` (v42) append external texture bind/unbind, `BF_UI` stores renderer-owned external ids in `BF_UI_Context.external_textures` without uploading/destroying pixels, `BF_GPU/UI_Draw.odin` tracks the mapping, and `BF_GPU/UI_Render.odin` reconciles external ids against `preview_ui_texture_target` into descriptor sets (recreating them when a target revision changes, releasing them on unbind/hide). `Extensions/BF_Editor_Anim/Preview_Panel.odin` adds the shared embedded preview actor/viewport, orbit camera and texture-rect widget used by the Animation/Rig graph panels and the new `.Center` Animation Player panel (`Animation_Player.odin`: Play/Pause/Step, clip combo, timeline scrub, speed, Loop and Root Motion controls). Graph panels add skeleton metadata editing persisted through graph metadata (`skeleton`) and `anim_panel_validate` now passes an `ANIM_EDITOR_RIG_RESOLVER` (skeleton path resolution, bone/alias list and skeleton/joint-matched clips with asset-DB or stable-hash ids) into `BF_Graph.Compile_Graph`. Tests in `BF_GPU/tests_preview.odin` (viewport provider lifecycle/limit/state, invalid preview actor requests, UI external texture map) and `Extensions/BF_Editor_Anim/tests_preview.odin` (stable clip ids, case-insensitive resolver, skeleton metadata round-trip); preview shaders compile with `glslangValidator`. GPU graph/pose evaluation and the compiled-graph runtime service remain A2/A3.

Node-graph authoring is landed for the dataflow families (Terrain, Terrain Material,
PCG) inside `BF_Editor_Level`, plus the Script authoring surface and runtime. This plan records the shared authoring pattern, the
remaining Script work, and the full design for the execution families: Animation
graph, Pose (Rig) graph, and the character entity contract.

## 1. Current state

### 1.1 Graph kinds

| Kind | Owner | Status |
| --- | --- | --- |
| `Terrain` | `Extensions/BF_Editor_Level/Graph.odin` | Landed: scalar heightfield output, pure deterministic evaluator (depth cap 64), cycle-rejecting connection policy, `.bgraph` save/load, `.Center` panel (`default_on = true`), tests in `tests_graph.odin` |
| `Terrain Material` | `Extensions/BF_Editor_Level/Material_Graph.odin`, `Material_Lowering.odin`, `Shared/Shader_Graph/` | Landed: catalog with channel-splitting pins, graph metadata (`atlas`, `virtual`), lowers to `shader_graph` IR and emits terrain and depth GLSL applied through the renderer; panel `.Center` (`default_on = false`); tests in `tests_tools.odin` and `tests_components.odin` |
| `PCG` | `Extensions/BF_Editor_Level/PCG*.odin` | Landed: deterministic point kernel, point-set registry, seeded RNG, terrain/splat/spline sampling, filters, scatter, asset selection, generators and preview jobs, commit/undo/overrides, bake; `.bgraph` under `assets/graphs/pcg/`; owned by `Plans/pcg-plan.md` |
| `Script` | `Extensions/BF_Editor_Level/Script_Graph.odin`, `Modules/BF_Graph/`, `Modules/BF_ECS/Script.odin` | Landed (authoring + runtime + ECS): `Script` execution kind, blueprint-derived catalog plus v1 host effects, kind-filtered palette, `.bgraph` save/load under `assets/graphs/script/`, `.Center` panel (`default_on = false`), tests in `tests_script.odin`. Runtime VM in `BF_Graph` (GUI-free document/parser, explicit catalog registration, entries/variables/node state/guards/result+trace, `Runtime_Run_Auto`) with tests in `tests_runtime.odin`. Host API v1 (`Host_Interface`) and the `script` component + `ECS.Script` system in `BF_ECS` (stable entity order, activation/deactivation, revision reload, transform/spawn/destroy/log/material-param host effects) with tests in `BF_ECS/tests_script.odin` |
| `Animation` | `BF_Graph` compiler + `Extensions/BF_Editor_Anim/Animation_Graph.odin`; `BF_GPU` runtime | A1a landed: shared catalog, versioned `.bgraph` compiler/validator, Animation Graph `.Center` panel and `assets/graphs/animation/` save/load; tests in `tests_animation_compile.odin` and `tests_anim_graph.odin`. A1b landed: preview actor/viewport providers, external UI GPU textures, embedded previews and the Animation Player `.Center` panel; tests in `BF_GPU/tests_preview.odin` and `BF_Editor_Anim/tests_preview.odin`. Compiled-graph GPU evaluation and runtime service remain A2 |
| `Rig` (pose graph) | `BF_Graph` compiler + `Extensions/BF_Editor_Anim/Animation_Graph.odin`; GPU runtime A3 | A1a landed: Rig catalog, standalone compiler/validator, Rig Graph `.Center` panel, `assets/graphs/rig/` save/load and Pose Graph subprogram embedding. A1b landed: embedded preview viewport, skeleton metadata editing and asset-backed bone/clip validation. GPU pose runtime remains A3 |

Dataflow graphs never run at runtime. Animation runtime lives in `BF_GPU`:
`Gpu_Skin.odin`, `Gpu_Anim.odin`, `Skin_Loader.odin`, `Vk_Skin.odin`,
`Passes/Animation/{SkinPalette,AnimBlend,AnimState}.comp` and
`Shaders/Includes/Common/Animation.glsl`; editor tools are described in
`Plans/editorplan.md` section 8, and physics pose/ragdoll bridge in
`Plans/box3d-physics-architecture-outline.md` section 11.

### 1.2 Animation runtime today (v0 limits)

- `Skin_Playback` holds up to 4 clip slots, 8 curves, the authored blend program
  and state-machine selection per entity.
- `AnimBlend.comp` resolves direct playback, 1D and 2D blends into four palette
  slots. `AnimState.comp` resolves a state machine with up to 4 states, 8
  parameter transitions (`greater`/`less` only), 16 pose nodes, 4 children per
  node, two scalar parameters (`input0`, `input1`), and node kinds clip, blend 1D,
  blend 2D and layer. Transitions have a crossfade duration.
- `SkinPalette.comp` samples the resolved clips, blends local TRS, composes the
  hierarchy and writes the 4-weight skin palette consumed by `Traditional.vert`.
  It re-samples and re-walks ancestors per joint, so it is O(joints x depth).
- `Socket.odin` keeps a CPU mirror of direct, 1D/2D and state-machine evaluation
  so named sockets resolve without GPU readback. Any new graph/pose evaluator
  must either update this mirror or replace it with a GPU pose readout.
- `BF_GPU/Animation_Service.odin` registers `Core.ANIMATION_SERVICE_NAME` and
  implements direct play, blend, seek, pause, speed and hidden bones.
  `set_graph`, `set_param`, `get_param`, `set_pose`, `clear_pose`, `bone_world`
  and `bone_local` exist in `Core/animation_service.odin` but the provider leaves
  them nil. A1b now provides `BF_GPU.PreviewActors` and `BF_GPU.PreviewViewports`:
  preview actors share the direct clip/animation-service path and evaluate a
  CPU pose palette, while preview viewports own offscreen targets that editor
  panels embed through external UI texture ids. They do not evaluate compiled
  graphs yet (A2/A3).
- Known gaps from the editor audit: blend-sample clips are not all marked
  `needed`, clip identity is the sorted clip index, clip quantization is not
  wired to the `.bANIM` writer, state-machine graphs append per call, no per-node
  loop/play-once, no root motion, events or morphs, and `Gpu_Anim_Graph` is a
  fixed program, not an authoring contract.
- Blocking implementation gaps for the animation work:
  - `Animation_Service`: graph/parameter/pose/bone/root-motion methods are absent
    from the provider (`set_graph`, `set_param`, `get_param`, `set_pose`,
    `clear_pose`, `bone_world`, `bone_local` are nil); the Core ABI only supports
    f32 parameters today.
  - Preview providers are landed (A1b) for editor previews; the preview actor
    path evaluates poses on the CPU rather than through the GPU graph evaluator.
  - UI external GPU-texture bindings and preview-viewport widgets are landed
    (A1b); UI textures remain CPU-uploaded for ordinary UI assets.
  - `Socket.odin` CPU mirror covers only direct, 1D/2D and state evaluation; there
    is no graph/pose-node parity or compact GPU-to-CPU pose ring.
  - `.bANIM` cook has no root-motion track/flags, event/notify channel, curve /
    attribute tracks, sync-group metadata or morph deltas, and quantization is
    not wired.
  - `Character_Runtime_State` is not exposed as component fields; gameplay and
    the CCDemo WIP derive animation parameters from transform deltas.
  - `Gpu_Anim_Graph` is a fixed v0 backend (4 states, 8 transitions, 16 nodes,
    2 parameters) and must not cap authored graphs.
- A1a/A1b now have the `BF_Editor_Anim` editor extension (Animation Graph, Rig Graph and Animation Player panels with embedded previews), the `BF_Graph` Animation/Rig catalogs + compiler, and the `BF_GPU` preview actor/viewport providers. There is still no compiled-graph GPU runtime (A2/A3) or standalone `BF_Anim` runtime module.

### 1.3 Character entity today (CCDemo/CH36 WIP)

- `Core/Schema/system_schema.odin` defines archetype `human-character` with
  `transform`, `render_model`, `character_mover`, `character_move_intent`,
  `spring_arm`, two camera components and systems `character_movement`,
  `camera_rig`, `ai_wander`.
- `BF_ECS/Character.odin` drives a kinematic capsule through
  `engine_physics_move_and_slide`, turns the entity toward movement and records
  `Character_Runtime_State{grounded, ragdoll, ground_normal, velocity}` in
  `world.character_states`. Those values are not exposed as component fields or
  animation inputs.
- `Project/demo_animation.odin` is the animation WIP: it scans every
  `human-character`, derives speed from transform deltas, and calls
  `engine_anim_play_clip` / `engine_anim_blend_clips` with the Ch36 `Idle` and
  `Run` clips. It is a project-side stopgap, not an animation component.
- `Project/demo_characters.odin` handles possession and camera-relative movement
  intent. The skinned mesh rides in `render_model` (`Ch36_nonPBR_m0.bmodel`).
- Skeleton and clip assets cook and load (`.bSK`, `.bANIM`, `.bSKM`); the asset
  browser recognizes `.bsk`, `.banim` and `.bgraph`.

### 1.4 Authoring pattern

New families follow what the existing panels do:

- CalcUI NodeGraph is vendored once at `Modules/BF_UI/CalcUI/src/GUI/NodeGraph` and
  imported directly by extensions. There is no node-graph facade and no copy.
- The shared GUI is reached through `BF_UI.Service.get_gui` (service v6). No
  `gui_context` accessor or facade version bump is needed.
- Each family registers a CalcUI `Graph_Kind_Desc`, type catalog,
  `Graph_Register_Type_Components` splits and connection policy when its panel is
  built, so a loaded `.bgraph` needs only entities.
- Each graph is a `.Center` editor tool tab registered through
  `Editor_Extension_Point` (v21; `add_tool`, opened with `set_tool_visible`).
  Existing graph tools live in `BF_Editor_Level`. Animation and Rig graph tabs
  belong in the planned editor-only `BF_Editor_Anim` extension; `.Center` hosts
  2D graphs with their own embedded 3D preview viewports (section 3.8), while
  map-bound 3D panels use side/bottom/float docks and the shared Viewport.
- `.bgraph` is the CalcUI text format (`version=1`, `kind="..."`); files live under
  `assets/graphs/<domain>/`. The editor writes them with the CalcUI serializer;
  there is no binary format.
- The material path shares `Shared/Shader_Graph` (typed IR plus GLSL emitter and
  importer). There is no material `.bmat` compile step; BMAT remains the separate
  hand-authored override asset.

## 2. Rules that carry forward

1. Execution is declared, not inferred. Only execution kinds carry exec pins or
   instances; dataflow kinds reject exec types and cycles on connect and load.
2. Dataflow is pure: no service calls, time or hidden randomness during evaluation
   (explicit seeded inputs only). Side effects happen in explicit apply or compile
   steps.
3. Node type names are the serialization identity. A rename uses a catalog alias
   table; `Graph_Value` additions bump the format version.
4. Determinism and budgets are mandatory: stable topological order, seeded RNG keyed
   by graph/node/sample identity, step and visit budgets reported as diagnostics.
5. Parse once per revision or file mtime; never per frame. Programmatic graph edits
   go through the API so undo and revision tracking stay correct.
6. Effects go through service ABIs; graph runtimes never import BF_UI or CalcUI.
   `proc "c"` callbacks set `context = runtime.default_context()`.
7. Code that runs in game builds must live in a runtime module, not an editor
   extension. Dataflow graphs stay editor-only; the Script VM needs a new runtime
   module (working name `BF_Graph`). Animation runtime stays in `BF_GPU` or moves
   to a dedicated `BF_Anim` runtime module if it outgrows it; `BF_Editor_Anim` is
   editor-only and talks to Core services.
8. Unknown node types survive load with a placeholder and a diagnostic.
9. CalcUI stays one source tree; every consumer rebuilds against the same layout.
10. Runtime animation evaluation is fully GPU. No per-bone CPU work and no pose
    readback on the game frame path. CPU pose evaluation is editor-only (preview,
    overlays, queries) or limited to precomputed query results uploaded for the
    GPU pass.

## 3. Animation graph and pose graph design

### 3.1 Two graph kinds, one pipeline

- **`Animation` graph**: the per-entity animation pipeline. Owns entry/root pose,
  state machines, clip and pose evaluators, blending and parameter reads. It can
  contain a `Pose Graph` node that invokes a Rig graph inline at that point in the
  pose flow.
- **`Rig` graph (pose graph)**: procedural pose operations on a skeleton, in the
  Control Rig style. A Rig graph has `Pose Input` and `Pose Output` pins plus
  parameter inputs. It can be authored and previewed standalone and is invoked by
  `Pose Graph` nodes in Animation graphs. One graph kind, one compiler, no
  duplicate node semantics.
- **Order** per entity: gameplay/movement -> parameter snapshot -> Animation graph
  (state machine, pose nodes, inline `Pose Graph` nodes) -> optional physics/ragdoll
  pose blend -> skin palette -> vertex shader. Graph wires define ordering; no
  global pass order hidden in code.
- **GPU-only runtime contract**: the compiler emits only nodes with a GPU
  lowering. Nodes that need dynamic CPU-side work (dynamic collision-aware FBIK,
  arbitrary branching logic) are marked `cpu_preview_only`: the editor may evaluate
  them for preview, and a runtime graph containing one fails compile with a
  node-anchored diagnostic. Scene queries (ground trace, line/sphere trace, spline
  sample) are collected on the CPU into an uploaded per-frame query ring, not
  executed by stalling the GPU.
- **v0 compatibility**: `Gpu_Anim_Graph`, `AnimBlend.comp` and `AnimState.comp`
  stay as the direct-playback/fast path until the pose pipeline replaces them.
  The authored graph compiles to a separate versioned GPU program with expandable
  tables; do not cap authored graphs at the v0 4-state/16-node/two-parameter
  limits.

### 3.2 Pose representation and GPU passes

Add a GPU pose buffer between sampling and skinning so pose operations live on
real bone transforms, not only clip-slot weights:

- **Pose layout**: per entity and skeleton, local TRS per joint plus morph
  weights and curve/attribute channels. All three channels share the same blend
  weights and bone masks. Buffers: `Pose_Local` (current local pose), `Pose_Model`
  (model-space transforms for IK, sockets and palette), `Pose_Previous`
  (spring/inertia/lag), a morph/curve channel range and a scratch range for pose
  graph intermediates. Batched by skeleton/instance range; no per-entity
  allocations.
- **Passes**:
  1. `AnimGraph.comp`: advances GPU state-machine state (persisted per slot or
     per entity), evaluates clip and pose nodes, and writes `Pose_Local`. Clip
     sampling and TRS blending happen here; nodes read/write pose ranges.
  2. `PoseGraph.comp`: executes the compiled rig command list (batched per node
     stage across instances, not per chain or entity). Each node has fixed local
     parameters plus side-table references for chains, masks, curves and weights.
  3. `PhysicsPose` bridge (see box3d plan section 11): expands uploaded body TRS
     through the bind-pose map and blends per-bone weights into the pose.
  4. `SkinPalette.comp`: composes `Pose_Model` from `Pose_Local`, applies inverse
     bind and writes the skin palette. Sampling moves out of this pass, removing
     the O(joints x depth) resampling work.
- **Blending semantics**: TRS blend uses shortest-arc nlerp/slerp for rotations,
  component lerp for translation/scale; additive applies delta TRS/rotation on top
  of a pose in local or component space; layered blend applies an override pose
  weighted by a bone mask. All blends accept weight inputs and deterministic
  normalization.
- **Parameters and state**: a compiled parameter table maps names to typed slots
  (`bool`, `f32`, `i32`/enum, `vec2`, `vec3`). State machines keep their runtime
  cursor on the GPU (current, previous, transition start, duration, state time),
  with transition conditions evaluated on the GPU. Gameplay reads/writes parameter
  values through the animation service and the character animation component.
- **Budgets and LOD**: cap joints per skeleton, pose nodes, state machines,
  active chains and per-frame query ring entries; report overflow once. Pose LOD
  (reduced update rate or skipped offscreen evaluation) is a later optimization;
  it must never fall back to CPU pose evaluation.
- **Bone/socket queries**: game code and sockets must not cause a per-frame GPU
  stall. Prefer the CPU mirror path already used by `Socket.odin`, updated to
  mirror the new graph output; a dedicated GPU->CPU pose ring is an option for
  editor-only overlays. Never read back the full skeleton per entity per frame.

### 3.3 Animation graph nodes

Catalog grouped by role; all are dataflow pose/value nodes unless marked.

- **Entry and output**: `Anim Output` (final pose, root motion delta, events),
  `State Machine`, `Pose Graph` (references a Rig graph asset, pose input/output
  plus parameter pins), `Clip Player` / `Clip Evaluator`, `Pose Evaluator`
  (`.bpose` or baked one-frame clip), `Reference Pose`, `Root Motion` output pin
  and extraction/scale nodes (section 3.7).
- **Sources and caching**: `Clip` (loop/once, speed, start phase, mirror),
  `Pose` (`.bpose`), `Save Cached Pose` / `Use Cached Pose` for shared
  sub-pose evaluation, `Animation Event` / notify track output, `Get Curve` /
  `Get Attribute` channels (section 3.11), `Get/Set Morph Weight` channels
  (section 3.12).
- **Blending**:
  - `Blend 1D`: value-driven thresholds (sorted blend space), optional phase/sync
    lock and per-sample rate.
  - `Blend 2D`: inverse-distance or triangulated blend space with up to four
    sampled clips.
  - `Blend Bool`: selects True Pose or False Pose by a bool parameter with a
    blend time; the common state-independent switch.
  - `Blend Enum` / `Switch Pose`: selects from a discrete parameter (deferred
    after Bool/1D/2D if the catalog stays small).
  - `Layered Blend`: base pose, override pose, bone mask and weight; used for
    upper-body layers, aim layers and additive overlays.
  - `Additive Blend`: base pose plus delta pose with alpha and bone mask.
  - `Mirror Pose`: bone-axis mirroring for symmetric locomotion.
  - `Pose Blend` (explicit weight input): generic two-pose blend for math graphs.
- **State machine**:
  - states, default/entry state, per-state root pose node and speed;
  - transitions with conditions on bool, float comparisons (`greater`, `less`,
    range), enum values and triggers, plus crossfade duration, interruption policy
    and any-state transitions;
  - state time, normalized time, remaining time and transition progress outputs;
  - state events/notifies and transition events.
- **Time, sync and curves**: `Sync Group` / `Sync Phase` (match normalized phase
  across clips and blend-space samples; section 3.10), `Rate Scale`, `Clip Loop`
  override, `Get Curve` / `Get Attribute` (clip curve or generic attribute
  channel; section 3.11), procedural curve source (sin/noise/spring), `Time`,
  `Delta Time`.
- **Events and notifies**: `Anim Event` / `Anim Notify` tracks emitted by clips,
  states, transitions and montages; event payloads are typed and include
  footstep, attack window, item socket and gameplay hooks (section 3.9).
- **Morph targets**: `Get Morph Weight`, `Set Morph Weight` and `Morph Pose`
  nodes blend and layer facial/expressive weights in the shared pose channel
  (section 3.12).
- **Parameters and math**: `Get Param` for bool/int/enum/float/vec2/vec3,
  shared constants, math, logic, clamp, lerp, select, vector, quaternion and
  angle helpers.
- **Montages / slots (gameplay overrides)**: a `Slot` node in the base graph
  that a one-shot montage (attack, hit reaction, interaction) can override for a
  bone mask, with blend-in/out time and an end event. This is the clean way to
  play one-off actions without duplicating the state machine.

### 3.4 Pose graph (Rig) nodes

All nodes operate on a pose and optional parameter/query inputs. Groups:

- **Pose I/O and transforms**: `Pose Input`, `Pose Output`, `Bone Pose Get`,
  `Bone Pose Set`, `Transform Bone` (local/parent/component space set or offset),
  `Rotate Bone`, `Translate Bone`, `Scale Bone`, `Copy Bone`, `Parent Constraint`,
  `Bone Mask`, `Pose Blend`, `Pose Space Convert`, `Make/Break Transform`.
- **IK**:
  - `Two Bone IK`: root/mid/end bones, target transform, pole vector, weight,
    stretch, joint limits.
  - `FABRIK`: chain of N bones, fixed iteration cap, optional tip rotation.
  - `CCD`: chain solver with fixed iteration cap and convergence threshold.
  - `Full Body IK (FBIK)`: curated GPU solver with pins, preferred angles,
    joint limits and fixed iterations; collision-aware/full dynamic variant is
    `cpu_preview_only` and uses precomputed query results if a curated node is
    later promoted to GPU.
  - `Foot IK`: two-bone leg plus foot orientation, ground height/normal from a
    CPU ground query, pelvis drop/offset, hip rotation and lock weight.
  - `Hand IK`: two-bone/FABRIK preset for interaction targets, wrist rotation
    and optional elbow pole.
  - `Spline IK`: chain along a spline/curve with roll and twist controls.
  - `Aim IK` / `Twist Distribution`: distribute twist along a bone chain to
    avoid candy-wrapper deformation.
- **Aim and look-at**:
  - `Look At`: single-bone aim toward a target point/transform with cone clamp,
    weight and damping.
  - `Multi Bone Look At`: distributed aim across eyes/head/neck/spine with
    per-bone weights, angle limits and update rate (used by the character
    animation component for aim/look-at).
  - `Aim Offset`: additive aim from pitch/yaw parameters, composable before or
    after Look At.
- **Secondary motion and physics**:
  - `Spring` / `Spring Bone`: fixed-step/substepped spring chain for hair, cloth
    bones and tails; uses `Pose_Previous`.
  - `Inertia` / `Lag` / `Jiggle`: lower-cost procedural secondary motion.
  - `Wind` and `Noise Offset`: deterministic external offsets.
  - `Physics Pose` / `Ragdoll`: reads the box3d body transforms and bone map
    (see box3d plan section 11); outputs a pose and blend weights.
  - `Spline Follow` / `Curve Follow`: place bones along authored curves.
- **Queries and inputs**:
  - `Line Trace`, `Sphere Trace` / `Shape Trace`, `Ground Query`, `Spline
    Sample`, `Socket Transform`, `Bone Transform`, `Anim Param`, `Curve Sample`.
  - Query nodes read the uploaded `Rig_Query_Results` ring; they never stall for
    a GPU query. Missing query data is a deterministic fallback (no adjustment)
    and a diagnostic.
- **Limits and utility**: `Joint Limit` (cone/swing-twist), `Bone Length`,
  `Limits`, `Mirror Pose`, math/vector/quaternion nodes, `Set Curve` /
  `Set Attribute`, `Set Morph Weight`, `Debug Draw` (editor overlay only).

### 3.5 Compilation, validation and editor

- `.bgraph` headers use `kind="Animation"` and `kind="Rig"`. Clip references are
  clip names or stable clip ids resolved for the bound skeleton, never sorted
  clip indices. Graph metadata records the skeleton id when bound.
- Compile both families to one versioned runtime program:
  - header with program version, kind, skeleton binding and limits;
  - node table (node type id, parameter slots, input/output wiring, weights),
    state/transition tables, parameter name table, clip name/id table, event /
    notify table, sync-group table;
  - side tables for IK chains, bone masks, pose ranges, curves, attributes,
    morph names, root-motion flags, query bindings and cached-pose slots;
  - `Pose Graph` nodes embed or reference compiled Rig subprograms with pose
    input/output and parameter bindings; shared Rig graphs compile once and are
    referenced by asset id/name.
- Compile is cached per document revision; never compile per frame.
- Validation reports node-anchored diagnostics: unreachable states, missing
  default state, duplicate or invalid transitions, unresolved clips or skeleton,
  missing bone names, invalid chains, parameter/curve/attribute/morph/sync-group
  name or type mismatches, invalid event/notify times, duplicate sync-group
  leaders, data cycles, unsupported nodes, `cpu_preview_only` nodes on a runtime
  graph, and budget overruns. Invalid graphs are not applied.
- Editor tools live in `BF_Editor_Anim` (editorplan A5/A6): `Animation` and
  `Rig` panels in `.Center` tabs using the shared CalcUI stack, embedded preview
  viewports (section 3.8), live parameter preview, bone/IK target gizmos,
  chain/limit overlays, solver error and iteration readouts, and an explicit
  badge for nodes missing a GPU lowering.

### 3.6 Runtime service and ownership

- Complete the `Animation_Service_ABI` provider in `BF_GPU` (or a new `BF_Anim`
  module if it outgrows the renderer):
  - `set_graph(entity, asset)`, typed parameter `set_param` / `get_param`
    (append-only ABI extension beyond the current f32-only calls), pose
    `set_pose` / `clear_pose`, `bone_world` / `bone_local`, and a compact
    root-motion delta query/consume path (section 3.7), plus the existing direct
    play/blend/time/pause/speed/hidden-bone calls;
  - compile/cache loaded `.bgraph` programs and resolve clip names against the
    entity's skinned model;
  - pool/replace graphs per entity instead of appending every call; clear state
    when an entity is destroyed or its render slot is reused.
- Implement the `BF_GPU.PreviewActors` provider and the
  `Preview_Viewport_Service_ABI` provider so the editor previews and map entities
  share one animation path; add the external GPU-texture UI binding required by
  embedded preview viewports (section 3.8).
- Resolve socket/bone queries explicitly: the target is a compact GPU->CPU pose
  ring carrying only queried bones for entities with sockets or active queries
  (bounded and latency-documented), replacing the separate `Socket.odin` CPU
  evaluator. Until the ring lands, keep the CPU mirror in exact parity with
  direct/1D/2D/state evaluation and add graph/pose parity tests where feasible;
  never create a third semantic path.
- Add animation event polling and root-motion consume calls to the service ABI
  (sections 3.7, 3.9) and expose typed parameter setters (bool/int/enum/vector)
  in an append-only ABI extension.

### 3.7 Root motion

Root motion is a first-class animation output, not a side effect of the mesh
transform.

- **Source and cook**: `.bANIM` carries a root-motion track (or root-bone flag and
  root bone reference) and clip metadata (`root_bone`, enable/force-root-lock,
  loop delta, root-motion scale). Cook computes per-frame root deltas from the
  authored root bone track; quantization/compression keeps translational and
  rotational deltas exact enough to integrate without drift. `.bpose` and
  montages can declare root motion the same way.
- **Graph evaluation**: the Animation graph exposes a `Root Motion` output
  (translation delta + yaw/quaternion rotation delta, per frame or normalized
  over the clip) and nodes `Extract Root Motion` (from a clip/pose or the final
  pose root bone), `Scale Root Motion` and `Apply Root Motion`. A clip player can
  disable or force root lock per node. The pose graph may read the current root
  delta but never writes body movement.
- **GPU boundary**: root delta is computed on the GPU from the evaluated pose /
  root track into a tiny per-entity root-motion record (translation, rotation,
  flags). Only this compact record crosses to the CPU through a small ring or
  host-visible staging buffer for the movement step; never read back the full
  skeleton. Loop wrap and blend transitions use the same delta path so repeated
  loops do not accumulate error.
- **Movement ownership**: the animation component writes the graph output delta
  to the `character_mover` / movement system (or entity transform for non-character
  actors). The movement system is the only owner that applies it, including
  capsule sweep/collision, slope reset and yaw turn. A component setting selects
  `None`, `From Clip`, `From Graph` or `From Montage`; clips are root-locked when
  movement drives the capsule so motion is never applied twice. Root motion in a
  montage/slot composes with base graph root motion according to an explicit rule
  (montage wins while active).
- **Working without a character**: actors without `character_mover` apply the
  same root delta to their transform through a small root-motion applier; the
  preview viewports show the trajectory and can toggle in-place vs applied root
  motion.

### 3.8 Preview viewports

The Animation Graph panel and the Animation Player panel each need their own
embedded 3D preview, independent of the map Viewport and of each other.

- **Renderer preview viewport service**: add an append-only Core service
  `Preview_Viewport_Service_ABI` (with a `BF_GPU` provider) alongside
  `Preview_Actor_Service_ABI`. One viewport owns an offscreen color/depth target,
  its own camera (orbit/pan/zoom/focus), a preview scene/list of actors, a clear
  color/environment and a UI texture handle. The provider renders through the
  same extraction, material, GPU skinning/palette and overlay passes as the main
  scene, into that offscreen target; it does not read MapDB state. A bounded
  number of preview viewports (default 2: graph panel and player panel; max 4)
  are rendered only while visible, with a clamped resolution and their own frame
  budget.
- **Animation Graph panel**: graph canvas plus an embedded preview viewport in a
  resizable split (`.Center` tab can host both). Selecting a node or state
  previews that pose in the viewport; changing graph parameters updates live;
  debug overlays draw bones, IK targets/poles, chain highlights, limits, solver
  error, root-motion trajectory and selected sockets.
- **Animation Player panel**: clip/pose timeline and list plus its own embedded
  preview viewport for scrub, pause, step, loop/once, speed, root-motion in-place
  toggle, `.bpose` save/load and blend preview. It uses the same preview actor
  and animation service as the graph panel but owns independent time/camera/
  playback state.
- **UI integration and external GPU textures**: `UI_Render.odin` currently
  creates UI textures from CPU pixel uploads only. Add an append-only UI/renderer
  service binding that registers an existing GPU image/view (the preview target)
  as a UI texture handle (for example `texture_bind_external` / a
  preview-viewport widget). The renderer owns the image view, sampler and
  descriptor set; the panel embeds the handle with `make_texture_rect` or a
  canvas texture. Resizing recreates the target and returns a new/refreshed
  handle; a hidden panel stops rendering and its handle is parked. There is no
  per-frame CPU copy or readback. Pointer/wheel events over the embedded pane
  drive that viewport's camera; overlay/gizmo input is gated to the active
  preview pane.
- **Lifecycle and safety**: preview actors and viewports are renderer-owned,
  never MapDB entities, never saved and never in undo. Destroying a panel or
  hiding it releases/parks the target; switching assets swaps the preview actor
  without touching the map. Bone/socket queries in previews use the same
  animation service and pose ring/mirror as ingame entities.

### 3.9 Animation events, notifies and montage slots

Events connect the animation graph to gameplay without letting the graph mutate
world state directly.

- **Cook data**: `.bANIM` (and `.bpose`/montage assets) carry an event/notify track:
  time, stable event name/id, typed payload (float, int, bool, string, vector,
  asset ref), and notify vs window (begin/end) kind. Loop/once behaviour is
  explicit so a loop wrap does not re-fire unintended events. Events are cooked
  with the clip, not authored only in the graph.
- **Graph emission**: events can originate from clip sample/notify tracks, state
  entry/exit, transitions, `Anim Notify` nodes and montage slots. Graph-emitted
  events use the same compiled event table and payload types as clip events.
  Queued events cross the GPU boundary through a compact event ring (entity,
  event id, time, payload) read once per frame; there is no per-event GPU sync.
  Dispatch order is deterministic by frame, entity and event time; duplicate
  events during crossfades or loop wraps are suppressed by explicit rules.
- **Gameplay contract**: the animation component/service polls or subscribes to
  events and forwards them through ECS/Core event hooks. Typical uses are
  footstep (surface/asset), attack windows (begin/end for hit detection),
  item socket attach/detach or spawn, interaction and audio hooks. The graph
  never calls gameplay services itself.
- **Montages / slots**: an `Animation Montage` asset references one or more
  clips, a target `Slot` node, blend-in/blend-out times, bone mask, loop/once,
  interrupt/cancel policy, root-motion rule and event track. The `Slot` node in
  the base graph selects between the base pose and the active montage pose.
  One-shot actions (attack, hit reaction, interaction, emote) run through
  montages without duplicating state-machine logic. Montage commands and end
  events are exposed on `Animation_Service_ABI` (append-only).
- **Validation/tests**: missing event ids, invalid times, unknown payload types,
  slots not present in a graph, and montage/clip skeleton mismatches are
  diagnostics. Tests check deterministic event order, loop-wrap suppression,
  begin/end windows, montage blend-in/out and slot cancellation.

### 3.10 Sync groups and phase sync

Locomotion clips of different lengths must advance in lockstep to avoid foot
sliding and popping through blends and transitions.

- **Cook metadata**: clips contribute normalized phase `[0,1)` and optional
  sync markers/foot plant points. Graph compile builds a sync-group table with
  one leader and follower nodes; the leader supplies phase and followers sample
  at that phase. Clips without markers fall back to normalized duration with a
  diagnostic.
- **Graph behaviour**: `Sync Group` assigns nodes to a group (leader/follower,
  optional mirror/phase offset); `Blend 1D` / `Blend 2D` samples evaluate every
  member at the shared phase instead of independent clip times; state
  transitions can preserve the current phase across clips of the same group;
  `Rate Scale` drives leader phase from speed and the group follows. Events and
  root motion still resolve from the actual sampled clip time.
- **Phase API and tooling**: `Get Sync Phase`, `Set Sync Phase` and `Sync Phase
  Offset` nodes expose/override phase for pose logic (for example foot IK or
  action sync). Validation rejects a group with zero or multiple leaders, a
  leader that is not clip-backed, or cyclic groups. Preview viewports show phase
  and foot-plant markers; tests assert phase equality across members and no
  drifting loop length.

### 3.11 Curves and attributes

Curves and attributes are animation data that pose nodes and gameplay can read
without a second clip sampling path.

- **Cook data**: `.bANIM` and `.bpose` can carry named curves (float channels) and
  named attributes (typed scalar/bool/int/string values), with keys/ranges or
  per-frame samples. Cook preserves names, types, key precision and curve
  quantization. The compiled graph embeds curve/attribute name tables so
  runtime lookup is an index, not a string lookup.
- **Runtime channels**: curve and attribute values live in the pose record
  alongside bone transforms and morph weights, so blends/layers propagate them
  by the same weights and masks. `Get Curve` / `Get Attribute` read clip or pose
  channels; `Set Curve` / `Set Attribute` in a pose graph writes the output
  channel; `Curve Sample` / procedural curve sources (sin/noise/spring) generate
  deterministic procedural channels. Missing names are a compile diagnostic or
  a declared default.
- **Consumers**: curves may drive pose graph operations (IK weights, spring
  stiffness, look-at damping, foot-plant phase), physics pose weights and
  gameplay via the animation component/service. Attributes are also exposed to
  gameplay state queries and replicated where needed (section 3.13).
- **Tests**: blend weights on curves, procedural curve determinism, curve and
  attribute name resolution, missing-curve diagnostics and cook round-trip.

### 3.12 Morph targets

- **Cook data**: `.bSKM`/`.bmesh` carry morph target deltas (position, normal,
  tangent; sparse indices) and names, as planned in editorplan A7. `.bpose`
  stores morph weights with the joint pose.
- **Pose channel**: morph weights live in the same per-entity pose buffer as
  bone local TRS, with the same blend/layer/bone-mask propagation. `Get Morph
  Weight`, `Set Morph Weight`, `Add Morph Weight` and morph-aware pose layers
  read/write that channel; animation graph blends/layers update weights using
  node weights and masks.
- **Render path**: the renderer applies morph deltas before skinning (compute
  pass into the pose or vertex stage before joint blend), matching the
  `Morph` model flag; models without morphs skip the work. Morph targets never
  introduce a separate runtime sampling/animation path.
- **Budget/tests**: cap active morph channels per model; morph names, weight
  blending, pose round-trip and morph+skinning order are tested; missing names
  are diagnostics.

### 3.13 Animation replication

Animation state is replicated compactly through `BF_REP`; full poses, bone
palettes and clip samples never travel on the network.

- **Replicated state**: entity/character id, graph asset id/version, parameter
  snapshot (typed, dirty-tracked), state-machine authoritative state (current,
  previous, transition start/duration or equivalent), active montage commands
  and root motion mode. Clip data and graph programs are assets on both sides.
- **Events and montage commands**: events and montage start/stop/trigger commands
  are reliable ordered messages with sequence numbers; snapshot/late-join data
  includes the minimal state needed for a client to start the same graph state.
  Server-authoritative animation with client prediction is the target; local
  player root motion predicts with movement and reconciles against server
  state.
- **Determinism boundary**: clients advance deterministic GPU graphs from
  replicated parameters/state. Divergence is corrected by an authoritative state
  snapshot, not by streaming poses. The animation component exposes
  snapshot/apply helpers and documents which fields are replicated; gameplay
  events are not silently dropped when a montage is interrupted.
- **Scope**: exact bandwidth budgets and prediction policy are finalized with
  `Plans/box3d-physics-architecture-outline.md` section 12.13; the plan must not
  stream full skeleton or palette data.

### 3.14 Retargeting, compression and crowd LOD (deferred design notes)

These are not designed yet and do not block the first character entity, but the
asset/graph/component contracts must leave hooks for them:

- **Retargeting**: moving a graph/clip between skeletons requires a skeleton
  mapping asset (joint name/alias mapping, proportion/scale handling, root
  motion scale and foot/hand offset correction). Do not hardcode joint names in
  graph nodes; keep names/aliases in `.bSK`, clip metadata and skeleton binding
  on graph assets. Retargeting itself lands after the core pipeline.
- **Animation compression**: `.bANIM` currently writes dense f32 TRS and
  `Tools/asset_cook/anim_quantize.odin` is not wired into the writer. Wire
  quantization (rotation/translation/scale tolerances) in the cook pipeline
  while keeping root motion, events, curves, attributes and loop-wrap data exact
  enough; add a round-trip drift test. Quantization must not change graph
  semantics.
- **Crowd LOD and update rates**: the animation component/update loop needs
  distance/visibility LOD: reduced update rate, skipped offscreen evaluation,
  reduced pose-graph node set and clamped skinned-instance/palette budgets. LOD
  stays GPU-side and deterministic at the update boundary; never fall back to
  CPU evaluation. Add `lod_bias`/`update_rate` fields to the animation component
  when the character entity lands.

## 4. Character entity

### 4.1 Goal

A first-class character entity is the default way to build anything that moves
and animates. An entity carries a skeleton, a skeletal mesh, movement, and an
animation component whose graph is dropped in from an asset. Gameplay and
editor tooling talk to standard components and standard parameter names instead
of bespoke project-side scanning.

### 4.2 Components

- **Skeleton / skeletal data**: `.bSK` skeleton asset (joints, parents, rest
  pose, inverse bind, optional sockets). A skeleton is shareable across meshes
  and characters. Socket and pose edits never change `skeleton_id`.
- **`skeletal_mesh` component**: model/skinned mesh asset (`.bmodel` with
  `.bSKM`), skeleton reference (derived from the model when omitted), material
  override, hidden-bone list, bounds/visibility and LOD controls. The renderer
  extraction maps it to the skin model and palette path. Static characters can
  still use `render_model`; the character preset uses `skeletal_mesh`.
- **Movement and `character_state`**: existing `character_mover` +
  `character_move_intent`. Add a transient/read-only `character_state` component
  schema published every movement tick by `BF_ECS/Character.odin` (replacing the
  private `world.character_states`-only path): `grounded: bool`, `velocity: vec3`,
  `planar_speed: f32`, `vertical_speed: f32`, `ground_normal: vec3`,
  `slope_rad: f32`, `turn_rate: f32`, `air_time: f32`, `ragdoll: bool` (and
  `floor_distance: f32` if the ground query supplies it). It is runtime state,
  not authored level data; gameplay, camera and the animation component read it
  instead of deriving speed from transform deltas.
- **`animation` component**:
  - graph asset path (`.bgraph`, `Animation` kind) plus an optional mode
    (`Graph`, `Clip`, `Blend`) for simple actors;
  - skeleton/mesh binding resolved from the entity's `skeletal_mesh`;
  - standard parameter bindings filled automatically from `character_state` and
    intent: `speed`, `speed_ratio`, `velocity`, `grounded`, `ground_normal`,
    `vertical_speed`, `move_dir_local`, `look_yaw`, `look_pitch`, `ragdoll`;
  - custom graph parameters (bool/int/enum/float/vector) editable in the
    inspector and settable from code through the animation service;
  - `auto_play` / activation, graph `lod`/update policy (`lod_bias`,
    `update_rate`; section 3.14), `root_motion_mode` (`None`, `From Clip`,
    `From Graph`, `From Montage`), root-motion scale and event forwarding; the
    component is also the bridge that forwards root deltas to movement
    (section 3.7);
  - event/notify subscription and montage/slot play/stop commands (section 3.9),
    curve/attribute/morph output queries (sections 3.11, 3.12) and the local
    snapshot/apply hooks used by replication (section 3.13);
  - reload on graph file revision, replace graph on asset change.
- **Character preset/archetype**: update `human-character` to `transform` +
  `skeletal_mesh` + `character_mover` + `character_move_intent` + `animation`
  (default `assets/graphs/animation/character_locomotion.bgraph`) with cameras
  as optional components. Spawn helpers and a Character preset in the editor
  create an entity with a compatible skeleton/mesh/graph in one action.

### 4.3 Runtime flow and scheduling

```mermaid
flowchart LR
    A[Input / AI] --> B[character_move_intent]
    B --> C[character_movement]
    C --> D[character_state + transform]
    D --> E[animation component params]
    E --> F[GPU Animation graph + Pose Graph nodes]
    F --> G[Physics/ragdoll pose blend]
    G --> H[SkinPalette -> Traditional.vert]
    F --> I[root motion delta / events]
    I --> C
```

- Order each frame: input/AI intent -> movement -> character state -> animation
  component parameter write -> GPU animation evaluation -> extraction/palette.
  Ticked instances use a stable entity order.
- **Root motion**: Animation graphs can output a root delta (from a
  `Root Motion` extraction node). The animation component feeds the delta to the
  movement component, which owns applying it; disable root-motion extraction on
  the clip or graph when movement drives the capsule, so motion is never applied
  twice. Extraction stays compact (root delta only), never a full pose readback.
- **Events**: clip notify tracks, state/transition events and montage events
  produce ordered events (footstep, attack window, item socket) delivered to
  gameplay through the animation service/ECS; deterministic order by entity and
  time, with loop-wrap and crossfade duplicate suppression (section 3.9).
- **Curves, attributes and morphs**: curve/attribute channels and morph weights
  live in the pose record alongside bone transforms and blend with the same
  weights/masks; gameplay queries them through the animation component/service
  (sections 3.11, 3.12).
- **Sync**: locomotion states/blend spaces assign sync groups and follow the
  leader phase so feet do not slide; phase outputs feed foot IK (section 3.10).
- **Ragdoll / physical animation (shared handoff)**: one compact physics pose set
  per character/entity: `Physics_Body_TRS[]` uploaded from Box3D, a static
  `Physics_Bone_Map` per skeleton (`.bphys`), per-bone `Physics_Bone_Weights[]`
  and a get-up blend. The `Physics Pose` node references this physics-pose-set
  index; the `animation` component owns the index and toggles weights from
  `character_state.ragdoll`. This is the same handoff described in box3d plan
  section 11.2-11.7; there is no separate host pose path or full-skeleton
  readback.
- **Editor**: character inspector edits components; animation graph asset can be
  dropped onto the animation component; the animation viewer and graph panels use
  their own embedded preview viewports (section 3.8); sockets/bones/IK targets
  draw on the active preview viewport's overlays.

### 4.4 Open decisions and explicit deferrals

The gaps above are covered by dedicated sections: events/montages (3.9), sync
(3.10), curves/attributes (3.11), morphs (3.12), replication (3.13), root motion
(3.7), preview viewports (3.8), runtime providers (3.6) and cook/LOD/retargeting
(3.14). Remaining items to settle during implementation:

- **Upper-body layers and montage slots**: use `Layered Blend` and a `Slot` node
  with montage overrides and events rather than special-casing gameplay.
- **Look-at distribution**: `Multi Bone Look At` must distribute head/neck/spine
  weights with angle limits, damping and an additive aim offset; a single-bone
  `Look At` is not enough for a character.
- **Physics/ragdoll blending**: one shared compact handoff (section 4.3) between
  the `Physics Pose` node, Box3D body TRS upload and the character animation
  component; bone map/bind transforms blend cleanly with the pose buffer.
- **Retargeting, animation compression and crowd LOD** are explicitly deferred
  (section 3.14). Do not block the first character entity on them, but keep
  skeleton/clip naming, graph binding and component fields ready for them; wire
  `.bANIM` quantization before shipping broad content.
- **Replication details** (bandwidth budget, prediction/reconciliation policy and
  event channel layout) are finalized with `BF_REP`; the invariant is compact
  state/params/events only, never full poses or bone palettes.

## 5. Remaining work

### S1 - Script catalog and graph panel (landed 2026-12-16)

Landed in `Extensions/BF_Editor_Level/Script_Graph.odin` and `tests_script.odin`;
see the landed note at the top and section 1.1 for details. The remaining S1
text is kept as the original scope record.

**Tasks.**
- Define the Script catalog: entries (On Begin Play, On Tick, On Event, On Interact,
  Run Once), flow (Branch, Sequence, Do Once, Gate, Flip Flop, Multi Gate, For,
  While, Return), variables (Set/Get), shared math/logic/vector nodes, and v1 host
  effects (log, transform, spawn/destroy, material parameter). Port shapes from the
  example's `blueprint/` catalog.
- Register kind `Script` (`execution = true`) and the panel as a `.Center` tool tab;
  exec pin styling and kind-filtered palette.
- Save/load `.bgraph` under `assets/graphs/script/`.

**Acceptance.**
- Palette shows only exec types for `Script`; add/wire/save/reload preserves types,
  config and wires; exec types cannot be created in dataflow kinds.

### S2 - Script runtime (landed 2026-12-16)

Landed in `Engine/src/Modules/BF_Graph/` with tests in `tests_runtime.odin`; see
the landed note at the top and section 1.1 for details. The remaining S2 text is
kept as the original scope record.

**Tasks.**
- Create the runtime module (working name `BF_Graph`) and promote the example VM with
  explicit registration (no `@(init)` globals).
- Instance storage, Begin Play/Tick/Event entries, persistent variables, node state,
  step budget, data cycle/depth guards, result and trace shape for the editor overlay.

**Acceptance.**
- VM tests cover Branch/Sequence/loops/Do Once/Gate, variables, budget exceeded,
  data cycle, missing value, type mismatch, depth exceeded.
- Auto-run by revision does not rerun on selection or view changes.
- Runs in Debug and Release builds without the editor.

### S3 - Script host bridge and ECS (landed 2026-12-16)

Landed in `Core/Schema/component_schema.odin` (`script` component, `graph_path`),
`Modules/BF_ECS/Script.odin`, `World.odin`, `Sdk.odin`, `Systems.odin` and
`tests_script.odin`; see the landed note at the top and section 1.1 for details.
The remaining S3 text is kept as the original scope record.

**Tasks.**
- `BF_ECS` script component (graph asset path + instance handle), a system ticking
  instances in stable entity order, activation/deactivation lifecycle.
- Host API v1 behind one interface: log, transform read/write, spawn/destroy, set
  material parameter.
- Reload on graph file revision.

**Acceptance.**
- A sample script spawns/moves an entity and logs to the terminal in Debug; removing
  the component stops the instance; editing the graph reloads without a restart.

### A1a - Animation and Rig catalogs, compiler and editor graph panels (landed 2026-12-16)

Landed in `Modules/BF_Graph/animation_catalog.odin`, `animation_compiler.odin`,
`graph.odin`, `parse.odin`, `tests_animation_compile.odin`,
`Extensions/BF_Editor_Anim/` (`Mod.odin`, `Animation_Graph.odin`,
`tests_anim_graph.odin`) and the Core append-only additions in
`Core/animation_service.odin` / `Core/Editor/preview_viewport.odin`; see the
landed note at the top. The catalog/compiler/editor-panel scope below is kept as
the original record; the remaining preview/player scope is A1b.

**Tasks.**
- Add the `Animation` and `Rig` catalogs and `.bgraph` kinds; implement the shared
  catalog declarations for the nodes in sections 3.3 and 3.4 (start with clips,
  1D/2D/bool/layer blends, cached poses, state machine, two-bone IK, Look At,
  multi-bone Look At, foot IK, transform/bone mask, root-motion extract/scale,
  events, sync groups, curves/attributes, morph weights and math).
- Extend `Core/animation_service.odin` (append-only) with typed parameter access,
  root-motion delta consume/query, event polling, montage commands, character
  state/replication hooks and preview-viewport service types.
- Add the preview actor and preview viewport providers in `BF_GPU`, plus the UI
  external GPU-texture binding (section 3.8) and the preview-viewport widget or
  texture-rect path for CalcUI panels.
- Compile `.bgraph` to the versioned GPU program (node/state/parameter/clip/root/
  event/sync/curve/attribute/morph side tables, inline or referenced Rig
  subprograms); validate as in section 3.5.
- Register the Animation Graph panel in `BF_Editor_Anim` as a `.Center` tab;
  the Animation Player panel and embedded preview viewports are A1b.
- Save/load under `assets/graphs/animation/` and `assets/graphs/rig/`.

**Acceptance.**
- A 2-state locomotion graph with a bool transition, a 1D blend and a Look At pose
  graph node compiles, saves, reloads and validates; invalid graphs produce
  node-anchored diagnostics and are not applied. (Landed in the A1a tests.)
- Clip references are names/ids; adding a clip to the project does not break a
  saved graph. (Landed: names are stored with optional resolved stable ids.)
- A Rig graph compiles standalone and through a `Pose Graph` node; `cpu_preview_only`
  nodes are flagged on runtime graphs. (Landed; preview rendering moved to A1b.)
- The Animation Graph panel and Animation Player panel each render an embedded
  3D preview independently of the main Viewport and of each other; resizing or
  hiding a panel correctly refreshes/passes the external UI texture handle. (A1b)

### A1b - Preview actors, preview viewports, external UI textures and Animation Player panel (landed 2026-12-16)

Landed in `BF_GPU/Preview_Actor.odin`, `Preview_Viewport.odin`, `Shaders/Passes/Preview/`,
`UI_Draw.odin`, `UI_Render.odin`, `Mod.odin`, `Animation_Service.odin`,
`Render_Passes.odin`, `Vk_Frame.odin`, `Renderer.odin`, `Vulkan.odin`,
`Core/UI/ui_draw.odin`, `Core/UI/ui_widgets.odin`, `BF_UI/Context.odin`, `BF_UI/Widgets.odin`,
`Extensions/BF_Editor_Anim/{Preview_Panel,Animation_Player,Animation_Graph,Mod}.odin`
and tests in `BF_GPU/tests_preview.odin` / `BF_Editor_Anim/tests_preview.odin`.
See the landed note at the top.

**Tasks.**
- Implement the `BF_GPU.PreviewActors` provider and the
  `Preview_Viewport_Service_ABI` provider registered as
  `BF_GPU.PreviewViewports` (offscreen target, camera, actor, bounded visible
  viewports, texture handle), and the append-only UI external GPU-texture
  binding needed for CalcUI panels to embed preview targets.
- Add the Animation Player panel in `BF_Editor_Anim` as a `.Center` tab with
  playback/scrubbing/root-motion controls and its own embedded preview viewport;
  add the embedded preview viewport to the Animation/Rig graph panels.
- Wire asset-DB clip/bone resolution into the editor validation path and add
  skeleton binding metadata editing.

**Acceptance.**
- The Animation Graph/Rig Graph panels and Animation Player panel each render an
  independent embedded 3D preview without touching the map Viewport; resizing or
  hiding a panel refreshes/parks the external UI texture handle.
- Preview actors and live entities share the animation service path and the
  compiled Rig/Animation programs.

### A2 - GPU animation pipeline and runtime service

**Tasks.**
- Add the GPU pose buffers (`Pose_Local`, `Pose_Model`, `Pose_Previous`, morph and
  curve/attribute channels, scratch) and compute passes for animation graph
  evaluation, pose graph command lists and palette composition; split clip
  sampling from `SkinPalette.comp`.
- Implement the graph evaluator on GPU: clip sampling, 1D/2D/bool/layer/additive
  blends, cached poses, state-machine transitions (bool/float/enum/trigger,
  any-state, crossfade), typed parameters, sync groups and phase, curves and
  attributes, morph weights, events/notifies and the compact root-motion
  record/ring from section 3.7.
- Complete the `Animation_Service_ABI` provider: `set_graph`, typed params
  (`set_param`/`get_param` append-only extension), `set_pose`/`clear_pose`,
  `bone_world`/`bone_local`, root-motion delta consume/query, event polling,
  montage commands and replication snapshot/apply hooks; pool/replace graphs;
  fix blend residency, clip identity and stale playback cleanup.
- Replace the separate `Socket.odin` evaluator with a compact GPU->CPU pose ring
  for queried bones/sockets (bounded, latency documented) and keep the existing
  CPU mirror only as the editor/reference parity harness; test both paths against
  the same programs.
- Keep direct `Gpu_Anim_Graph` playback as the v0 path or lower it into the new
  program; no authored graph caps leak into the compiler.

**Acceptance.**
- A game entity and a preview actor play the same compiled graph, scrub, pause,
  change parameters, read root motion, receive events, query bones and curves
  through the service.
- GPU output matches the CPU reference mirror on test fixtures; crossfades,
  blends, sync phase and procedural curves are deterministic across runs and
  worker counts; root motion deltas integrate over loops without drift; morph
  and attribute channels round-trip.
- Socket/bone queries return values within the documented frame latency with no
  full-pose readback or GPU stall; parity tests cover direct/1D/2D/state and
  graph fixtures.
- No per-frame CPU pose work or full-pose readback; no per-entity heap allocation.
- Tests cover state transitions, blend weights, pose ranges, events, sync groups,
  curves/attributes, morphs, clip residency and malformed programs.

### A3 - Pose graph GPU runtime

**Tasks.**
- Implement lowered rig graph commands: two-bone IK, FABRIK / CCD, curated FBIK,
  foot IK (with CPU ground-query ring), spline IK, Look At / multi-bone Look At /
  aim offset, twist, spring/inertia, bone masks, pose transforms, curve/attribute
  reads/sets and morph weight operations.
- Add the per-frame `Rig_Query_Results` ring for CPU traces/ground/spline samples;
  missing results produce deterministic no-op fallback and diagnostics.
- Add the shared `Physics Pose` contract matching box3d plan section 11: one
  compact physics pose set per character/entity with `Physics_Body_TRS[]` upload,
  static `Physics_Bone_Map`, per-bone `Physics_Bone_Weights[]` and a get-up
  blend; the node references the set index owned by the animation component.
- Add editor debug overlays: IK targets/poles, chain highlights, limits, solver
  iterations/error, phase/foot-plant markers, CPU-required badge.

**Acceptance.**
- Two-bone IK pins a hand to a target while a clip plays; foot IK keeps feet on
  uneven ground using query results and sync phase; multi-bone Look At
  distributes angles within limits; curves drive IK/spring weights; all nodes
  run on the GPU path with no per-chain dispatch storm.
- Solver results match CPU unit tests within tolerance; a missing query, curve
  or clip falls back deterministically without stopping evaluation.
- The `Physics Pose` node and character animation component share the same
  compact body-TRS/bone-map/weight handoff; switching ragdoll blend weights does
  not create a second host pose path.

### A4 - Character entity components and migration

**Tasks.**
- Add `skeletal_mesh`, `character_state` (transient/read-only fields: grounded,
  velocity, planar/vertical speed, ground normal, slope, turn rate, air time,
  ragdoll, floor distance) and `animation` component schemas with inspectable
  fields and `.blevel` persistence for authored fields; publish
  `character_state` from `character_movement` every tick.
- Implement the animation component system: bind graph asset, write standard
  parameters from `character_state` and intent, forward events/curves/morph
  outputs/root motion, reload on revision, handle activation/deactivation and
  entity reuse; add `lod_bias` and `update_rate` fields for crowd LOD.
- Rebuild `human-character` preset with `skeletal_mesh`, movement and animation
  components; add editor spawn/drop helpers; migrate `Project/demo_animation.odin`
  and `CCDemo` to the component so the project-side scan is deleted.
- Add the root-motion handoff, montage/event dispatch path and local
  snapshot/apply hooks for replication (section 3.13); document the replicated
  field set.

**Acceptance.**
- `character_state` exposes grounded, velocity, slope, air time and ragdoll as
  component fields, and the animation component consumes them without transform
  delta heuristics.
- A spawned character with a skeleton, skeletal mesh, movement and animation
  component plays a graph-driven locomotion state machine (including Look At and
  Foot IK) without project-side animation code.
- Dropping a different `.bgraph` on the animation component replaces behavior;
  `CCDemo` and CH36 exercise it; root motion from clip and from graph moves the
  movement capsule through collision without double application; montage events
  fire footstep/attack/item-socket hooks in deterministic order.
- 100 character entities at 100 joints stay within budget; a missing graph falls
  back to rest pose with a diagnostic; a client applying a replicated snapshot
  reaches the same graph state without pose streaming.

### A5 - Physics/ragdoll pose bridge and polish (co-owned with box3d plan)

**Tasks.**
- Wire the `Physics Pose` / `Ragdoll` node, body TRS upload, hitboxes and
  get-up blend to the character `animation` component; follow box3d plan
  sections 11.3-11.8. Use the one compact physics pose set/handoff (body TRS,
  bone map, per-bone weights) shared by the node and component; no duplicate
  upload path.
- Extend `.bANIM`/`.bpose` cook and reader: root-motion tracks/flags/scale/
  root-lock and quantization, event/notify tracks and windows, curve and
  attribute channels, sync-group markers, morph target deltas and names; wire
  `Tools/asset_cook/anim_quantize.odin` into the writer with root-motion- and
  event-aware error tolerances.
- Add morph weights to the pose buffer and render morph application before
  skinning; add root-motion/event fixtures and cook round-trip tests.
- Provide the data hooks for the explicitly deferred work in section 3.14
  (skeleton/joint alias mapping for retargeting, quantization tolerances, crowd
  LOD update-rate fields); document what remains deferred.
- Capture and regression tests for crossfades, pose graph solvers, ragdoll
  blend, event order and compression drift.

**Acceptance.**
- A ragdolled character blends from animation to physics and back to the
  animation graph cleanly; bones match Box3D body transforms; no full-skeleton
  readback.
- Root motion, events/notifies, curves/attributes, sync markers and morph
  fixtures round-trip through cook and runtime; quantization preserves root
  motion integration and event timing within documented tolerances.
- The physics pose handoff is shared by the `Physics Pose` node and character
  animation component with no second body-TRS upload path.

## 6. Deferred / rejected

- Subgraphs, function graphs and macros beyond Pose Graph assets; binary graph
  format. Graph diff/merge UI.
- Breakpoints and step debugger; Script ships trace-after-run only.
- CPU pose VM as a runtime fallback for animation/rig graphs: rejected for the
  game path. CPU evaluation stays editor-preview only; collision-aware or
  arbitrary-logic nodes are `cpu_preview_only` unless promoted to a curated GPU
  node with uploaded query results.
- In-game PCG regeneration (PCG stays editor-time/bake-time).
- Editor-global undo for graph edits; graph-local undo plus MapDB capture tokens is
  the contract.
- Rig/pose graph extras requiring dynamic branching on GPU (full collision-aware
  FBIK, arbitrary control-flow rig scripts) until a curated GPU lowering exists.
- Material procedural texture baking and custom shader variants beyond the
  `shader_graph` `Custom` op; BMAT v1.1.
- **Retargeting across different skeletons**: deferred (section 3.14). Requires a
  skeleton mapping asset, joint alias/scale handling, root-motion scale and
  foot/hand correction; hooks are stable joint names/aliases and skeleton binding
  on graph assets, not hardcoded names.
- **Animation compression tuning**: deferred; wire `anim_quantize.odin` into the
  `.bANIM` writer with rotation/translation/scale tolerances and add a drift test
  before broad content. Root motion, events, curves/attributes and loop-wrap data
  must survive compression.
- **Crowd LOD and update-rate policy**: deferred; add component `lod_bias` and
  `update_rate` fields and distance/visibility scheduling once the first
  character pipeline is stable. LOD stays GPU-side and deterministic.
- **Rejected:** a second graph editor, embedding the graph model in engine modules,
  evaluating graphs on the render thread, and folding the graph VM into the reserved
  Lua `BF_Scripting` module.

## 7. Pitfalls

- **CalcUI copies must match.** Every consumer compiles CalcUI into its own DLL. Edit
  it once in `Modules/BF_UI/CalcUI` and rebuild every extension; never patch a copy.
- **No node-graph facade.** Use CalcUI on the pointer from `BF_UI.Service.get_gui`;
  the facade stays for everything else.
- **`Graph_Value` is a closed union.** Adding a value kind changes the text format;
  bump `GRAPH_FORMAT_VERSION` and shared constants together.
- **Cycles are allowed by default.** A dataflow kind must install a connection policy
  with `allow_cycles = false` and re-validate on load. Animation and Rig graphs also
  reject pose/data cycles; state machines are the only looping construct.
- **Register catalogs before load.** A `.bgraph` carries only entities, types and
  config; kinds and catalogs are registered when the panel is built.
- **No init-time globals.** Register explicitly during activation; the CalcUI example
  uses `@(init)` and must not be copied as-is.
- **Revision vs mtime.** Reload on `node_graph_revision` for in-editor edits and on
  file mtime for external edits, never per frame.
- **Catalog drift.** Editor types and runtime evaluators key off the same node names;
  a coverage test is what prevents "type exists in the editor, no evaluator".
- **Data cycles in Script graphs.** Data pulls can cycle even when exec flow is
  acyclic; keep the depth/cycle guard from the example.
- **GPU layouts and limits.** `Gpu_Anim_Graph`, `Gpu_Anim_Node`, pose buffers and
  palette structs mirror std430 layouts in the shaders; keep `#assert` sizes and
  caps in sync or bump both sides. The authored graph contract is not the v0
  4-state/16-node/two-parameter limit.
- **No per-frame readbacks.** Sockets and bone queries must not fence the GPU.
  The CPU mirror in `Socket.odin` is a second evaluator and must stay in parity
  with GPU graph evaluation, or be replaced by a compact GPU->CPU pose ring.
- **Clip identity and residency.** Never store sorted clip indices in authored
  graphs; mark every clip sampled by 1D/2D blends, cached poses and state
  machines `needed` before eviction.
- **Playback lifecycle.** `skin_playbacks` is keyed by entity index and state
  machines are keyed by render slot; clear state on entity destroy/slot reuse,
  and pool graphs instead of appending per call.
- **Root motion ownership.** One owner applies root motion. Do not both animate
  the capsule transform and extract root delta; root-lock the clip when movement
  drives the capsule. Only the compact root-delta record crosses to the CPU.
- **Preview viewports are separate targets.** Embedded graph/player previews do
  not use MapDB entities or the main Viewport, render only when visible, and
  stay inside the preview-actor/viewport budget; never CPU-skin overlay meshes.
- **Queries are CPU data.** Upload ground/trace/spline query results in a ring;
  never block the GPU for a Box3D query inside a rig node.
- **Events are ordered and side-effect free.** Clip/state/montage events cross a
  compact GPU event ring; dispatch order is deterministic by frame/entity/time,
  loop wraps and crossfades do not duplicate events, event ids/payload types are
  stable serialization data, and the graph never mutates gameplay state directly.
- **Montage slots need explicit lifecycle.** Blend-in/out, interrupt/cancel and
  root-motion ownership (montage wins while active) must be defined per montage;
  a slot missing from a graph is a compile diagnostic.
- **Sync groups have one leader.** Leaders must be clip-backed, phase wraps at
  `[0,1)`, events/root motion still resolve from actual sampled time, and blend
  spaces sample all members at the shared phase; zero/multiple leaders and
  cyclic groups fail validation.
- **Curves and attributes are channels, not strings at runtime.** Cook preserves
  names/types and compiled programs use index tables; blends/layers propagate
  curves/attributes by the same weights and masks as bones; missing names are a
  compile diagnostic or declared default.
- **Morphs share the pose record.** Morph weights blend with the same pose
  weights/masks, apply before skinning, and models without morphs pay no extra
  GPU work; missing morph names are diagnostics.
- **Replication carries state, not poses.** Only params, authoritative state,
  montage commands and events with sequence numbers cross the network; never
  stream clips, bone palettes or full poses. Clients advance deterministic GPU
  graphs and reconcile from snapshots.
- **`character_state` is transient runtime state.** Publish it every movement tick
  as read-only component fields; do not serialize it into `.blevel` or undo, and
  never derive speed/grounded from transform deltas in the animation component.
- **External UI textures need lifecycle handling.** The renderer owns the
  offscreen image/view/sampler/descriptor; no CPU pixel upload or readback.
  Recreate the target and refresh the UI handle on resize; park the handle when
  the panel is hidden and refresh on show; a stale handle must not crash.
- **Socket/bone pose ring latency is bounded.** The compact ring carries only
  queried bones, never a full skeleton; document its frame latency, keep parity
  tests against the CPU reference, and never stall/fence the GPU per frame.
- **Missing providers are safe no-ops, not hidden fallbacks.** Animation service
  helpers, preview actors/viewpoints and UI external textures nil-check; a graph
  that needs a missing provider reports a diagnostic instead of silently running
  on a CPU path.
- **Dialogs are async.** Save/Open completions arrive through the dialog handler;
  never block the frame or keep the request alive.
- **Extension config.** A new runtime module or extension is invisible until its
  `[[modules]]`/`[[extensions]]` entries exist in `project.toml` and the rune lists
  include it.

## 8. Validation

Existing gates for the landed dataflow graphs and runtime:

1. `./rune test` runs every `@(test)` suite, including `BF_Editor_Level` and `BF_GPU`;
   `odin test Engine/src/Extensions/BF_Editor_Level -define:ODIN_TEST_THREADS=1` runs
   the graph/material/PCG tests directly.
2. `./rune build EDITOR` and `./rune build DEBUG` succeed.

Gates for the remaining work:

3. `odin check` new modules/extensions and `./rune test` covers the Script VM,
   graph compiler, GPU lowering tests and character components. A1a shipped
   `BF_Graph` animation compiler tests and `BF_Editor_Anim` graph-panel tests;
   `odin check Engine/src/Extensions/BF_Editor_Anim -no-entry-point` and
   `./rune build EDITOR` pass.
4. Editor smoke: open, edit, save and reopen Script, Animation and Rig fixtures;
   exec pins hidden in dataflow kinds; cycles refused; unknown types round-trip.
5. Script: sample graph runs in Debug and Release, logs and moves an entity; budget
   and cycle diagnostics fire on bad fixtures.
6. Animation: a compiled locomotion graph drives a character in the preview and in
   `CCDemo`; state transitions, 1D/2D/bool/layer blends, root motion, events and
   Look At/Foot IK satisfy their fixture tests; sync-group members keep equal
   phase and loop length; curves/attributes and morph weights blend and round-trip;
   missing clips fall back to rest pose with a diagnostic; GPU results match the
   CPU reference mirror.
7. Animation events and montages: footstep, attack-window (begin/end) and
   item-socket events fire in deterministic order; loop wraps and crossfades do
   not duplicate events; montage blend-in/out, cancellation and root-motion
   override work; replication snapshot/apply reaches the same graph state without
   pose streaming.
8. Providers and queries: `Animation_Service` graph/typed-param/pose/bone/root-
   motion/event/montage methods are implemented; preview actor, preview viewport
   and external UI texture providers work; socket/bone pose-ring queries match
   parity fixtures within documented latency with no GPU stall.
9. Preview viewports: the Animation Graph panel and Animation Player panel each
   open an independent embedded 3D preview (selection, scrubbing, parameter edits,
   root-motion in-place toggle, overlays) without touching the map Viewport;
   resizing refreshes the UI texture handle and hiding a panel stops its render
   work.
10. Character: a preset character spawns with skeleton, skeletal mesh, movement,
    published `character_state` fields and animation components, follows terrain
    with foot IK, turns/aims with look-at, fires gameplay events and blends into
    ragdoll and back; no project-side animation scanning remains.
11. Cook and scale: root-motion/event/curve/attribute/sync/morph fixtures
    round-trip; quantization preserves root-motion integration and event timing
    within tolerance; retargeting/LOD hooks are documented and component
    `lod_bias`/`update_rate` fields behave deterministically.
12. Performance: 200-node dataflow graph stays interactive; 100 characters at 100
    joints stay within budget; no per-frame parsing, compilation, CPU pose
    evaluation or full-skeleton readback; embedded preview viewports stay within
    their target budget.

Fixture files live with the tests (`assets/graphs/<family>` or the package testdata):
one valid and one invalid graph per family, animation/rig fixtures bound to the
Ch36 test skeleton, and a forward-version file for the rejection test.

## Appendix - Existing building blocks

| Area | Location |
| --- | --- |
| Node graph widget/model | `Modules/BF_UI/CalcUI/src/GUI/NodeGraph` |
| Reference execution VM and catalogs | `Modules/BF_UI/CalcUI/examples/09_node_graph` (`blueprint/`, `features/`) |
| Shared GUI access | `Core/UI/ui_service.odin` (`get_gui`, v6) |
| Editor extension point | `Core/Editor/editor_extension.odin` (v21) |
| Landed dataflow graphs and evaluators | `Extensions/BF_Editor_Level` (`Graph.odin`, `Material_Graph.odin`, `Material_Lowering.odin`, `PCG*.odin`) |
| Material IR and emitters | `Shared/Shader_Graph` (`ir.odin`, `emit.odin`, `parse.odin`) |
| Animation GPU runtime | `Modules/BF_GPU` (`Gpu_Skin.odin`, `Gpu_Anim.odin`, `Skin_Loader.odin`, `Vk_Skin.odin`, `Shaders/Passes/Animation/`, `Animation_Service.odin`, `Socket.odin`) |
| Animation clip assets | `Shared/Asset_Formats` (`.bSK`, `.bANIM`, `.bSKM`), `Tools/asset_converter` |
| Animation Core ABI | `Core/animation_service.odin`, `Core/Editor/preview_actor.odin`, preview viewport ABI to add |
| UI textures/renderer | `Core/UI/ui_widgets.odin`, `Modules/BF_GPU/UI_Render.odin` (external GPU texture binding to add) |
| Cook/quantization | `Tools/asset_converter`, `Tools/asset_cook/anim_quantize.odin`, `Shared/Asset_Formats/{bsk,banim}.odin` |
| Character movement and schema | `Modules/BF_ECS/Character.odin`, `Core/Schema/{component_schema,system_schema}.odin` |
| CCDemo/CH36 animation WIP | `Project/demo_animation.odin`, `Project/demo_characters.odin` |
| Physics animation and ragdolls | `Plans/box3d-physics-architecture-outline.md` section 11 |
| Editor animation tools | `Plans/editorplan.md` section 8 |
| File dialogs | `Core/Editor/file_dialog.odin` |
