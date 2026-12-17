# BF_Foliage

Editor-only foliage generator extension. It authors seed-local `.bspecies` presets under
`assets/foliage/species/` and cooks deterministic static/skeletal assets through
`Engine/src/Tools/asset_cook`.

## What leaves the tool

Only generated assets leave `BF_Foliage`:

- `foliage/models/<stem>.bmodel` + `foliage/meshes/<stem>.bmesh`
- `foliage/models/<stem>_trunk.bmodel` + `foliage/meshes/<stem>_trunk.bmesh`
  (split trunk/branch output)
- `foliage/models/<stem>_branch.bmodel` + `foliage/meshes/<stem>_branch.bmesh`
- `foliage/skeletons/<stem>.bSK` and `foliage/animations/<stem>.bANIM` for skeletal output
- material references used by those assets

All paths are relative to the project asset root. Species presets themselves never leave
the tool: they are not asset types, not stored in `.blevel`, and not known to PCG.

## Sockets and modular assets

Every generation builds a deterministic foliage socket catalog from the skeleton and leaf
anchors (`Sockets.odin`): `trunk_top` at terminal trunk segments, `branch_base` at the
first segment of a branch, `branch_tip` at terminal branches, `root_tip` at terminal roots
and `leaf_cluster` at every leaf anchor. Socket names are stable (`<kind>_<owner id>`) and
use a frame whose local +Y axis is the growth/forward direction. The preview panel can
draw these frames with the `Show socket frames` toggle.

`Foliage_Modular_Attachment` entries (`.bspecies` section 14, schema v3) bind an
asset-root-relative `.bmodel` to a socket kind (optionally filtered by exact socket name).
At generation/bake time the model's cooked `.bmesh` slots are decoded and instanced at
every matching socket; modular leaf geometry can replace procedural leaves (`replace_procedural`),
while branch/trunk/root attachments are additive. Modular vertices are skinned through
the socket's owner segment in skeletal output. A missing or malformed modular asset is
counted as a fallback (`Foliage_Generation_Stats.modular_fallback`) and leaves the
procedural geometry in place, so it never invalidates a species or a bake.

Baked `.bmodel` files also expose the socket catalog as named nodes (`BMODEL_NODES`,
written through `Cook_Model_Node`), split by output part for separate trunk/branch bakes.
Runtime named-socket attachment can therefore resolve a foliage socket on the baked model
directly (`engine_entity_attach_to_socket` / `Renderer_Service_ABI.socket_world_transform`).

Baked models carry an additive `.bmodel` `PROVENANCE` section (format section 8) recording
the tool/version, generator and species schema versions, output part, seed, source species
id and a hash of the resolved generation parameters. `foliage_verify_bake_outputs` checks
those records along with model/mesh/skeleton/clip dependency references and skeletal
runtime limits (8-bit joint indices, joint counts and skeleton-id agreement).

## PCG handoff

PCG distribution belongs to `BF_Editor_Level`, not to this extension.

1. Bake the species. Generated `.bmodel` assets are ordinary models; the editor's Asset
   Browser refresh is requested after a successful bake so they are discoverable.
2. Place the model manually, or let a PCG generator reference the generated asset by
   `Asset_ID` plus its persistent asset source (the same path every MapDB entity uses).
3. PCG decides where instances go. It has no concept of a species preset; if a species
   needs different variants, bake the variants as separate model assets (or use split
   trunk/branch reuse) and reference those assets.

See `Plans/foliage-generator-plan.md` for the full design and acceptance criteria.
