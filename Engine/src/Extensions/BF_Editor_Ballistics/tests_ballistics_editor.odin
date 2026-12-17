// Engine/src/Extensions/BF_Editor_Ballistics/tests_ballistics_editor.odin
//
// Integration coverage for BF_Editor_Ballistics: document load/save, undo,
// panel tuning through a lightweight fake widget service, test range traces
// against the real physics module, armor material edits, spread preview,
// explosions/fragments, telemetry and overlay visualization.

package BF_Editor_Ballistics

import "base:runtime"
import "core:os"
import "core:strings"
import "core:testing"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"
import Physics "../../Modules/BF_Box3D_Physics"
import Ballistics "../../Plugins/BF_Ballistics"
import formats "../../Shared/Asset_Formats"
import mth "../../Core/BF_Math"

@(private)
EDITOR_TEST_WIDGET_MAX :: 512

@(private)
Fake_Kind :: enum u8 {
	Layout,
	Label,
	Button,
	Check,
	Text_Box,
	Combo,
}

@(private)
Fake_Widget :: struct {
	kind:     Fake_Kind,
	text:     [512]u8,
	text_len: int,
	checked:  bool,
	selected: i32,
	pressed:  CoreUI.UI_Widget_Pressed,
	user:     rawptr,
}

@(private)
Editor_Test_Env :: struct {
	widgets:         [EDITOR_TEST_WIDGET_MAX]Fake_Widget,
	widget_count:    int,
	widget_service:  CoreUI.UI_Widget_Service,
	renderer:        Core.Renderer_Service_ABI,
	ep:              CoreEditor.Editor_Extension_Point,
	commands:        [dynamic]CoreEditor.Editor_External_Command,
	registry:        Core.Service_Registry,
	physics_service: Physics.Physics_Service,
	ballistics_service: Ballistics.Ballistics_Service,
	asset_db:        Core.Asset_DB,
	overlay_set_calls:   int,
	overlay_clear_calls: int,
	viewport_active: bool,
}

@(private)
fake_widget_add :: proc(kind: Fake_Kind, text: []u8, checked := false, selected := i32(0)) -> u64 {
	state := EDITOR_TEST_ENV
	if state == nil do return 0
	if state.widget_count >= EDITOR_TEST_WIDGET_MAX do return 0
	idx := state.widget_count
	state.widget_count += 1
	w := &state.widgets[idx]
	w^ = {}
	w.kind = kind
	n := min(len(text), len(w.text) - 1)
	if n > 0 do copy(w.text[:n], text[:n])
	w.text_len = n
	w.checked = checked
	w.selected = selected
	return u64(idx + 1)
}

@(private)
EDITOR_TEST_ENV: ^Editor_Test_Env

@(private)
fake_make_label :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	offsets: [4]f32, text: [^]u8, text_len: u32, style: ^CoreUI.UI_Widget_Style) -> u64 {
	_ = instance; _ = ctx_raw; _ = parent; _ = name; _ = name_len; _ = offsets; _ = style
	return fake_widget_add(.Label, text[:text_len])
}

@(private)
fake_make_button :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	offsets: [4]f32, text: [^]u8, text_len: u32, style: ^CoreUI.UI_Widget_Style,
	on_pressed: CoreUI.UI_Widget_Pressed, user: rawptr) -> u64 {
	_ = instance; _ = ctx_raw; _ = parent; _ = name; _ = name_len; _ = offsets; _ = style
	id := fake_widget_add(.Button, text[:text_len])
	if id > 0 {
		w := &EDITOR_TEST_ENV.widgets[id - 1]
		w.pressed = on_pressed
		w.user = user
	}
	return id
}

@(private)
fake_make_check_box :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	offsets: [4]f32, text: [^]u8, text_len: u32, style: ^CoreUI.UI_Widget_Style, on: bool) -> u64 {
	_ = instance; _ = ctx_raw; _ = parent; _ = name; _ = name_len; _ = offsets; _ = style
	return fake_widget_add(.Check, text[:text_len], on)
}

@(private)
fake_make_text_box :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	offsets: [4]f32, text: [^]u8, text_len: u32, style: ^CoreUI.UI_Widget_Style, max_length: i32) -> u64 {
	_ = instance; _ = ctx_raw; _ = parent; _ = name; _ = name_len; _ = offsets; _ = style; _ = max_length
	return fake_widget_add(.Text_Box, text[:text_len])
}

@(private)
fake_make_combo_box :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	offsets: [4]f32, style: ^CoreUI.UI_Widget_Style, items: [^]CoreUI.UI_Widget_String,
	item_count: u32, selected: i32) -> u64 {
	_ = instance; _ = ctx_raw; _ = parent; _ = name; _ = name_len; _ = offsets; _ = style
	_ = items; _ = item_count
	return fake_widget_add(.Combo, nil, false, selected)
}

@(private)
fake_make_layout :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	style: ^CoreUI.UI_Widget_Style) -> u64 {
	_ = instance; _ = ctx_raw; _ = parent; _ = name; _ = name_len; _ = style
	return fake_widget_add(.Layout, nil)
}

@(private)
fake_make_scroll :: proc(instance: rawptr, ctx_raw: rawptr, parent: u64, name: [^]u8, name_len: u32,
	offsets: [4]f32, style: ^CoreUI.UI_Widget_Style) -> u64 {
	_ = instance; _ = ctx_raw; _ = offsets; _ = style
	return fake_make_layout(instance, ctx_raw, parent, name, name_len, style)
}

@(private)
fake_set_text :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, text: [^]u8, text_len: u32) {
	_ = instance; _ = ctx_raw
	if widget == 0 || int(widget) > EDITOR_TEST_ENV.widget_count do return
	w := &EDITOR_TEST_ENV.widgets[widget - 1]
	n := min(int(text_len), len(w.text) - 1)
	if n > 0 do copy(w.text[:n], text[:n])
	w.text_len = n
}

@(private)
fake_get_text :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, out: [^]u8, capacity: u32) -> u32 {
	_ = instance; _ = ctx_raw
	if widget == 0 || int(widget) > EDITOR_TEST_ENV.widget_count do return 0
	w := &EDITOR_TEST_ENV.widgets[widget - 1]
	n := min(w.text_len, int(capacity))
	if n > 0 do copy(out[:n], w.text[:n])
	return u32(n)
}

@(private)
fake_get_checked :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool {
	_ = instance; _ = ctx_raw
	if widget == 0 || int(widget) > EDITOR_TEST_ENV.widget_count do return false
	return EDITOR_TEST_ENV.widgets[widget - 1].checked
}

@(private)
fake_set_checked :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, on: bool) {
	_ = instance; _ = ctx_raw
	if widget == 0 || int(widget) > EDITOR_TEST_ENV.widget_count do return
	EDITOR_TEST_ENV.widgets[widget - 1].checked = on
}

@(private)
fake_get_selected :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> i32 {
	_ = instance; _ = ctx_raw
	if widget == 0 || int(widget) > EDITOR_TEST_ENV.widget_count do return -1
	return EDITOR_TEST_ENV.widgets[widget - 1].selected
}

@(private)
fake_set_selected :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64, index: i32) {
	_ = instance; _ = ctx_raw
	if widget == 0 || int(widget) > EDITOR_TEST_ENV.widget_count do return
	EDITOR_TEST_ENV.widgets[widget - 1].selected = index
}

@(private)
fake_get_shown :: proc(instance: rawptr, ctx_raw: rawptr, widget: u64) -> bool {
	_ = instance; _ = ctx_raw; _ = widget
	return true
}

@(private)
fake_widget_service_init :: proc(env: ^Editor_Test_Env) -> CoreUI.UI_Widget_Service {
	env.widget_service = CoreUI.UI_Widget_Service {
		instance         = rawptr(env),
		make_label       = fake_make_label,
		make_button      = fake_make_button,
		make_check_box   = fake_make_check_box,
		make_text_box    = fake_make_text_box,
		make_combo_box   = fake_make_combo_box,
		make_vbox        = fake_make_layout,
		make_hbox        = fake_make_layout,
		make_scroll      = fake_make_scroll,
		set_text         = fake_set_text,
		get_text         = fake_get_text,
		get_checked      = fake_get_checked,
		set_checked      = fake_set_checked,
		get_selected     = fake_get_selected,
		set_selected     = fake_set_selected,
		get_shown        = fake_get_shown,
	}
	return env.widget_service
}

@(private)
fake_widget_find_button :: proc(env: ^Editor_Test_Env, label: string) -> u64 {
	for i in 0 ..< env.widget_count {
		w := &env.widgets[i]
		if w.kind != .Button do continue
		if doc_text(w.text[:], w.text_len) == label do return u64(i + 1)
	}
	return 0
}

@(private)
fake_widget_click :: proc(env: ^Editor_Test_Env, label: string) -> bool {
	id := fake_widget_find_button(env, label)
	if id == 0 do return false
	w := &env.widgets[id - 1]
	if w.pressed == nil do return false
	w.pressed(w.user, id)
	return true
}

@(private)
fake_renderer_overlay_set :: proc(layer: u32, vertices: [^]Core.Overlay_Line_Vertex, count: u32) -> bool {
	_ = layer; _ = vertices; _ = count
	if EDITOR_TEST_ENV != nil do EDITOR_TEST_ENV.overlay_set_calls += 1
	return true
}

@(private)
fake_renderer_overlay_clear :: proc(layer: u32) {
	_ = layer
	if EDITOR_TEST_ENV != nil do EDITOR_TEST_ENV.overlay_clear_calls += 1
}

@(private)
fake_ep_viewport_active :: proc "c" (instance: rawptr) -> bool {
	_ = instance
	if EDITOR_TEST_ENV != nil do return EDITOR_TEST_ENV.viewport_active
	return true
}

@(private)
fake_ep_push_command :: proc "c" (instance: rawptr, command: ^CoreEditor.Editor_External_Command) -> bool {
	context = runtime.default_context()
	_ = instance
	if EDITOR_TEST_ENV == nil || command == nil do return false
	append(&EDITOR_TEST_ENV.commands, command^)
	return true
}

@(private)
fake_ep_drop_commands :: proc "c" (instance: rawptr, owner: rawptr) {
	_ = instance
	if EDITOR_TEST_ENV == nil do return
	for cmd in EDITOR_TEST_ENV.commands {
		_ = owner
		_ = cmd
	}
}

@(private)
editor_test_env_init :: proc(t: ^testing.T) -> (env: ^Editor_Test_Env, ok: bool) {
	env = new(Editor_Test_Env, context.allocator)
	EDITOR_TEST_ENV = env
	env.viewport_active = true
	env.commands = make([dynamic]CoreEditor.Editor_External_Command, 0, 8, context.allocator)
	env.widget_service = fake_widget_service_init(env)
	env.renderer = Core.Renderer_Service_ABI {
		overlay_layer_lines_set   = fake_renderer_overlay_set,
		overlay_layer_lines_clear = fake_renderer_overlay_clear,
	}
	env.ep = CoreEditor.Editor_Extension_Point {
		instance          = rawptr(env),
		api_version       = CoreEditor.EDITOR_EXTENSION_POINT_VERSION,
		viewport_active   = fake_ep_viewport_active,
		push_external_command = fake_ep_push_command,
		drop_external_commands = fake_ep_drop_commands,
	}

	if !Physics.physics_world_init() {
		testing.fail_now(t, "physics world init")
	}
	if !Ballistics.ballistics_init() {
		testing.fail_now(t, "ballistics init")
	}
	if !Core.service_registry_init(&env.registry, context.allocator) {
		testing.fail_now(t, "registry init")
	}
	if !Core.asset_db_init(&env.asset_db, context.allocator) {
		testing.fail_now(t, "asset db init")
	}
	Ballistics.ballistics_set_asset_db(&env.asset_db)
	env.physics_service = Physics.physics_service_build()
	env.ballistics_service = Ballistics.ballistics_service_build()
	if _, reg_ok := Core.service_register(&env.registry, Core.INVALID_COMPONENT_HANDLE, Core.Service_Registration{
		name = Core.PHYSICS_SERVICE_NAME, instance = rawptr(&env.physics_service),
	}); !reg_ok {
		testing.fail_now(t, "register physics service")
	}
	if _, reg_ok := Core.service_register(&env.registry, Core.INVALID_COMPONENT_HANDLE, Core.Service_Registration{
		name = Core.BALLISTICS_SERVICE_NAME, instance = rawptr(&env.ballistics_service),
	}); !reg_ok {
		testing.fail_now(t, "register ballistics service")
	}
	Core.engine_sdk_bind_registry(&env.registry)

	EXT = {}
	EXT.allocator = context.allocator
	EXT.ep = &env.ep
	EXT.renderer = &env.renderer
	EXT.asset_db = &env.asset_db
	EXT.widgets = &env.widget_service
	editor_ballistics_reset_defaults()
	EXT.built = true
	EXT.overlay_enabled = true
	return env, true
}

@(private)
editor_test_env_destroy :: proc(env: ^Editor_Test_Env) {
	if env == nil do return
	editor_ballistics_range_deactivate()
	for i in 0 ..< env.widget_count do env.widgets[i] = {}
	env.widget_count = 0
	EXT.built = false
	EXT.widgets = nil
	if len(profile_doc_path(&EXT.profile_doc)) > 0 do _ = os.remove(profile_doc_path(&EXT.profile_doc))
	if len(material_doc_path(&EXT.material_doc)) > 0 do _ = os.remove(material_doc_path(&EXT.material_doc))
	for cmd in env.commands {
		if cmd.drop != nil do cmd.drop(cmd.user)
	}
	delete(env.commands)
	Ballistics.ballistics_set_asset_db(nil)
	Ballistics.ballistics_shutdown()
	Core.engine_sdk_bind_registry(nil)
	Core.service_registry_destroy(&env.registry)
	Core.asset_db_destroy(&env.asset_db)
	Physics.physics_world_shutdown()
	EXT = {}
	EDITOR_TEST_ENV = nil
	free(env, context.allocator)
}

@(private)
editor_test_configure_armor :: proc(rha_per_mm: f32) {
	EXT.material_doc = material_doc_default()
	doc_set_text(EXT.material_doc.name[:], &EXT.material_doc.name_len, "range_test")
	EXT.material_doc.material_id = 7
	EXT.material_doc.rha_per_mm = rha_per_mm
	EXT.material_doc.hardness = 1
	EXT.material_doc.softness = 0
	EXT.material_doc.critical_angle_deg = 65
	EXT.material_doc.energy_retention = 0.5
	EXT.material_doc.scatter_deg = 0
	EXT.material_doc.overmatch = 0
	EXT.material_doc.normalization = 1
	EXT.material_doc.nominal_thickness_mm = 100
}

@(private)
editor_test_configure_profile :: proc() {
	EXT.profile_doc = profile_doc_default()
	doc_set_text(EXT.profile_doc.name[:], &EXT.profile_doc.name_len, "range_round")
	EXT.profile_doc.performance = formats.BBAL_PERFORMANCE_CUSTOM
	EXT.profile_doc.feature_override = true
	EXT.profile_doc.features =
		formats.BBAL_FEATURE_PENETRATION | formats.BBAL_FEATURE_MATERIAL_PENETRATION
	EXT.profile_doc.limits = formats.BBAL_Limits {
		max_ricochets = 0, max_penetrations = 1, max_substeps = 1,
		max_impacts = 4, max_distance = 30, max_time = 5,
	}
	EXT.profile_doc.mass = 0.02
	EXT.profile_doc.caliber_mm = 20
	EXT.profile_doc.muzzle_velocity = 1000
	EXT.profile_doc.gravity_scale = 0
	EXT.profile_doc.speed_loss_per_mm_rha = 10
	EXT.profile_doc.penetration_model = formats.BBAL_PENETRATION_APPROXIMATE_RHA
	EXT.profile_doc.penetration_curve = formats.BBAL_CURVE_NONE
	EXT.profile_doc.ricochet_angle_curve = formats.BBAL_CURVE_NONE
}

// --- Tests -----------------------------------------------------------------

@(test)
editor_ballistics_docs_roundtrip_and_undo :: proc(t: ^testing.T) {
	env, ok := editor_test_env_init(t)
	if !ok do return
	defer editor_test_env_destroy(env)

	// Profile document: curves + fields round-trip through .bballistic.
	profile_doc_ensure_curves(&EXT.profile_doc)
	EXT.profile_doc.name = [BALLISTICS_EDITOR_NAME_MAX]u8{}
	doc_set_text(EXT.profile_doc.name[:], &EXT.profile_doc.name_len, "undo_test")
	EXT.profile_doc.performance = formats.BBAL_PERFORMANCE_FULL
	EXT.profile_doc.feature_override = true
	EXT.profile_doc.features = formats.BBAL_FEATURE_PENETRATION | formats.BBAL_FEATURE_RICOCHET
	EXT.profile_doc.limits.max_penetrations = 3
	EXT.profile_doc.caliber_mm = 12.7
	EXT.profile_doc.penetration_curve = 0
	EXT.profile_doc.ricochet_angle_curve = 1
	EXT.profile_doc.curves[0].points[1] = {600, 12}
	testing.expect(t, profile_doc_save(&EXT.profile_doc), "save profile")

	loaded: Profile_Doc
	testing.expect(t, profile_doc_load(&loaded, profile_doc_path(&EXT.profile_doc)), "load profile")
	testing.expect_value(t, profile_doc_name(&loaded), "undo_test")
	testing.expect_value(t, loaded.performance, formats.BBAL_PERFORMANCE_FULL)
	testing.expect_value(t, loaded.features, EXT.profile_doc.features)
	testing.expect_value(t, loaded.limits.max_penetrations, u8(3))
	testing.expect_value(t, loaded.caliber_mm, f32(12.7))
	testing.expect_value(t, loaded.penetration_curve, i32(0))
	testing.expect_value(t, loaded.ricochet_angle_curve, i32(1))
	testing.expect_value(t, loaded.curve_count, 2)
	testing.expect(t, abs(loaded.curves[0].points[1].x - 600) < 1e-4)
	testing.expect(t, abs(loaded.curves[1].points[0].y - 75) < 1e-4)

	// Material document round-trip.
	EXT.material_doc.material_id = 12
	doc_set_text(EXT.material_doc.name[:], &EXT.material_doc.name_len, "steel")
	EXT.material_doc.rha_per_mm = 1.25
	EXT.material_doc.softness = 0.15
	EXT.material_doc.overmatch = 1.8
	testing.expect(t, material_doc_save(&EXT.material_doc), "save material")
	mloaded: Material_Doc
	testing.expect(t, material_doc_load(&mloaded, material_doc_path(&EXT.material_doc)), "load material")
	testing.expect_value(t, material_doc_name(&mloaded), "steel")
	testing.expect_value(t, mloaded.material_id, u32(12))
	testing.expect(t, abs(mloaded.rha_per_mm - 1.25) < 1e-5)
	testing.expect(t, abs(mloaded.overmatch - 1.8) < 1e-5)

	// Profile undo command: revert/apply restore the snapshots.
	before := EXT.profile_doc
	after := EXT.profile_doc
	after.mass = 0.5
	testing.expect(t, editor_ballistics_apply_profile_doc(after), "push profile undo")
	testing.expect_value(t, EXT.profile_doc.mass, f32(0.5))
	testing.expect(t, len(env.commands) >= 1)
	cmd := env.commands[len(env.commands) - 1]
	testing.expect(t, cmd.revert != nil && cmd.apply != nil)
	testing.expect(t, cmd.revert(cmd.user), "revert profile")
	testing.expect_value(t, EXT.profile_doc.mass, before.mass)
	testing.expect(t, cmd.apply(cmd.user), "apply profile")
	testing.expect_value(t, EXT.profile_doc.mass, f32(0.5))

	// Material undo command.
	mbefore := EXT.material_doc
	mafter := EXT.material_doc
	mafter.rha_per_mm = 2.5
	testing.expect(t, editor_ballistics_apply_material_doc(mafter), "push material undo")
	cmd = env.commands[len(env.commands) - 1]
	testing.expect(t, cmd.revert(cmd.user), "revert material")
	testing.expect(t, abs(EXT.material_doc.rha_per_mm - mbefore.rha_per_mm) < 1e-5)
	testing.expect(t, cmd.apply(cmd.user), "apply material")
	testing.expect(t, abs(EXT.material_doc.rha_per_mm - 2.5) < 1e-5)
}

@(test)
editor_ballistics_panel_tunes_docs_and_previews_spread :: proc(t: ^testing.T) {
	env, ok := editor_test_env_init(t)
	if !ok do return
	defer editor_test_env_destroy(env)

	ballistics_ui_build(nil, 0, nil, &env.widget_service)
	testing.expect(t, EXT.built, "panel built")
	ui := &EXT.ui
	testing.expect(t, ui.profile_name_box != 0 && ui.material_boxes[0] != 0 && ui.pattern_combo != 0)

	// Tune profile through widgets and Apply Profile.
	test_widget_set_text(env, ui.profile_name_box, "tuned_profile")
	env.widgets[ui.performance_combo - 1].selected = i32(formats.BBAL_PERFORMANCE_STANDARD)
	env.widgets[ui.feature_checks[4] - 1].checked = true // Penetration
	env.widgets[ui.feature_checks[5] - 1].checked = true // Ricochet
	test_widget_set_text(env, ui.profile_boxes[0], "0.025") // mass
	test_widget_set_text(env, ui.profile_boxes[1], "9.5")   // caliber
	test_widget_set_text(env, ui.limit_boxes[1], "2")       // max penetrations
	testing.expect(t, fake_widget_click(env, "Apply Profile"), "Apply Profile clicked")
	testing.expect_value(t, EXT.profile_doc.mass, f32(0.025))
	testing.expect_value(t, EXT.profile_doc.caliber_mm, f32(9.5))
	testing.expect_value(t, EXT.profile_doc.performance, formats.BBAL_PERFORMANCE_STANDARD)
	testing.expect(t, profile_doc_feature(&EXT.profile_doc, 4), "penetration toggled")
	testing.expect(t, profile_doc_feature(&EXT.profile_doc, 5), "ricochet toggled")
	testing.expect_value(t, EXT.profile_doc.limits.max_penetrations, u8(2))
	testing.expect(t, len(env.commands) >= 1, "profile edit pushed undo")
	profile_cmd := env.commands[len(env.commands) - 1]
	testing.expect(t, profile_cmd.revert(profile_cmd.user), "revert profile edit")
	testing.expect(t, EXT.profile_doc.mass != 0.025, "revert restores old mass")
	testing.expect(t, profile_cmd.apply(profile_cmd.user), "reapply profile edit")
	testing.expect_value(t, EXT.profile_doc.mass, f32(0.025))

	// Tune material through widgets and Apply Material.
	test_widget_set_text(env, ui.material_name_box, "tuned_armor")
	test_widget_set_text(env, ui.material_id_box, "11")
	test_widget_set_text(env, ui.material_boxes[0], "0.75") // rha/mm
	test_widget_set_text(env, ui.material_boxes[4], "55")   // critical angle
	testing.expect(t, fake_widget_click(env, "Apply Material"), "Apply Material clicked")
	testing.expect_value(t, material_doc_name(&EXT.material_doc), "tuned_armor")
	testing.expect_value(t, EXT.material_doc.material_id, u32(11))
	testing.expect(t, abs(EXT.material_doc.rha_per_mm - 0.75) < 1e-5)
	testing.expect(t, abs(EXT.material_doc.critical_angle_deg - 55) < 1e-4)
	mat_cmd := env.commands[len(env.commands) - 1]
	testing.expect(t, mat_cmd.revert(mat_cmd.user), "revert material edit")
	testing.expect(t, EXT.material_doc.material_id != 11)
	testing.expect(t, mat_cmd.apply(mat_cmd.user), "reapply material edit")
	testing.expect_value(t, EXT.material_doc.material_id, u32(11))

	// Spread tuning + preview.
	env.widgets[ui.pattern_combo - 1].selected = i32(Core.Ballistics_Spread_Pattern.Circular)
	test_widget_set_text(env, ui.spread_boxes[0], "6")
	test_widget_set_text(env, ui.spread_boxes[2], "15") // outer angle
	test_widget_set_text(env, ui.spread_boxes[6], "4242")
	testing.expect(t, fake_widget_click(env, "Preview Spread"), "Preview Spread clicked")
	testing.expect_value(t, EXT.spread_pattern, Core.Ballistics_Spread_Pattern.Circular)
	testing.expect_value(t, EXT.spread_count, u16(6))
	testing.expect_value(t, EXT.spread_preview_count, 6)
	testing.expect(t, EXT.spread_seed == 4242)
	for i in 0 ..< EXT.spread_preview_count {
		angle := abs(EXT.spread_preview_dirs[i].x)
		testing.expectf(t, angle < 0.999 && angle > 0.9, "circular dir x=%f", angle)
	}

	// Reset Range button brings the test range up through the panel callback.
	testing.expect(t, fake_widget_click(env, "Reset Range"), "Reset Range clicked")
	testing.expect(t, EXT.range_active, "range active after UI reset")
	testing.expect(t, EXT.range_target_count > 0, "range targets created")
}

@(test)
editor_ballistics_test_range_trace_armor_events_and_overlay :: proc(t: ^testing.T) {
	env, ok := editor_test_env_init(t)
	if !ok do return
	defer editor_test_env_destroy(env)

	editor_test_configure_armor(0.2) // 100 mm plate * 0.2 RHA/mm => 20 mm effective
	editor_test_configure_profile()
	editor_ballistics_range_setup()
	testing.expect(t, EXT.range_active)
	testing.expect(t, EXT.range_target_count >= 3, "range target lane created")

	// First plate is penetrated; second plate stops the round.
	count := editor_ballistics_fire_trace()
	testing.expect(t, count >= 3, "trace produced events")
	penetrated := false
	stopped := false
	pen_x := f32(0)
	for i in 0 ..< int(count) {
		ev := EXT.preview_events[i]
		if ev.kind == .Penetrated {
			penetrated = true
			pen_x = ev.position.x
			testing.expect_value(t, ev.material, u32(7))
			testing.expect_value(t, ev.penetration_count, u8(1))
			testing.expectf(t, ev.effective_rha_mm > 10 && ev.effective_rha_mm < 40, "eff rha %f", ev.effective_rha_mm)
		}
		if ev.kind == .Stopped do stopped = true
	}
	testing.expect(t, penetrated, "thin armor penetrated")
	testing.expect(t, stopped, "second plate/backstop stops round")
	testing.expectf(t, pen_x > 7 && pen_x < 16, "penetration exit x=%f", pen_x)
	testing.expect(t, EXT.path_point_count >= 2, "path points collected")

	// Viewport overlay publishes path/markers/ricochet/penetration vectors.
	env.overlay_set_calls = 0
	editor_ballistics_overlay_sync()
	testing.expect(t, env.overlay_set_calls > 0, "overlay published")
	testing.expect(t, EXT.overlay_vertex_count > 0, "overlay emitted lines")

	// .barmor edits are honored on the next shot: thick RHA stops the round at
	// the first plate.
	EXT.material_doc.rha_per_mm = 2.0
	count = editor_ballistics_fire_trace()
	penetrated = false
	for i in 0 ..< int(count) {
		if EXT.preview_events[i].kind == .Penetrated do penetrated = true
	}
	testing.expect(t, !penetrated, "thick armor material stops round")
	testing.expect(t, EXT.preview_events[0].kind == .Hit)

	// Telemetry/budget is populated.
	testing.expect(t, EXT.budget.traces_this_tick >= 1)
	testing.expect(t, EXT.budget.max_active > 0)
}

@(test)
editor_ballistics_spread_explosion_visualization :: proc(t: ^testing.T) {
	env, ok := editor_test_env_init(t)
	if !ok do return
	defer editor_test_env_destroy(env)

	editor_test_configure_armor(1.0)
	editor_test_configure_profile()
	EXT.profile_doc.features = formats.BBAL_FEATURE_GRAVITY | formats.BBAL_FEATURE_PENETRATION
	EXT.profile_doc.gravity_scale = 1
	EXT.profile_doc.muzzle_velocity = 120
	editor_ballistics_range_setup()

	EXT.spread_pattern = .Circular
	EXT.spread_distribution = .Uniform
	EXT.spread_count = 6
	EXT.spread_outer_deg = 12
	EXT.spread_seed = 99
	group, spawned := editor_ballistics_fire_spread()
	testing.expect(t, group != Core.BALLISTICS_GROUP_HANDLE_INVALID)
	testing.expect_value(t, spawned, u32(6))
	testing.expect_value(t, EXT.spread_preview_count, 6)
	testing.expect(t, EXT.budget.active_projectiles == 6)
	for _ in 0 ..< 20 do editor_ballistics_step(1.0 / 60.0)
	testing.expect(t, EXT.budget.active_projectiles <= 6)

	env.overlay_set_calls = 0
	editor_editor_overlay_vertex_check(t, env)
	editor_ballistics_range_deactivate()
	testing.expect_value(t, EXT.budget.active_projectiles, u32(0))
	testing.expect_value(t, EXT.budget.active_groups, u32(0))

	// Explosion with omni fragments: one API call, events and overlay shapes.
	editor_test_configure_profile()
	EXT.profile_doc.features = formats.BBAL_FEATURE_GRAVITY | formats.BBAL_FEATURE_PENETRATION
	EXT.profile_doc.muzzle_velocity = 80
	EXT.spread_pattern = .Sphere
	EXT.spread_distribution = .Random
	EXT.spread_count = 8
	EXT.spread_seed = 777
	EXT.range_fragment_count = 6
	EXT.range_explosion_radius = 8
	EXT.range_explosion_impulse = 25
	EXT.range_line_of_sight = true
	editor_ballistics_range_setup()
	res := editor_ballistics_fire_explosion()
	testing.expect(t, res.error == .None, "explosion succeeds")
	testing.expect_value(t, EXT.budget.active_projectiles, u32(6))
	frag_events := 0
	explosion_events := 0
	for i in 0 ..< EXT.range_event_count {
		switch EXT.range_events[i].kind {
		case .Fragment_Spawned: frag_events += 1
		case .Explosion: explosion_events += 1
		case .Hit, .Penetrated, .Ricochet, .Stopped:
		}
	}
	testing.expect_value(t, frag_events, 6)
	testing.expect(t, explosion_events >= 1, "explosion event logged")
	env.overlay_set_calls = 0
	editor_ballistics_overlay_sync()
	testing.expect(t, env.overlay_set_calls > 0, "explosion/fragment overlay published")
	testing.expect(t, EXT.overlay_vertex_count > 0)
	editor_ballistics_range_deactivate()
	testing.expect_value(t, EXT.budget.active_projectiles, u32(0))
}

@(private)
editor_editor_overlay_vertex_check :: proc(t: ^testing.T, env: ^Editor_Test_Env) {
	env.overlay_set_calls = 0
	editor_ballistics_overlay_sync()
	testing.expect(t, env.overlay_set_calls > 0, "spread overlay published")
	testing.expect(t, EXT.overlay_vertex_count > 0, "spread overlay has lines")
}

@(private)
test_widget_set_text :: proc(env: ^Editor_Test_Env, widget: u64, text: string) {
	if env == nil || widget == 0 || int(widget) > env.widget_count do return
	w := &env.widgets[widget - 1]
	n := min(len(text), len(w.text) - 1)
	if n > 0 do copy(w.text[:n], transmute([]u8)text[:n])
	w.text_len = n
}
