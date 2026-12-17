# BIFROST ENGINE

![Bifrost Engine Logo](Engine\src\assets\Bifrost_Engine_Logo.png)

## An ECS based 3D Game Engine Written In Odin

## How to build

cd into Project and run: odin build ./rbs -out:rune.exe
this builds the rune.exe which you will need to build the engine and all modules.

### Run rune.exe with

- ./rune run EDITOR - runs engine with "-vet -debug -define:RUN_EDITOR=true" and will also build the editor module
- ./rune run DEBUG - runs engine with "-vet -debug" - will not build the editor module
- ./rune run RELEASE - runs engine with "-vet -o:speed" - will not build the editor module
- ./rune run HEADLESS - headless build on the current host ("-define:BF_HEADLESS=true"); the GPU/UI/Editor DLLs are not built and systems flagged `.GPU` are omitted from the DAG
- ./rune build HEADLESS_LINUX - future headless server target (linux_amd64 + BF_HEADLESS=true); build it on a Linux host or CI runner
- ./rune build <EDITOR|DEBUG|RELEASE|HEADLESS|HEADLESS_LINUX> will build but not run
- ./rune test - runs the Odin test suites (BF_DAG scheduler + Core) and exits non-zero on failure; suitable as a CI step
- ./rune manifest produces .toml manifest files for all components (modules/extensions/plugins)
- ./rune manifest --check exits 1 on a stale manifest
- ./rune build ASSET_CONVERTER to build the asset converter tool
- This will build all dependencies listed in project.toml for the configuration you are running, as well as the executable into the bin directory. It also copies the assets, config, and scripts folders into the bin directory. It is recommended to only have .odin files directly under /Project.
- The HEADLESS profiles do not build `BF_GPU`, `BF_UI` or `BF_Editor` (nor editor-only extensions) and rewrite the copied `config/project.toml` to disable them, so the server never loads a GPU/UI DLL and Core's scheduler additionally drops any system carrying the `.GPU` flag before the DAG is compiled.

### Testing and CI

`./rune test` runs every package with `@(test)` procedures through
`odin test <pkg> -define:ODIN_TEST_THREADS=1` and fails on the first broken
suite. The package list lives in `Project/rbs/test_runner.odin` (scheduler,
Core, asset formats, editor level, BF_ENet, BF_ECS, BF_MapDB,
BF_Box3D_Physics, BF_GPU, BF_REP and BF_UI). Individual suites can be run directly:

```sh
odin test Engine/src/Modules/BF_REP -define:ODIN_TEST_THREADS=1
odin test Engine/src/Modules/BF_GPU -define:ODIN_TEST_THREADS=1
odin check Engine/src/Modules/BF_REP -no-entry-point
```

GitHub Actions (`.github/workflows/ci.yml`) checks the modules and runs the
same suites on Ubuntu and Windows, plus a headless project check and the
headless replay determinism check. Physics subsystem docs, budgets, authoring
guides and the Stage 10 benchmark matrix live in `Docs/Physics.md`.

## Asset conversion (offline tool)

The asset converter (Engine/src/Tools/asset_converter/) is a separate headless command-line tool that runs at import time, NOT at runtime. It converts glTF / GLB source assets into the engine's binary `.bmesh` format, applying the quantization / mesh-optimization / LOD settings from `Project/config/project.toml -> [renderer_settings]`.

### Vendored dependencies

`Engine/src/dependencies/` carries the submodules the tool and the engine share:

| Path | Source | Purpose |
| --- | --- | --- |
| `meshoptimizer/` | https://github.com/zeux/meshoptimizer | Vertex cache / fetch / LOD / stripify |

The UI comes from CalcUI, which is vendored inside `Engine/src/Modules/BF_UI/CalcUI` (branch `v0.2.0`) for the editor. It is pure Odin, so there is no UI static library to build.

`vendor:cgltf` is pulled from Odin's vendor collection (already used by `BF_MapDB`) for glTF 2.0 parsing.

### Build the asset converter

The asset converter is wired into `rune.exe` as its own build profile:

```
./rune build ASSET_CONVERTER    # produces Project/bin/Tools/asset_converter.exe
```

Run it with a source and output path:

```
asset_converter <source.gltf|.glb> <output.bmesh> [--project <project.toml>]
```

`rune` will compile the vendored meshoptimizer C++ source into `meshoptimizer.lib` via `cl.exe` (MSVC Build Tools required on Windows), then build the Odin binary.

Attribute-aware LOD simplification only runs when the lib was actually rebuilt from the vendored source: a successful rebuild removes the `meshopt_stale` marker next to `asset_converter.exe`, and the converter keeps position-only LODs while that marker is present. After a rebuild you can prove the attribute path on a deterministic grid with:

```
asset_converter --self-test-meshopt
```

### Quantization settings

The tool reads the `[asset_pipeline]` table from `Project/config/project.toml` for defaults (legacy `[renderer_settings]` cook keys are migrated). The runtime renderer reads the same settings, so the tool and the runtime agree on every byte of the produced `.bmesh`. The settings honored by the tool include:

- `vertex_quant_position` / `vertex_quant_uv` / `vertex_quant_tangent` (U8 / U16 / F32)
- `index_buffer_format` (U16 / U32)
- `oct_encoded_normals` (when U8/U16 positions, normals are octahedral-encoded)
- `mesh_vertex_cache_reordering` / `mesh_triangle_stripification`
- `lod_count` / `lod_simplification`
- `anim_quant_rotation` / `anim_quant_translation` / `anim_quant_scale`
- `bone_weight_format`

Skins are cooked compactly: four joint indices packed as u8 and four weights as unorm8 (8 bytes/vertex). Older wide-skin files are still read.

### Meshlet cooking

`meshlet_build = true` makes the converter emit GPU mesh-shader clusters. The cook clamps `meshlet_max_vertices` / `meshlet_max_triangles` to the runtime shader limits (`Meshlet.mesh`: 64 vertices, 64 primitives) and writes the cluster descriptors, meshlet vertex/triangle indices, per-cluster AABB + normal cone, and a draw table per LOD. The loader uploads them once and selects the meshlet pipeline per mesh; `.bmesh` files without the payload keep rendering through the traditional pipeline. Meshlet meshes skip the traditional index upload (the LOD table keeps the cooked counts for culling), so the cluster payload is the only index data they occupy. `meshlet_cone_weight` controls how strongly the clusterizer favours cone culling.

### Low-VRAM texture defaults

- `texture_compression = "BC"` picks BC5 for normal maps, BC1 for opaque colour / ORM / emissive, and BC7 for textures that carry alpha. BC1 is half the VRAM of BC7; use the editor texture import dialog to force BC7 for hero / close-up art.
- `virtual_textures = true` keeps textures over `max_texture_size` at full resolution and flags them as virtual-texture candidates instead of clamping them.
- `texture_max_size_normal` / `_metallic_roughness` / `_occlusion` / `_emissive` cap secondary maps independently of `max_texture_size` (0 inherits the global cap).

All of these come from `project.toml`; the editor's import cook and standalone scripted runs use the same settings.

## Plans

Currently this only supports windows, I will later add support for linux and mac with .so and .dylib files and platform-specific compilation targets.
Core Modules will provide all the features you would expect from a game engine, the benefit is that you will be able to swap out modules for other ones that provide the same services. Most Core modules will also be designed to be extensible, and hopefully this will allow for easy customization, and for the ability to run your project as lean as possible, or with a curated set of features.

## How the component system works

Engine will run with or without any components, however some components will be required for certain features. Core features like rendering, physics, audio, input, etc are singletons. You cannot load two renderer components at once.
List all components req'd in your project.toml, if you do not have one, run the engine once to generate one.
Anytime you update the engine, it is recommended to delete your project.toml file and run the engine again to generate an updated project.toml file. - Further info on components are in Engine/src/Modules/README.md.

- **Components:**
- Module = Core Engine capability/provider.
- Extension = Extends a Module, modules are responsible for providing extention points.
- Plugin = Project/Editor feature provider.
- SDK = the stable public interface they use to communicate with Ymir, as well as for the programmer.

### Engine intent

- PBR Renderer (main focus on the Bifrost_Renderer module, which will have Vulkan and MoltenVk backends)
- Directed Acrylic Graph (DAG) tasks and systems scheduler (ported)
- ECS - Entity Component System, will be a hybrid archetype system. (in development)
- Physics Engine - Probably Box3D
- Audio Engine - Probably mini-audio or just SDL3
- GUI Engine - CalcUI (retained-mode, vendored in BF_UI)
- Replication - ECS component replication and some event and RPC replication for custom events.
I had this working in the old engine, add a replication component to an entity and it will replicate all dirty components set to replicate based off of individual protocols. Really handy system - reduces cognitive load significantly.
- Editor - CalcUI-based, not a priority.
- Networking - ENet is the best here, probably need a Steamworks component too.
- Chunk system - this ties into replication, physics, rendering, and any entity queries. Think 2d chunks or 3d for voxel worlds. This partitions the world, allows for asset streaming, and a lot of optimizations.
- AI/agent system - Not LLM, game AI. This would be a mix of GOAP and task-centred AI.

### V1 intent

- Every part of the engine intent here is at a shippable state. Editor can be bare-bones.
- Propper engine SDK, good module system, and a simple API that can actually make games.

## Creditation

Full credit for rune build system goes to the original author: 'dalapierre / David' - [https://github.com/dalapierre/rune.git](https://github.com/dalapierre/rune.git)

## AI Disclosure

AI has been used at times to generate some code, mostly in areas that the author had no interest in, such as much of the build system and the TOML serializer.
Other AI usage is mostly for documentation, and for planning, and asking questions about possible features, or how to implement some code. Everything else is written by the author.

## License

See the LICENSE file for the LSA (License Selection Agreement). Bifrost provides two options for licensing:

1. Commercial Engine License ("CEL")
2. Open Community Game License ("OCGL")

- **TLDR**: Commercial games can be freely made with Bifrost, but both licenses strictly restrict the monitization methods of the product in ways that are not anti-consumer. Ie: Box-cost, DLC and subscriptions are permitted, but **in-game monetization methods are strictly prohibited.**
- The OCGL is a license for open source projects. It allows you to use Bifrost in your open source projects, but you cannot monetize them outside of community donation sources. This is designed for protecting long-term open-source projects.

## Contributing

Contributions are welcome! If you'd like to contribute to the Bifrost Engine, please read this first:

1. For small targeted fixes, feel free to open a pull request.
2. For larger changes, please open an issue first to discuss the change.
3. If you would like to add a feature, feel free to create a Component (module/extension/plugin) first, share it, and let others know. It's a great way to get feedback and ideas and to test whether or not this should be implemented in the core engine or as a core component.

- Features need to be unit tested, regressions to current implementations will not be accepted unless the added feature justifies the change.
- Pull requests should be human reviewed prior to submission. Completely AI generated PRs will be denied. - This isnt to say that I am against AI usage, but that every line of code should be reviewed by a human.
