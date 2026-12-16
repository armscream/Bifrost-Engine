
package Engine

import "core:fmt"
import "core:os"
import "core:path/filepath"

import Core ".."


@(private)
engine_boot_load_map :: proc() {
	root := Core.engine_get_asset_root()
	if len(root) == 0 do root = "../import"

	env_path := os.get_env("BF_MAP_PATH", context.allocator)
	defer delete(env_path)

	bmap_path: string
	map_name: string
	if len(env_path) > 0 {
		bmap_path = env_path
		map_name = filepath.stem(filepath.base(env_path))
	} else {
		map_name = Core.engine_get_startup_map()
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
	handle := Core.engine_load_bmap(bmap_path, map_name)
	if handle == Core.MAP_DB_HANDLE_INVALID {
		fmt.println("[Engine] engine_load_bmap failed")
		return
	}
	fmt.println("[Engine] loaded ", bmap_path, " handle=", handle)
	engine_mount_map_terrain()
}

@(private)
engine_mount_map_terrain :: proc() {
	if !Core.engine_map_mount_renderer_terrain() do return
	info: Core.Map_DB_Terrain_Info
	if Core.engine_mapdb_terrain_info(&info) {
		fmt.printfln(
			"[Engine] mounted map terrain: %d cells, cell %.2f m",
			info.cells, info.cell_size,
		)
	}
}
