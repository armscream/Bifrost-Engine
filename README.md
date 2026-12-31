<p align="center">
  <img src="Engine/src/assets/Bifrost_Engine_Logo.png" alt="Bifrost Engine logo" width="420">
</p>

# Bifrost Engine

[![CI](https://github.com/armscream/Ymir-Engine/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/armscream/Ymir-Engine/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-CEL%20%7C%20OCGL-orange)](LICENSE)
[![Language](https://img.shields.io/badge/language-Odin-blue)](https://odin-lang.org/)
[![Renderer](https://img.shields.io/badge/renderer-Vulkan%201.3%20%2B%20MoltenVK-red)](https://www.vulkan.org/)
[![Status](https://img.shields.io/badge/status-work%20in%20progress-yellow)](README.md#roadmap)

A modular, data-oriented 3D game engine written in Odin, built around an ECS world, a GPU-driven Forward+ renderer, and a component-based module system.

Bifrost keeps the authoritative world in `BF_ECS`, streams persistent maps through `BF_MapDB`, schedules CPU work with `BF_DAG`, and gives the GPU a derived scene database for visibility, LOD, clustering, indirect draw generation, and clustered Forward+ shading. Core features are modules and extensions, so a project can ship with only the capabilities it needs.

> Bifrost is still a work in progress. APIs, module ABI versions, and renderer features may change between releases.

## Highlights

- **GPU-driven clustered Forward+ renderer** — two-level tile/cluster light culling, bindless materials, PBR shading, CSM+PCSS shadows, spatial AO, atmosphere, froxel volumetrics, particles, skinning, terrain, virtual textures, and post-processing.
- **Large-scene foundation** — chunk → model → mesh culling, previous-frame Hi-Z occlusion, measured Morton dynamic clustering, screen-space-error LOD, GPU draw compaction, and `vkCmdDrawIndexedIndirectCount`.
- **Stable spatial rendering** — no TAA/TSR, temporal upscaling, or pixel-history accumulation in the default path. RT is an optional hardware capability tier with complete raster fallbacks; RTAO is the first RT consumer.
- **Derived GPU scene** — `BF_ECS` owns the world; `BF_GPU` derives `Render_Scene` → `GPU_Scene`; persistent map data never stores GPU handles.
- **Modular runtime** — modules, extensions, plugins, and SDKs; headless profiles omit GPU/UI/editor modules and GPU-flagged DAG systems.
- **Editor and content tools** — CalcUI-based editor, PCG and foliage authoring, asset cooking, map baking, terrain/weather tooling, and renderer diagnostics/capture/readback.

## Architecture

The central rule is:

> **The CPU tells the GPU what exists and what changed. The GPU decides what is visible and what work must be executed.**

```text
BF_MapDB                 BF_DAG
persistent maps          CPU scheduling
and streaming                 │
      │                       ▼
      └──────────────► BF_ECS  ◄────────────── BF_REP / Physics / Navigation
                         │
                    Extraction
                         │
                    Render_Scene
                         │
                      BF_GPU
              GPU_Scene + visibility +
              lighting + pass recording
                         │
                 Vulkan 1.3 / MoltenVK
```

### Runtime ownership

| Layer | Owns | Does not own |
| --- | --- | --- |
| `BF_ECS` | Entities, components, authoritative world chunks, queries | Renderer state, GPU resources |
| `BF_MapDB` | `.bmap` persistence, GLTF/GLB import, chunk streaming | Runtime ECS storage, GPU handles |
| `BF_DAG` | CPU graph compilation, workers, dependencies, external GPU completion node | Vulkan barriers or GPU passes |
| `BF_GPU` | `Render_Scene`, `GPU_Scene`, resources, visibility, LOD, indirect commands, Vulkan backend | Authoritative world state, persistent map data |
| Extensions | Optional renderer/editor capabilities through host extension points | A second renderer or world model |

### Modules and extensions

**Core modules** under `Engine/src/Modules`:

| Module | Role |
| --- | --- |
| `BF_GPU` | Vulkan/MoltenVK renderer, GPU scene, visibility, materials, textures |
| `BF_DAG` | Lock-free DAG scheduler with worker affinity/NUMA support |
| `BF_ECS` | Entity-component system built on `ODE_ECS` |
| `BF_MapDB` | Map persistence, import, and streaming |
| `BF_Box3D_Physics` | 3D physics |
| `BF_REP` | Entity/component and event replication |
| `BF_ENet` | Networking transport |
| `BF_UI` | CalcUI adapter, retained UI widget facade, input/accessibility |
| `BF_Editor` | Editor host and tooling services |
| `BF_Graph` | Graph authoring/runtime support |
| `BF_Input` | Windowing/input services |
| `BF_Agent` | Navigation/AI scaffolding |
| `BF_SDL3_GPU` | SDL3 GPU support module |
| `BF_Miniaudio` | Audio module (present, disabled in default project config) |

**Extensions** under `Engine/src/Extensions` include `BF_Foliage`, `BF_GPU_Mesh`, `BF_GPU_Optics`, `BF_Editor_Level`, `BF_Editor_Anim`, `BF_Editor_Physics`, `BF_Editor_Ballistics`, and `BF_GUI_Editor`.

### Renderer at a glance

`BF_GPU` is a GPU-driven clustered Forward+ renderer targeting Vulkan 1.3, with MoltenVK as the macOS path.

```text
BF_MapDB.StreamChunks → BF_ECS → SceneExtract → Render_Upload → Render_Submit
                                                              │
                                              Frame_Recorder / timeline GPU work
                                                              │
                                    Visibility · Shadows · Forward+ · Geometry
                                    Atmosphere · Volumetrics · Post · UI
```

Current renderer capabilities include:

- 16×16 Forward+ tiles × 16 view slices with shipped two-level tile/cluster light culling, overflow fallback, and deterministic per-cluster budgets.
- Chunk → model → mesh GPU culling, previous-frame Hi-Z occlusion, Morton dynamic clustering, screen-error LOD, GPU compaction, and indirect-count draws.
- GGX/Smith/Schlick PBR, bindless materials, clustered point/spot lights, directional light, IBL, sky SH irradiance, alpha-test/A2C, and transparency.
- 4-cascade CSM with texel snapping and blend band, PCSS (8/12/16 taps; low-tier 4/2), static shadow cache, and separate cloud shadows.
- Spatial AO: GTAO default, CORTAO and SSAO selectable; no temporal history in any AO path.
- Hillaire atmosphere LUTs, froxel fog/volumetrics (128×72×64 RGBA16F), local fog volumes, weather media, god rays, and analytic low-tier fog.
- GPU particles, GPU skinning/animation, CDLOD terrain, virtual textures/sparse, environment IBL bake/cache, MSAA/alpha-to-coverage, and FXAA/SMAA/CMAA2.
- Timeline-only CPU/GPU synchronization, `Frame_Recorder` ordered passes with sync2 barriers/labels/timers, diagnostics, capture, and readback/parity tooling.

See [`Engine/src/Modules/BF_GPU/README.md`](Engine/src/Modules/BF_GPU/README.md) for the renderer architecture, subsystem map, and planned work.

## Project layout

| Path | Contents |
| --- | --- |
| `Engine/src/Core` | Runtime/bootstrap, platform layer, module/extension/plugin ABI, services, SDKs, scheduler integration, editor and reflection support |
| `Engine/src/Modules` | Core runtime modules (`BF_GPU`, `BF_ECS`, `BF_DAG`, `BF_MapDB`, `BF_UI`, `BF_Editor`, `BF_REP`, `BF_ENet`, physics, input, graph, audio, agent) |
| `Engine/src/Extensions` | Optional features such as foliage generation, meshlets, optics, and editor tools |
| `Engine/src/Shared` | Shared formats and seams: `Asset_Formats`, `Editor_Graph`, `Optics_ABI`, `Shader_Compiler`, `Shader_Graph` |
| `Engine/src/Tools` | Build runner (`rbs`), asset conversion/cooking, foliage/map/texture baking, scene generators, physics samples |
| `Project` | Runtime project, config, shaders, assets, and build profiles |
| `Docs` | Subsystem documentation such as physics guides and benchmark notes |

`Engine/src/Modules/README.md` contains older module notes; the directories above and `Project/config/project.toml` are the current source of truth.

## Getting started

Bifrost needs the [Odin compiler](https://odin-lang.org/) and a Vulkan-capable development environment. On Windows, MSVC Build Tools are required to build the vendored meshoptimizer C++ source. Shader compilation uses `glslangValidator` from the Vulkan SDK.

The active desktop editor/runtime target is Windows-first. A headless Linux build profile exists for server/CI use; desktop Linux and macOS packaging are planned.

### Clone and build

Initialize submodules after cloning:

```sh
git submodule update --init --recursive
```

Build the Rune build-system executable from `Project`:

```sh
cd Project
odin build ./rbs -out:rune.exe
```

Build and run a profile:

| Command | Result |
| --- | --- |
| `./rune run EDITOR` | Builds the editor module and runs with `-vet -debug -define:RUN_EDITOR=true` |
| `./rune run DEBUG` | Debug runtime without the editor module |
| `./rune run RELEASE` | Optimized runtime (`-vet -o:speed`) |
| `./rune run HEADLESS` | Headless build (`BF_HEADLESS=true`); omits GPU/UI/editor and GPU-flagged DAG systems |
| `./rune build HEADLESS_LINUX` | Headless Linux target; build on a Linux host or CI runner |
| `./rune build <PROFILE>` | Build without running |
| `./rune test` | Run the Odin test suites and exit non-zero on failure |
| `./rune manifest` | Regenerate component manifests |
| `./rune manifest --check` | Fail if a manifest is stale |
| `./rune build ASSET_CONVERTER` | Build `Project/bin/Tools/asset_converter` |

Profiles build dependencies listed in `Project/config/project.toml` and copy assets, config, and scripts into `Project/bin`. The headless profiles disable `BF_GPU`, `BF_UI`, and `BF_Editor` in the copied config, and Core drops systems carrying the `.GPU` flag before DAG compilation.

### Tests and CI

`./rune test` runs every package with `@(test)` procedures using:

```sh
odin test <pkg> -define:ODIN_TEST_THREADS=1
```

The package list lives in `Project/rbs/test_runner.odin` and covers scheduler, Core, asset formats, editor level, `BF_ENet`, `BF_ECS`, `BF_MapDB`, `BF_Box3D_Physics`, `BF_GPU`, `BF_REP`, and `BF_UI`. Individual suites can be run directly:

```sh
odin test Engine/src/Modules/BF_GPU -define:ODIN_TEST_THREADS=1
odin check Engine/src/Modules/BF_GPU -no-entry-point
```

GitHub Actions runs checks and tests on Ubuntu and Windows, plus headless project checks and replay-determinism validation. Physics budgets and authoring guides live in `Docs/Physics.md`.

## Asset pipeline

The offline `asset_converter` runs at import/cook time, not at runtime. It converts glTF/GLB source assets into Bifrost’s binary `.bmesh` format using settings from `[asset_pipeline]` in `Project/config/project.toml`.

```sh
./rune build ASSET_CONVERTER
asset_converter <source.gltf|.glb> <output.bmesh> [--project <project.toml>]
```

Key cook features:

- meshoptimizer vertex-cache, vertex-fetch, overdraw, and LOD processing
- quantized positions/UVs/tangents, octahedral normals, packed skin weights, and compact animation channels
- optional meshlet cooking behind `meshlet_build`; traditional geometry remains the default runtime path
- BC texture compression, independent secondary-map size caps, and virtual-texture candidates
- deterministic self-test for the meshoptimizer path: `asset_converter --self-test-meshopt`

Meshoptimizer is vendored under `Engine/src/dependencies/`. `vendor:cgltf` is used by `BF_MapDB` and the converter for glTF 2.0 parsing. The editor also provides texture import/cook and baking tools.

## Roadmap

**Now**

- Harden Forward+: empty-cluster skipping, depth-bounded clusters, compact cull proxies, PCSS dual-map skip, GPU work queues/indirect dispatch, and overdraw measurement.
- Move shared GPU layouts/push constants to a single source of truth via Slang or schema codegen with layout tests.
- Finish hardware RTAO and the shared RT foundation: capability query, BLAS/TLAS manager, ray-query helpers, world-stable sampling, and MoltenVK verification.
- API/determinism hardening: capability reporting, stable timing names, size-tagged SDK structs, and deterministic frame snapshot direction.

**Next**

- Local reflection probes/cubemap arrays, then Hi-Z SSR with probe fallback.
- Runtime leaf translucency/transmission, optional contact shadows, AgX tonemap option, meshlet payloads, and improved foliage LOD/impostor selection.
- Fog-volume culling/binning, additional volume shapes, and evaluation of dedicated froxel light culling.

**Then**

- Spatial-first diffuse GI: chunk-streamed probes plus local traced bounce, independent of Forward+ camera clusters.
- Persistent sparse smoke/gas density separate from the froxel grid, with deterministic replicated parameters.
- Foliage far-field hooks, PCG far-field tile contract, content validation, and large-scene re-baseline.

**Later / research**

- RT sun shadows, RT reflections, ray-traced volumetric shadows, and advanced clouds on the RT tier.
- Far-field per-tile vegetation aggregates/voxel foliage, benchmarked against cards/impostors first.
- SHaRC/GI-1.0/PRT, path tracing, and neural caches deferred until measured need.
- Temporal techniques only as explicitly gated experiments after motion vectors and stability tests; never default and never required for a correct frame.

## Documentation

| Document | Description |
| --- | --- |
| [`Docs/Physics.md`](Docs/Physics.md) | Physics subsystem docs, budgets, and benchmarks |

## Contributing

Contributions are welcome:

1. For small targeted fixes, open a pull request.
2. For larger changes, open an issue first to discuss the design.
3. For new features, consider building a component (module, extension, or plugin) first so it can be evaluated independently.

- Features need unit tests; regressions to existing implementations are not accepted unless the new feature justifies the change.
- Pull requests should be human reviewed before submission. Completely AI-generated PRs will be denied. AI use is allowed, but every line of code should be understood and reviewed by a human.

## Credits

- The Rune/RBS build system originates from [dalapierre/rune](https://github.com/dalapierre/rune); Bifrost’s `rbs` build runner is an iteration on that work.
- CalcUI is vendored under `Engine/src/Modules/BF_UI/CalcUI` and provides the retained-mode UI toolkit.
- Third-party dependencies include meshoptimizer, odin-vma, toml_parser, ODE_ECS, Box3D, ENet, SDL3, and Miniaudio where enabled. Each retains its own license.

## AI disclosure

AI has been used for parts of the build system and TOML serializer, documentation and planning, and some code in areas the author did not want to write by hand. The rest is written by the author. All contributions remain subject to human review.

## License

See [`LICENSE`](LICENSE) for the Bifrost Engine License Selection Agreement (LSA). Bifrost provides two licensing options:

1. **Commercial Engine License (CEL)**
2. **Open Community Game License (OCGL)**

**TL;DR:** Commercial games can be made with Bifrost, but both licenses restrict in-game monetization methods that are considered anti-consumer. Box-cost, DLC, and subscriptions are permitted, but in-game monetization is strictly prohibited. The OCGL is for open-source projects and allows community donations only.

Full texts are in [`LICENSES/LICENSE-CEL`](LICENSES/LICENSE-CEL) and [`LICENSES/LICENSE-OCGL`](LICENSES/LICENSE-OCGL). Third-party components retain their own licenses.
