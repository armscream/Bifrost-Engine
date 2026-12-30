// Engine/src/Core/Editor/editor_shared.odin
//
// Compile-time helpers shared by BF_Editor and editor extensions. They cover
// the boilerplate every extension used to copy: string conversion, service
// lookup, project/asset path resolution, file-dialog requests and atomic text
// writes. None of these cross a DLL boundary through a vtable; each consumer
// compiles the same source against the host-owned service registry.
package Editor

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

import Core ".."

// Target_Decl mirrors the manifest target entry. rbs parses the TARGETS
// literal by field name, so extensions share this shape.
Target_Decl :: struct {
	module:          string,
	min_version:     Core.Version,
	max_version:     Core.Version,
	has_min_version: bool,
	has_max_version: bool,
}

editor_string :: proc(text: string) -> Editor_String {
	return Editor_String{data = raw_data(text), len = u32(len(text))}
}

editor_service_registry :: proc(ctx: ^Core.Lib_Context) -> ^Core.Service_Registry {
	if ctx == nil do return nil
	raw := Core.lib_context_query(
		ctx,
		Core.CORE_LIB_INTERFACE_SERVICE_REGISTRY,
		Core.SERVICE_REGISTRY_API_VERSION,
	)
	if raw == nil do return nil
	return cast(^Core.Service_Registry)raw
}

editor_find_service :: proc(reg: ^Core.Service_Registry, name: string) -> rawptr {
	if reg == nil do return nil
	if handle, found := Core.service_find(reg, name); found {
		return Core.service_get(reg, handle)
	}
	return nil
}

editor_lookup_service :: proc(ctx: ^Core.Lib_Context, name: string) -> rawptr {
	return editor_find_service(editor_service_registry(ctx), name)
}

// editor_project_root resolves the project directory two levels above the
// executable (bin/<profile>/exe). The returned string is owned by `allocator`.
editor_project_root :: proc(allocator := context.allocator) -> (string, bool) {
	exe_dir, dir_err := os.get_executable_directory(allocator)
	if dir_err != nil do return "", false
	defer delete(exe_dir, allocator)
	root, root_err := filepath.join({exe_dir, "..", ".."}, allocator)
	if root_err != nil do return "", false
	cleaned, clean_err := filepath.clean(root, allocator)
	if clean_err != nil do return root, true
	delete(root, allocator)
	return cleaned, true
}

// editor_resolve_asset_root returns the owned absolute asset directory. It
// prefers the configured absolute root and otherwise probes the conventional
// project asset folders.
editor_resolve_asset_root :: proc(
	settings: ^Core.Project_Settings,
	allocator := context.allocator,
) -> string {
	if settings != nil && len(settings.asset_root_absolute) > 0 &&
	   os.is_directory(settings.asset_root_absolute) {
		return strings.clone(settings.asset_root_absolute, allocator)
	}
	root, ok := editor_project_root(context.temp_allocator)
	if !ok do return ""
	candidates := [?]string{"import", "bin/Debug/import", "bin/Release/import", "assets"}
	for sub in candidates {
		path, err := filepath.join({root, sub}, context.temp_allocator)
		if err == nil && os.is_directory(path) {
			return strings.clone(path, allocator)
		}
	}
	return ""
}

// editor_asset_relative turns an absolute path inside `asset_root` into a
// forward-slash relative source path. The returned string is owned.
editor_asset_relative :: proc(
	asset_root, path: string,
	allocator := context.allocator,
) -> (string, bool) {
	if len(asset_root) == 0 || len(path) == 0 do return "", false
	rel, rel_err := filepath.rel(asset_root, path, allocator)
	if rel_err != nil do return "", false
	if len(rel) == 0 || strings.has_prefix(rel, "..") || filepath.is_abs(rel) {
		if len(rel) > 0 do delete(rel, allocator)
		return "", false
	}
	out, allocated := strings.replace_all(rel, "\\", "/", allocator)
	if allocated do delete(rel, allocator)
	return out, true
}

// editor_graph_asset_path resolves `file` under the project's
// assets/graphs/<subdir> folder. The returned string is owned.
editor_graph_asset_path :: proc(
	subdir, file: string,
	allocator := context.allocator,
) -> string {
	root, ok := editor_project_root(allocator)
	if !ok do return ""
	defer delete(root, allocator)
	dir, dir_err := filepath.join({root, "assets", "graphs", subdir}, allocator)
	if dir_err != nil do return ""
	defer delete(dir, allocator)
	path, path_err := filepath.join({dir, file}, allocator)
	if path_err != nil do return ""
	return path
}

// editor_file_dialog_location matches or falls back to the project root, using
// the temp allocator so callers can pass the result straight to a request.
editor_file_dialog_location :: proc(subdir: string) -> cstring {
	root, ok := editor_project_root(context.temp_allocator)
	if !ok do return nil
	if len(subdir) > 0 {
		if dir, join_err := filepath.join({root, subdir}, context.temp_allocator);
		   join_err == nil && os.is_directory(dir) {
			return strings.clone_to_cstring(dir, context.temp_allocator)
		}
	}
	return strings.clone_to_cstring(root, context.temp_allocator)
}

Editor_File_Dialog_Error :: enum u8 {
	None,
	Service_Unavailable,
	Busy,
}

// editor_dialog_id derives a stable completion id from a descriptive dialog
// key, replacing hand-written magic constants. The high bit keeps IDs clear of
// small editor-internal completion values.
editor_dialog_id :: proc(key: string) -> u64 {
	h := u64(0xcbf29ce484222325)
	for i in 0 ..< len(key) {
		h ~= u64(key[i])
		h *= u64(0x100000001b3)
	}
	return h | u64(0x8000_0000_0000_0000)
}

editor_file_dialog_request :: proc(
	dialogs: ^File_Dialog_Service_ABI,
	completion: u64,
	filters: []File_Dialog_Filter,
	location: cstring,
	kind := File_Dialog_Kind.Open,
	allow_multiple := false,
) -> Editor_File_Dialog_Error {
	if dialogs == nil || dialogs.request == nil do return .Service_Unavailable
	filters_ptr: [^]File_Dialog_Filter
	if len(filters) > 0 do filters_ptr = raw_data(filters)
	req := File_Dialog_Request {
		kind             = kind,
		completion       = completion,
		filters          = filters_ptr,
		filter_count     = u32(len(filters)),
		default_location = location,
		allow_multiple   = allow_multiple,
	}
	if !dialogs.request(dialogs.instance, &req) do return .Busy
	return .None
}

editor_file_dialog_error_text :: proc(err: Editor_File_Dialog_Error) -> string {
	switch err {
	case .None:                return ""
	case .Service_Unavailable: return "the file dialog service is unavailable"
	case .Busy:                return "the file dialog is busy; try again"
	}
	return ""
}

// editor_write_text_atomic writes `text` through a sibling temp file and
// rename so an interrupted save never truncates an existing graph/document.
// The returned status message is formatted on the temp allocator for direct
// display; the boolean reports whether the write succeeded.
editor_write_text_atomic :: proc(path, text, what: string) -> (ok: bool, status: string) {
	if len(path) == 0 do return false, "Could not write the file."
	if dir := filepath.dir(path); len(dir) > 0 {
		if mk_err := os.make_directory_all(dir); mk_err != nil {
			return false, fmt.tprintf("Could not create %s.", dir)
		}
	}
	tmp := fmt.tprintf("%s.tmp", path)
	if write_err := os.write_entire_file(tmp, transmute([]byte)text); write_err != nil {
		_ = os.remove(tmp)
		return false, fmt.tprintf("Could not write the %s.", what)
	}
	if rename_err := os.rename(tmp, path); rename_err != nil {
		_ = os.remove(tmp)
		return false, fmt.tprintf("Could not write the %s.", what)
	}
	return true, fmt.tprintf("Saved %s.", filepath.base(path))
}

// editor_add_tool builds Editor_Tool_Desc and publishes it through the
// extension point so extensions stop hand-building the descriptor.
editor_add_tool :: proc(
	ep: ^Editor_Extension_Point,
	key, title, menu: string,
	dock: Editor_Dock,
	default_on: bool,
	min_width: f32,
	build: Editor_Tool_Build,
	user: rawptr,
	tab_host := "",
) -> u64 {
	if ep == nil || ep.add_tool == nil do return 0
	desc := Editor_Tool_Desc {
		key        = editor_string(key),
		title      = editor_string(title),
		menu_label = editor_string(menu),
		dock       = dock,
		default_on = default_on,
		min_width  = min_width,
		build      = build,
		user       = user,
	}
	if len(tab_host) > 0 && ep.api_version >= 31 {
		desc.tab_host = editor_string(tab_host)
	}
	return ep.add_tool(ep, &desc)
}

// editor_tab_ref builds a workspace tab reference for the current call. The
// strings are borrowed until the add_workspace call returns.
editor_tab_ref :: proc(host_key: string, tab_key := "", tab_index := i32(-1)) -> Editor_Tab_Ref {
	ref := Editor_Tab_Ref{tab_index = tab_index}
	if len(host_key) > 0 do ref.host_key = editor_string(host_key)
	if len(tab_key) > 0 do ref.tab_key = editor_string(tab_key)
	return ref
}

// editor_add_workspace publishes a tab workspace through the extension point.
// `viewports` are center tool keys; an empty string is the Viewport tab.
editor_add_workspace :: proc(
	ep: ^Editor_Extension_Point,
	triggers: []Editor_Tab_Ref,
	viewports: []string,
	side_tabs: []Editor_Tab_Ref,
) -> u64 {
	if ep == nil || ep.add_workspace == nil || ep.api_version < 34 do return 0
	if len(triggers) == 0 do return 0
	viewport_refs: [4]Editor_String
	count := min(len(viewports), len(viewport_refs))
	for i in 0 ..< count do viewport_refs[i] = editor_string(viewports[i])
	desc := Editor_Workspace_Desc {
		triggers       = raw_data(triggers),
		trigger_count  = u32(len(triggers)),
		viewports      = count > 0 ? raw_data(viewport_refs[:count]) : nil,
		viewport_count = u32(count),
		side_tabs      = len(side_tabs) > 0 ? raw_data(side_tabs) : nil,
		side_tab_count = u32(len(side_tabs)),
	}
	return ep.add_workspace(ep, &desc)
}

// editor_push_external_command wraps the extension-point bridge so callers
// only provide the command semantics. `owner` is the extension identity passed
// to drop_external_commands; `user` is the command payload handed to callbacks.
editor_push_external_command :: proc(
	ep: ^Editor_Extension_Point,
	owner, user: rawptr,
	label: string,
	apply: Editor_External_Command_Apply,
	revert: Editor_External_Command_Apply,
	drop: Editor_External_Command_Drop,
) -> bool {
	if ep == nil || ep.push_external_command == nil || user == nil do return false
	desc := Editor_External_Command {
		owner  = owner,
		user   = user,
		label  = editor_string(label),
		apply  = apply,
		revert = revert,
		drop   = drop,
	}
	return ep.push_external_command(ep.instance, &desc)
}
