// Shared embedded preview helpers for the Animation and Rig graph panels and
// the Animation Player panel. A preview owns one Preview_Actor and one
// Preview_Viewport; the panel embeds the viewport's external UI texture in a
// CalcUI texture rect and orbits the viewport camera from pointer input.

package BF_Editor_Anim

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import formats "../../Shared/Asset_Formats"

ANIM_PREVIEW :: struct {
	actor:           CoreEditor.Preview_Actor_Handle,
	viewport:        CoreEditor.Preview_Viewport_Handle,
	widget:          u64,
	texture:         u32,
	applied_texture: u32,
	width:           u32,
	height:          u32,
	applied_width:   u32,
	applied_height:  u32,
	yaw:             f32,
	pitch:           f32,
	distance:        f32,
	min_distance:    f32,
	max_distance:    f32,
	near_plane:      f32,
	far_plane:       f32,
	target:          [3]f32,
	dragging:        bool,
	last_x:          f32,
	last_y:          f32,
	camera_dirty:    bool,
	tried_create:    bool,
	skeleton_source: string,
	actor_dirty:     bool,
}

@(private)
anim_asset_root :: proc() -> string {
	return EXT.asset_root
}

@(private)
anim_asset_root_resolve :: proc() {
	if len(EXT.asset_root) > 0 {
		delete(EXT.asset_root, EXT.allocator)
		EXT.asset_root = ""
	}
	if EXT.settings != nil && len(EXT.settings.asset_root_absolute) > 0 &&
	   os.is_directory(EXT.settings.asset_root_absolute) {
		EXT.asset_root = strings.clone(EXT.settings.asset_root_absolute, EXT.allocator)
		return
	}
	root, ok := anim_project_root(context.temp_allocator)
	if !ok do return
	candidates := [?]string{
		"import",
		"bin/Debug/import",
		"bin/Release/import",
		"assets",
	}
	for sub in candidates {
		path, err := filepath.join({root, sub}, context.temp_allocator)
		if err == nil && os.is_directory(path) {
			EXT.asset_root = strings.clone(path, EXT.allocator)
			return
		}
	}
}

// anim_asset_relative_source converts a project/absolute path inside the asset
// root into the asset-relative source form the preview actor/asset DB expects.
@(private)
anim_asset_relative_source :: proc(
	path: string,
	allocator := context.allocator,
) -> (string, bool) {
	if len(path) == 0 do return "", false
	root := anim_asset_root()
	if len(root) == 0 do return "", false
	rel, rel_err := filepath.rel(root, path, allocator)
	if rel_err != nil do return "", false
	if len(rel) == 0 || strings.has_prefix(rel, "..") || filepath.is_abs(rel) {
		if len(rel) > 0 do delete(rel, allocator)
		return "", false
	}
	normalized := strings.builder_make(allocator)
	for i in 0 ..< len(rel) {
		ch := rel[i]
		if ch == '\\' do strings.write_byte(&normalized, '/')
		else do strings.write_byte(&normalized, ch)
	}
	delete(rel, allocator)
	return strings.to_string(normalized), true
}

@(private)
anim_strip_extension :: proc(name: string) -> string {
	for i := len(name) - 1; i >= 0; i -= 1 {
		if name[i] == '.' do return name[:i]
		if name[i] == '/' || name[i] == '\\' do break
	}
	return name
}

@(private)
anim_default_model_source :: proc(allocator := context.temp_allocator) -> string {
	root := anim_asset_root()
	if len(root) == 0 do return ""
	preferred := [?]string{
		"models/Mesh.bmodel",
		"models/Ch36_nonPBR_m0.bmodel",
	}
	for rel in preferred {
		path, err := filepath.join({root, rel}, context.temp_allocator)
		if err == nil && os.exists(path) do return rel
	}
	dir, err := filepath.join({root, "models"}, context.temp_allocator)
	if err != nil do return ""
	entries, read_err := os.read_directory_by_path(dir, -1, allocator)
	if read_err != nil do return ""
	defer {
		for entry in entries do os.file_info_delete(entry, allocator)
		delete(entries, allocator)
	}
	for entry in entries {
		if entry.type != .Regular do continue
		if !strings.equal_fold(filepath.ext(entry.name), ".bmodel") do continue
		return strings.clone(fmt.tprintf("models/%s", entry.name), allocator)
	}
	return ""
}

// anim_model_for_skeleton finds a cooked .bmodel whose embedded skeleton
// matches the graph's skeleton binding, so the preview mesh and skin joint
// indices come from the same rig. Falls back to the default model when the
// binding is empty or no model names that skeleton.
@(private)
anim_model_for_skeleton :: proc(
	skeleton_rel: string,
	allocator := context.temp_allocator,
) -> string {
	if len(skeleton_rel) == 0 do return anim_default_model_source(allocator)
	root := anim_asset_root()
	if len(root) == 0 do return anim_default_model_source(allocator)
	dir, dir_err := filepath.join({root, "models"}, context.temp_allocator)
	if dir_err != nil do return anim_default_model_source(allocator)
	entries, read_err := os.read_directory_by_path(dir, -1, context.temp_allocator)
	if read_err != nil do return anim_default_model_source(allocator)
	for entry in entries {
		if entry.type != .Regular || !strings.equal_fold(filepath.ext(entry.name), ".bmodel") do continue
		path, path_err := filepath.join({dir, entry.name}, context.temp_allocator)
		if path_err != nil do continue
		data, file_err := os.read_entire_file(path, context.temp_allocator)
		if file_err != nil do continue
		view, parsed := formats.bmodel_view_parse(data, context.temp_allocator)
		if !parsed do continue
		source := formats.bmodel_skeleton_source(&view, 0)
		matched := strings.equal_fold(source, skeleton_rel)
		formats.bmodel_view_destroy(&view)
		if matched do return strings.clone(fmt.tprintf("models/%s", entry.name), allocator)
	}
	return anim_default_model_source(allocator)
}

@(private)
anim_add_unique_string :: proc(list: ^[dynamic]string, value: string) {
	if len(value) == 0 do return
	for existing in list^ {
		if strings.equal_fold(existing, value) do return
	}
	append(list, strings.clone(value, EXT.allocator))
}

// anim_collect_clip_names gathers clip names from the asset-root animations
// directory and the engine asset database so the player and validation work
// even before the animation loader has interned a clip.
@(private)
anim_collect_clip_names :: proc() -> [dynamic]string {
	out := make([dynamic]string, 0, 8, EXT.allocator)
	root := anim_asset_root()
	if len(root) > 0 {
		dir, err := filepath.join({root, "animations"}, context.temp_allocator)
		if err == nil {
			if entries, read_err := os.read_directory_by_path(dir, -1, EXT.allocator); read_err == nil {
				for entry in entries {
					if entry.type == .Regular && strings.equal_fold(filepath.ext(entry.name), ".bANIM") {
						anim_add_unique_string(&out, anim_strip_extension(entry.name))
					}
					os.file_info_delete(entry, EXT.allocator)
				}
				delete(entries, EXT.allocator)
			}
		}
	}
	if db := EXT.asset_db; Core.asset_db_is_valid(db) {
		for &record in db.records {
			if record.type != .Animation do continue
			base := filepath.base(record.source)
			if len(base) > 0 do anim_add_unique_string(&out, anim_strip_extension(base))
		}
	}
	slice.sort_by(out[:], proc(a, b: string) -> bool {
		return strings.compare(a, b) < 0
	})
	return out
}

@(private)
anim_free_strings :: proc(list: ^[dynamic]string) {
	for value in list^ do if len(value) > 0 do delete(value, EXT.allocator)
	delete(list^)
	list^ = {}
}

@(private)
anim_clip_source_path :: proc(clip_name: string, allocator := context.temp_allocator) -> string {
	root := anim_asset_root()
	if len(root) == 0 || len(clip_name) == 0 do return ""
	if db := EXT.asset_db; Core.asset_db_is_valid(db) {
		for &record in db.records {
			if record.type != .Animation do continue
			base := filepath.base(record.source)
			if strings.equal_fold(anim_strip_extension(base), clip_name) {
				path, err := filepath.join({root, record.source}, allocator)
				if err == nil && os.exists(path) do return path
			}
		}
	}
	dir, err := filepath.join({root, "animations"}, context.temp_allocator)
	if err != nil do return ""
	file := fmt.tprintf("%s.bANIM", clip_name)
	path, join_err := filepath.join({dir, file}, allocator)
	if join_err == nil && os.exists(path) do return path
	return ""
}

@(private)
anim_clip_duration :: proc(clip_name: string) -> f32 {
	path := anim_clip_source_path(clip_name, context.temp_allocator)
	if len(path) == 0 do return 1
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return 1
	view, ok := formats.banim_view_parse(data, context.temp_allocator)
	if !ok do return 1
	defer formats.banim_view_destroy(&view)
	return max(view.header.duration, 0.01)
}

// anim_find_skeleton_path resolves a skeleton metadata string to a .bSK file
// under the asset root (or project root for explicit relative paths).
@(private)
anim_find_skeleton_path :: proc(meta: string, allocator := context.temp_allocator) -> string {
	if len(meta) == 0 do return ""
	if os.exists(meta) do return meta
	root := anim_asset_root()
	if len(root) > 0 {
		candidate_list := [?]string{
			meta,
			fmt.tprintf("skeletons/%s", meta),
		}
		for rel in candidate_list {
			if path, err := filepath.join({root, rel}, context.temp_allocator); err == nil && os.exists(path) {
				return strings.clone(path, allocator)
			}
		}
		if !strings.equal_fold(filepath.ext(meta), ".bSK") {
			for rel in ([]string{fmt.tprintf("skeletons/%s.bSK", meta), fmt.tprintf("%s.bSK", meta)}) {
				if path, err := filepath.join({root, rel}, context.temp_allocator); err == nil && os.exists(path) {
					return strings.clone(path, allocator)
				}
			}
		}
		// Fall back to a case-insensitive directory scan.
		dir, err := filepath.join({root, "skeletons"}, context.temp_allocator)
		if err == nil {
			base := filepath.base(meta)
			if !strings.equal_fold(filepath.ext(base), ".bSK") do base = fmt.tprintf("%s.bSK", base)
			if entries, read_err := os.read_directory_by_path(dir, -1, allocator); read_err == nil {
				found := ""
				for entry in entries {
					if entry.type == .Regular && strings.equal_fold(entry.name, base) {
						if path, join_err := filepath.join({dir, entry.name}, allocator); join_err == nil {
							found = path
						}
					}
					os.file_info_delete(entry, allocator)
				}
				delete(entries, allocator)
				if len(found) > 0 do return found
			}
		}
	}
	project_root, ok := anim_project_root(context.temp_allocator)
	if ok {
		if path, err := filepath.join({project_root, meta}, allocator); err == nil && os.exists(path) {
			return path
		}
	}
	return ""
}

// --- preview lifecycle -----------------------------------------------------

@(private)
anim_preview_init :: proc(preview: ^ANIM_PREVIEW, widget: u64) {
	preview^ = ANIM_PREVIEW {
		widget       = widget,
		yaw          = 0.6,
		pitch        = 0.25,
		distance     = 3.6,
		min_distance = 0.5,
		max_distance = 40,
		near_plane   = 0.05,
		far_plane    = 200,
		target       = {0, 1.0, 0},
		camera_dirty = true,
	}
}

@(private)
anim_preview_destroy :: proc(preview: ^ANIM_PREVIEW) {
	if preview == nil do return
	w := EXT.widgets
	if w != nil && w.texture_unregister_external != nil && preview.texture != 0 && EXT.ui_ctx != nil {
		w.texture_unregister_external(w.instance, EXT.ui_ctx, preview.texture)
	}
	if preview.viewport != CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID {
		CoreEditor.engine_preview_viewport_destroy(preview.viewport)
	}
	if preview.actor != CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID {
		CoreEditor.engine_preview_actor_destroy(preview.actor)
	}
	if len(preview.skeleton_source) > 0 do delete(preview.skeleton_source, EXT.allocator)
	preview^ = {}
}

@(private)
anim_preview_identity_transform :: proc() -> [16]f32 {
	return {
		1, 0, 0, 0,
		0, 1, 0, 0,
		0, 0, 1, 0,
		0, 0, 0, 1,
	}
}

// anim_preview_fit_bounds frames the actor from its world bounds, scaling the
// orbit limits and clip planes to the model's units (cooked meshes can be any
// size, so a fixed distance/near/far would clip or bury the camera).
@(private)
anim_preview_fit_bounds :: proc(preview: ^ANIM_PREVIEW, lo, hi: [3]f32) {
	preview.target = {
		(lo[0] + hi[0]) * 0.5,
		(lo[1] + hi[1]) * 0.5,
		(lo[2] + hi[2]) * 0.5,
	}
	extent := max(max(hi[0] - lo[0], hi[1] - lo[1]), hi[2] - lo[2])
	if extent <= 0.01 || extent >= 1e6 do extent = 2
	preview.distance = clamp(extent * 1.9, 0.5, 1e6)
	preview.min_distance = max(extent * 0.15, 0.05)
	preview.max_distance = max(extent * 12.0, preview.min_distance * 4)
	preview.near_plane = max(extent * 0.005, 0.01)
	preview.far_plane = max(preview.distance + extent * 4.0, 100)
}

// anim_preview_set_skeleton drives the preview actor skeleton from the graph's
// skeleton binding when that binding resolves inside the asset root. An empty
// or external binding falls back to the model's embedded skeleton.
@(private)
anim_preview_set_skeleton :: proc(preview: ^ANIM_PREVIEW, meta: string) {
	if preview == nil do return
	desired := ""
	if len(meta) > 0 {
		if path := anim_find_skeleton_path(meta, context.temp_allocator); len(path) > 0 {
			if rel, ok := anim_asset_relative_source(path, context.temp_allocator); ok {
				desired = rel
			}
		}
	}
	if strings.equal_fold(preview.skeleton_source, desired) do return
	anim_string_own(&preview.skeleton_source, desired, EXT.allocator)
	preview.actor_dirty = true
}

@(private)
anim_preview_ensure :: proc(preview: ^ANIM_PREVIEW) -> bool {
	if preview.actor != CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID &&
	   preview.viewport != CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID {
		return true
	}
	preview.tried_create = true

	if preview.actor == CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID {
		model := anim_model_for_skeleton(preview.skeleton_source, context.temp_allocator)
		if len(model) == 0 do return false
		actor_desc := CoreEditor.Preview_Actor_Desc {
			model_source    = model,
			skeleton_source = preview.skeleton_source,
			transform       = anim_preview_identity_transform(),
			visible         = true,
		}
		preview.actor = CoreEditor.engine_preview_actor_create(&actor_desc)
		if preview.actor == CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID do return false
		preview.actor_dirty = false
		lo, hi: [3]f32
		if CoreEditor.engine_preview_actor_bounds(preview.actor, &lo, &hi) {
			anim_preview_fit_bounds(preview, lo, hi)
		}
		preview.camera_dirty = true
	}

	if preview.viewport == CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID {
		viewport_desc := CoreEditor.Preview_Viewport_Desc {
			actor        = preview.actor,
			width        = max(preview.width, 256),
			height       = max(preview.height, 256),
			visible      = false,
			clear_colour = {0.08, 0.09, 0.11, 1},
		}
		preview.viewport = CoreEditor.engine_preview_viewport_create(&viewport_desc)
		if preview.viewport == CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID {
			CoreEditor.engine_preview_actor_destroy(preview.actor)
			preview.actor = CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID
			return false
		}
		preview.width = max(preview.width, 256)
		preview.height = max(preview.height, 256)
		preview.texture = CoreEditor.engine_preview_viewport_texture_handle(preview.viewport)
		preview.applied_texture = 0
		preview.camera_dirty = true
	}
	return true
}

@(private)
anim_preview_submit_camera :: proc(preview: ^ANIM_PREVIEW) {
	if preview.viewport == CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID do return
	cp := f32(math.cos(f64(preview.pitch)))
	sp := f32(math.sin(f64(preview.pitch)))
	sy := f32(math.sin(f64(preview.yaw)))
	cy := f32(math.cos(f64(preview.yaw)))
	camera := CoreEditor.Preview_Viewport_Camera {
		position    = {
			preview.target[0] + preview.distance * cp * sy,
			preview.target[1] + preview.distance * sp,
			preview.target[2] + preview.distance * cp * cy,
		},
		target      = preview.target,
		up          = {0, 1, 0},
		fov_degrees = 45,
		near_plane  = preview.near_plane,
		far_plane   = preview.far_plane,
	}
	CoreEditor.engine_preview_viewport_set_camera(preview.viewport, &camera)
	preview.camera_dirty = false
}

@(private)
anim_preview_sync :: proc(preview: ^ANIM_PREVIEW, visible: bool) {
	if preview == nil do return
	if !visible {
		if preview.viewport != CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID {
			_ = CoreEditor.engine_preview_viewport_set_visible(preview.viewport, false)
		}
		preview.dragging = false
		return
	}
	if !anim_preview_ensure(preview) do return
	if preview.viewport == CoreEditor.PREVIEW_VIEWPORT_HANDLE_INVALID do return
	if preview.actor_dirty && preview.actor != CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID {
		model := anim_model_for_skeleton(preview.skeleton_source, context.temp_allocator)
		if len(model) > 0 {
			desc := CoreEditor.Preview_Actor_Desc {
				model_source    = model,
				skeleton_source = preview.skeleton_source,
				transform       = anim_preview_identity_transform(),
				visible         = true,
			}
			if CoreEditor.engine_preview_actor_update(preview.actor, &desc) {
				lo, hi: [3]f32
				if CoreEditor.engine_preview_actor_bounds(preview.actor, &lo, &hi) {
					anim_preview_fit_bounds(preview, lo, hi)
					preview.camera_dirty = true
				}
			}
		}
		preview.actor_dirty = false
	}

	w := EXT.widgets
	if w == nil || EXT.ui_ctx == nil do return

	rect: [4]f32
	have_rect := false
	if preview.widget != 0 && w.get_rect != nil {
		have_rect = w.get_rect(w.instance, EXT.ui_ctx, preview.widget, &rect[0])
	}
	if have_rect && rect[2] >= 1 && rect[3] >= 1 {
		new_w := u32(rect[2])
		new_h := u32(rect[3])
		if new_w != preview.width || new_h != preview.height {
			preview.width = new_w
			preview.height = new_h
			_ = CoreEditor.engine_preview_viewport_resize(preview.viewport, new_w, new_h)
		}
	} else {
		rect = {0, 0, f32(preview.width), f32(preview.height)}
	}

	texture := CoreEditor.engine_preview_viewport_texture_handle(preview.viewport)
	if texture != 0 do preview.texture = texture
	if preview.texture != 0 &&
	   (preview.applied_texture != preview.texture ||
	    preview.applied_width != preview.width || preview.applied_height != preview.height) {
		if w.texture_register_external != nil {
			_ = w.texture_register_external(
				w.instance, EXT.ui_ctx, preview.texture, i32(preview.width), i32(preview.height),
			)
		}
		if preview.widget != 0 && w.texture_rect_set_texture != nil {
			w.texture_rect_set_texture(w.instance, EXT.ui_ctx, preview.widget, preview.texture)
		}
		preview.applied_texture = preview.texture
		preview.applied_width = preview.width
		preview.applied_height = preview.height
	}
	_ = CoreEditor.engine_preview_viewport_set_visible(preview.viewport, true)

	if w.pointer_state == nil do return
	ptr := w.pointer_state(w.instance, EXT.ui_ctx)
	inside := ptr.known && ptr.x >= rect[0] && ptr.y >= rect[1] &&
		ptr.x <= rect[0] + rect[2] && ptr.y <= rect[1] + rect[3]
	if !preview.dragging && inside && ptr.down {
		preview.dragging = true
		preview.last_x = ptr.x
		preview.last_y = ptr.y
	}
	if preview.dragging {
		if ptr.down {
			dx := ptr.x - preview.last_x
			dy := ptr.y - preview.last_y
			preview.last_x = ptr.x
			preview.last_y = ptr.y
			if dx != 0 || dy != 0 {
				preview.yaw -= dx * 0.008
				preview.pitch = clamp(preview.pitch + dy * 0.008, -1.45, 1.45)
				preview.camera_dirty = true
			}
		} else {
			preview.dragging = false
		}
	}
	if inside && ptr.wheel != 0 {
		preview.distance = clamp(
			preview.distance * f32(math.exp(f64(-ptr.wheel * 0.12))),
			preview.min_distance,
			preview.max_distance,
		)
		preview.camera_dirty = true
	}
	if preview.camera_dirty do anim_preview_submit_camera(preview)
}

