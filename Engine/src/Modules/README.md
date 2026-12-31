# Modules

Bifrost Engine is built from modules and extensions that expose Core service contracts and are linked into the selected build profile. Each component directory contains its own `README.md`, `.toml` descriptor, source, and tests.

## Core modules

| Module | Role |
| --- | --- |
| [`BF_GPU`](BF_GPU/README.md) | Vulkan 1.3 / MoltenVK renderer, GPU scene, visibility, materials, textures |
| [`BF_DAG`](BF_DAG/README.md) | Lock-free DAG scheduler, worker pool, external GPU completion node |
| [`BF_ECS`](BF_ECS/README.md) | Entity-component system built on ODE_ECS |
| [`BF_MapDB`](BF_MapDB/README.md) | glTF/GLB import, `.bmap` persistence, chunk streaming |
| [`BF_Box3D_Physics`](BF_Box3D_Physics/README.md) | Box3D physics worlds, bodies, queries, controllers, replay |
| [`BF_REP`](BF_REP/README.md) | Server-authoritative replication, prediction, RPCs, terrain/ballistics sync |
| [`BF_ENet`](BF_ENet/README.md) | Networking transport facade over GNS, loopback, and UDP backends |
| [`BF_UI`](BF_UI/README.md) | CalcUI adapter, retained UI facade, input and accessibility |
| [`BF_Editor`](BF_Editor/README.md) | Editor host, panels, workspaces, and extension points |
| [`BF_Graph`](BF_Graph/README.md) | Node-graph documents, runtime, animation catalogs and compiler |
| [`BF_Input`](BF_Input/README.md) | Action/mapping input service over registered backends |
| [`BF_Agent`](BF_Agent/README.md) | Terrain-aware grid navigation service |
| [`BF_SDL3_GPU`](BF_SDL3_GPU/README.md) | SDL3 GPU module stub (not enabled by default) |
| [`BF_Miniaudio`](BF_Miniaudio/README.md) | Miniaudio module stub (disabled in default config) |

## Extensions

Optional capabilities live in `Engine/src/Extensions`: `BF_Foliage`, `BF_GPU_Mesh`, `BF_GPU_Optics`, `BF_Editor_Level`, `BF_Editor_Anim`, `BF_Editor_Physics`, `BF_Editor_Ballistics`, and `BF_GUI_Editor`. Each has its own `README.md` describing supported features and current limits.

## Building and enabling

Modules come from `Engine/src/Modules` and `Engine/src/Extensions`; project-local copies under a project's `modules/` directory take precedence when present. The build system discovers components from their `.toml` descriptors.

From the project directory (`Project/`):

```sh
odin build ./rbs -out:rune.exe   # build the Rune/RBS build runner
./rune manifest                  # regenerate component manifests after adding/updating components
./rune run EDITOR                # editor + runtime modules
./rune run DEBUG                 # debug runtime
./rune run RELEASE               # optimized runtime
./rune run HEADLESS              # headless; omits BF_GPU, BF_UI, BF_Editor and GPU-flagged systems
```

Enable, disable, or pin components in `Project/config/project.toml`:

```toml
[[modules]]
name = "BF_MapDB"
enabled = true
required = true
version = { major = 0, minor = 0, patch = 1 }

[[extensions]]
name = "BF_GPU_Optics"
enabled = true
version = { major = 0, minor = 0, patch = 1 }
```

`required = true` fails the build if the module is unavailable instead of skipping it. `enabled = false` leaves the component out of the build. Dependencies declared in each component's `.toml` are resolved by the build system; run `./rune manifest --check` to detect stale manifests. Build outputs are written to `Project/bin/<PROFILE>/`.

See the root [`README.md`](../../../README.md) for toolchain requirements, profiles, and tests.
