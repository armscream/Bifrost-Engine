// Engine/src/Core/engine_bootstrap.odin
//
// Engine-owned boot sequence shared by every game/headless build: load the
// configured startup map (or BF_MAP / BF_MAP_PATH override) and mount its tiled
// terrain. Projects no longer reimplement this.
//
// The editor build keeps managing its own levels and never calls this.

package Core

import "core:fmt"
import "core:os"
import "core:path/filepath"

// engine_current_map_name returns the stem of the currently loaded .bmap, or "".
// Game code uses it for per-map presentation (e.g. a showcase camera).
engine_current_map_name :: proc() -> string {
	path := engine_current_bmap_path()
	if len(path) == 0 do return ""
	return filepath.stem(filepath.base(path))
}

@(private)
engine_boot_load_map :: proc() {
	root := engine_get_asset_root()
	if len(root) == 0 do root = "../import"

	// Boot-map precedence:
	//   1. BF_MAP_PATH: a filesystem path, used verbatim (the editor hands its
	//      authored level to the play child this way).
	//   2. BF_MAP: a map name resolved as <asset_root>/maps/<name>.bmap.
	//   3. startup_map from project.toml, resolved the same way.
	env_path := os.get_env("BF_MAP_PATH", context.allocator)
	defer delete(env_path)

	bmap_path: string
	map_name: string
	if len(env_path) > 0 {
		bmap_path = env_path
		map_name = filepath.stem(filepath.base(env_path))
	} else {
		map_name = engine_get_startup_map()
		env_map := os.get_env("BF_MAP", context.allocator)
		defer delete(env_map)
		if len(env_map) > 0 do map_name = env_map
		if len(map_name) == 0 {
			fmt.println("[Engine] no startup map configured; skipping auto-load")
			return
		}
		bmap_path = fmt.tprintf("%s/maps/%s.bmap", root, map_name)
	}

	if !os.exists(bmap_path) {
		fmt.println("[Engine] no bmap at ", bmap_path, "; skipping auto-load")
		return
	}
	handle := engine_load_bmap(bmap_path, map_name)
	if handle == MAP_DB_HANDLE_INVALID {
		fmt.println("[Engine] engine_load_bmap failed")
		return
	}
	fmt.println("[Engine] loaded ", bmap_path, " handle=", handle)
	engine_mount_map_terrain()
}

// engine_mount_map_terrain publishes the loaded map's tiled terrain source to
// the renderer. A flat/no-terrain map is a no-op; a headless build has no
// renderer service, so the call also no-ops.
@(private)
engine_mount_map_terrain :: proc() {
	if !engine_mapdb_has_map() do return
	src: Terrain_Source_Desc
	if !engine_mapdb_terrain_source(&src) do return
	desc := Terrain_Mesh_Desc {
		cell_size = src.cell_size,
		origin    = src.origin,
		source    = &src,
	}
	if engine_renderer_terrain_mesh_set_at(0, &desc) {
		fmt.printfln(
			"[Engine] mounted tiled terrain: %d cells, %d mips, cell %.2f m",
			src.cells, src.mip_count, src.cell_size,
		)
	}
}
