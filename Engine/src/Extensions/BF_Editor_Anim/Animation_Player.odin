// Animation Player panel: plays a clip on an embedded preview viewport with
// play/pause, single-step, timeline scrubbing, speed and loop controls. It
// uses the same preview actor/viewport path as the graph panels.

package BF_Editor_Anim

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:time"

import Core "../../Core"
import CoreEditor "../../Core/Editor"
import CoreUI "../../Core/UI"
import CGUI "../../Modules/BF_UI/facade"

ANIM_PLAYER_TOOL_KEY :: "anim_player"

@(private)
ANIM_PLAYER_STATE :: struct {
	gui:               ^CGUI.GUI,
	panel:             u64,
	built:             bool,
	status:            CGUI.Widget_ID,
	preview:           ANIM_PREVIEW,
	clip_names:        [dynamic]string,
	clip_combo:        u64,
	timeline:          u64,
	speed_slider:      u64,
	loop_check:        u64,
	selected_clip:     i32,
	applied_clip:      i32,
	clip_applied:      bool,
	clip_duration:     f32,
	timeline_max:      f32,
	time_value:        f32,
	slider_applied:    f32,
	speed:             f32,
	loop:              bool,
	playing:           bool,
	paused:            bool,
	last_tick:         time.Tick,
}

@(private)
ANIM_PLAYER_PANEL: ANIM_PLAYER_STATE

@(private)
anim_player_set_status :: proc(p: ^ANIM_PLAYER_STATE, text: string) {
	if p == nil || p.status.index == 0 do return
	anim_set_text(anim_pack(p.status), text)
}

@(private)
anim_player_entity :: proc(p: ^ANIM_PLAYER_STATE) -> Core.Entity_Handle {
	if p == nil || p.preview.actor == CoreEditor.PREVIEW_ACTOR_HANDLE_INVALID {
		return Core.ENTITY_HANDLE_INVALID
	}
	return CoreEditor.engine_preview_actor_entity(p.preview.actor)
}

@(private)
anim_player_apply_clip :: proc(p: ^ANIM_PLAYER_STATE, entity: Core.Entity_Handle) {
	if p == nil || entity == Core.ENTITY_HANDLE_INVALID do return
	if p.selected_clip < 0 || int(p.selected_clip) >= len(p.clip_names) do return
	name := p.clip_names[p.selected_clip]
	p.clip_duration = max(anim_clip_duration(name), 0.01)
	if p.time_value > p.clip_duration do anim_player_set_timeline(p, p.clip_duration)
	desc := Core.Animation_Playback_Desc {
		clip       = name,
		loop       = p.loop,
		speed      = max(p.speed, 0.01),
		start_time = p.time_value,
	}
	if Core.engine_anim_play_clip(entity, &desc) {
		p.clip_applied = true
		p.applied_clip = p.selected_clip
		_ = Core.engine_anim_pause(entity, p.paused || !p.playing)
		if p.playing && !p.paused {
			p.last_tick = time.tick_now()
		}
	}
}

@(private)
anim_player_set_timeline :: proc(p: ^ANIM_PLAYER_STATE, value: f32) {
	if p == nil do return
	p.time_value = value
	p.slider_applied = value
	w := EXT.widgets
	if w != nil && w.set_slider != nil && p.timeline != 0 {
		w.set_slider(w.instance, EXT.ui_ctx, p.timeline, value)
	}
}

@(private)
anim_player_play_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	p := &ANIM_PLAYER_PANEL
	if !p.built do return
	entity := anim_player_entity(p)
	if entity == Core.ENTITY_HANDLE_INVALID do return
	if p.time_value >= p.clip_duration - 0.0005 do anim_player_set_timeline(p, 0)
	p.playing = true
	p.paused = false
	if !p.clip_applied do anim_player_apply_clip(p, entity)
	else if p.selected_clip < 0 || int(p.selected_clip) >= len(p.clip_names) {
		return
	} else {
		// Re-seek from the current timeline position so playback resumes there.
		_ = Core.engine_anim_play_clip(entity, &Core.Animation_Playback_Desc {
			clip       = p.clip_names[p.selected_clip],
			loop       = p.loop,
			speed      = max(p.speed, 0.01),
			start_time = p.time_value,
		})
		_ = Core.engine_anim_pause(entity, false)
	}
	p.last_tick = time.tick_now()
}

@(private)
anim_player_pause_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	p := &ANIM_PLAYER_PANEL
	if !p.built do return
	p.playing = false
	p.paused = true
	if entity := anim_player_entity(p); entity != Core.ENTITY_HANDLE_INVALID {
		_ = Core.engine_anim_pause(entity, true)
	}
}

@(private)
anim_player_step_pressed :: proc(g: ^CGUI.GUI, id: CGUI.Widget_ID) {
	context = runtime.default_context()
	_ = g
	_ = id
	p := &ANIM_PLAYER_PANEL
	if !p.built do return
	p.playing = false
	p.paused = true
	step := f32(1.0 / 30.0)
	next := p.time_value + step
	if p.clip_duration > 0 && next >= p.clip_duration {
		next = p.loop ? f32(0) : p.clip_duration
	}
	anim_player_set_timeline(p, next)
	if entity := anim_player_entity(p); entity != Core.ENTITY_HANDLE_INVALID {
		_ = Core.engine_anim_pause(entity, true)
		_ = Core.engine_anim_set_time(entity, next)
	}
}

@(private)
anim_player_make_slider :: proc(
	parent_packed: u64,
	name: string,
	opts: CoreUI.UI_Slider_Opts,
	expand: bool,
) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_slider == nil do return 0
	flags: u32 = CoreUI.UI_SIZE_FILL
	if expand do flags |= CoreUI.UI_SIZE_EXPAND
	style := CoreUI.UI_Widget_Style {
		size_flags_h  = flags,
		size_flags_v  = CoreUI.UI_SIZE_FILL,
		min_size      = expand ? [2]f32{90, 20} : [2]f32{70, 20},
		shrink_weight = 1,
		clip          = true,
	}
	opts_local := opts
	return w.make_slider(
		w.instance, EXT.ui_ctx, parent_packed,
		raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, &style, &opts_local,
	)
}

@(private)
anim_player_make_check :: proc(
	parent_packed: u64,
	name, text: string,
	on: bool,
) -> u64 {
	w := EXT.widgets
	if w == nil || w.make_check_box == nil do return 0
	style := CoreUI.UI_Widget_Style {
		size_flags_v  = CoreUI.UI_SIZE_FILL,
		min_size      = {56, 20},
		shrink_weight = 1,
		clip          = true,
		text          = {size = 11, clip = true, overrun = 1},
	}
	return w.make_check_box(
		w.instance, EXT.ui_ctx, parent_packed,
		raw_data(name), u32(len(name)),
		{0, 0, 0, 0}, raw_data(text), u32(len(text)),
		&style, on,
	)
}

@(private)
anim_player_build :: proc "c" (
	user: rawptr,
	panel_handle: u64,
	ui_ctx: rawptr,
	widgets: ^CoreUI.UI_Widget_Service,
) {
	context = runtime.default_context()
	_ = user
	anim_player_free()
	EXT.ui_ctx = ui_ctx
	EXT.widgets = widgets
	gui := anim_gui()
	if gui == nil {
		anim_log("animation player: the editor UI is unavailable\n", reveal = true)
		return
	}
	p := &ANIM_PLAYER_PANEL
	p.gui = gui
	p.panel = panel_handle
	p.speed = 1
	p.loop = true
	p.playing = true
	p.paused = false
	p.last_tick = time.tick_now()
	p.selected_clip = 0
	p.applied_clip = -1
	p.clip_duration = 1
	p.timeline_max = 1

	p.clip_names = anim_collect_clip_names()
	for name in p.clip_names {
		p.timeline_max = max(p.timeline_max, anim_clip_duration(name))
	}
	if len(p.clip_names) > 0 {
		for name, i in p.clip_names {
			if strings.equal_fold(name, "Idle") {
				p.selected_clip = i32(i)
				break
			}
		}
		p.clip_duration = max(anim_clip_duration(p.clip_names[p.selected_clip]), 0.01)
	}

	root, toolbar := anim_make_shell(gui, panel_handle, "player")
	anim_toolbar_button(gui, toolbar, "Play", anim_player_play_pressed)
	anim_toolbar_button(gui, toolbar, "Pause", anim_player_pause_pressed)
	anim_toolbar_button(gui, toolbar, "Step", anim_player_step_pressed)

	w := EXT.widgets
	if w != nil {
		if len(p.clip_names) > 0 && w.make_combo_box != nil {
			items := make([]CoreUI.UI_Widget_String, len(p.clip_names), context.temp_allocator)
			for name, i in p.clip_names {
				items[i] = CoreUI.UI_Widget_String{ptr = raw_data(name), len = u32(len(name))}
			}
			style := CoreUI.UI_Widget_Style {
				size_flags_h  = CoreUI.UI_SIZE_FILL,
				size_flags_v  = CoreUI.UI_SIZE_FILL,
				min_size      = {90, 22},
				shrink_weight = 1,
				clip          = true,
				text          = {size = 11, clip = true, overrun = 1},
			}
			name := "anim.player.clip"
			p.clip_combo = w.make_combo_box(
				w.instance, EXT.ui_ctx, anim_pack(toolbar),
				raw_data(name), u32(len(name)),
				{0, 0, 0, 0}, &style,
				raw_data(items), u32(len(items)), p.selected_clip,
			)
		}
		p.loop_check = anim_player_make_check(anim_pack(toolbar), "anim.player.loop", "Loop", p.loop)
		speed_label := CGUI.Make_Label(gui, toolbar, CGUI.Label_Opts {
			Base_Opts = CGUI.Base_Opts {
				name          = "anim.player.speed_label",
				size_flags_v  = {.Fill},
				min_size      = {42, 0},
				shrink_weight = 1,
				style         = CGUI.Style{text = CGUI.Text_Style{
					size    = 11,
					valign  = .Center,
					clip    = true,
					overrun = .Ellipsis,
				}},
			},
			text = "Speed",
		})
		_ = speed_label
		p.speed_slider = anim_player_make_slider(
			anim_pack(toolbar),
			"anim.player.speed",
			CoreUI.UI_Slider_Opts{min = 0.1, max = 3, value = 1, step = 0.05},
			false,
		)
	}

	timeline_bar := CGUI.Make_HBox(gui, root, CGUI.Box_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = "anim.player.timeline_bar",
			size_flags_h  = {.Fill},
			size_flags_v  = {.Fill},
			min_size      = {0, 22},
			shrink_weight = 1,
			separation    = 6,
			clip_contents = .On,
		},
	})
	_ = CGUI.Make_Label(gui, timeline_bar, CGUI.Label_Opts {
		Base_Opts = CGUI.Base_Opts {
			name          = "anim.player.timeline_label",
			size_flags_v  = {.Fill},
			min_size      = {58, 0},
			shrink_weight = 1,
			style         = CGUI.Style{text = CGUI.Text_Style{
				size    = 11,
				valign  = .Center,
				clip    = true,
				overrun = .Ellipsis,
			}},
		},
		text = "Timeline",
	})
	p.timeline = anim_player_make_slider(
		anim_pack(timeline_bar),
		"anim.player.timeline",
		CoreUI.UI_Slider_Opts{min = 0, max = p.timeline_max, value = 0, step = 0.005},
		true,
	)
	p.status = anim_status_label(
		gui, timeline_bar, "anim.player.status",
		len(p.clip_names) > 0 ? "Previewing clip playback." : "No cooked animations found under the asset root.",
	)

	preview_widget := anim_make_preview_widget(anim_pack(root), "player", true)
	anim_preview_init(&p.preview, preview_widget)
	p.built = true
}

@(private)
anim_player_step :: proc() {
	p := &ANIM_PLAYER_PANEL
	if !p.built || p.gui == nil do return
	visible := true
	if w := EXT.widgets; w != nil && p.panel != 0 {
		if w.get_shown != nil {
			visible = w.get_shown(w.instance, EXT.ui_ctx, p.panel)
		} else if w.get_visible != nil {
			visible = w.get_visible(w.instance, EXT.ui_ctx, p.panel)
		}
	}
	if !visible {
		anim_preview_sync(&p.preview, false)
		return
	}
	anim_preview_sync(&p.preview, true)

	w := EXT.widgets
	if w == nil || EXT.ui_ctx == nil do return
	entity := anim_player_entity(p)
	if entity == Core.ENTITY_HANDLE_INVALID do return

	if p.clip_combo != 0 && w.get_selected != nil {
		sel := w.get_selected(w.instance, EXT.ui_ctx, p.clip_combo)
		if sel >= 0 && sel != p.selected_clip {
			p.selected_clip = sel
			p.clip_applied = false
			anim_player_set_timeline(p, 0)
		}
	}
	if p.loop_check != 0 && w.get_checked != nil {
		loop := w.get_checked(w.instance, EXT.ui_ctx, p.loop_check)
		if loop != p.loop {
			p.loop = loop
			p.clip_applied = false
		}
	}
	if p.speed_slider != 0 && w.get_slider != nil {
		speed := w.get_slider(w.instance, EXT.ui_ctx, p.speed_slider)
		if speed > 0 && abs(speed - p.speed) > 0.001 {
			p.speed = speed
			_ = Core.engine_anim_set_speed(entity, p.speed)
		}
	}
	if !p.clip_applied do anim_player_apply_clip(p, entity)
	if !p.clip_applied do return

	if p.timeline != 0 && w.get_slider != nil && w.set_slider != nil {
		slider_value := w.get_slider(w.instance, EXT.ui_ctx, p.timeline)
		if abs(slider_value - p.slider_applied) > 0.002 {
			limit := p.clip_duration > 0 ? p.clip_duration : p.timeline_max
			p.time_value = clamp(slider_value, 0, limit)
			p.slider_applied = p.time_value
			if abs(slider_value - p.time_value) > 0.0005 {
				w.set_slider(w.instance, EXT.ui_ctx, p.timeline, p.time_value)
			}
			_ = Core.engine_anim_set_time(entity, p.time_value)
			if p.paused || !p.playing do _ = Core.engine_anim_pause(entity, true)
			if p.playing && !p.paused do p.last_tick = time.tick_now()
		}
	}

	if p.playing && !p.paused {
		now := time.tick_now()
		dt := f32(time.duration_seconds(time.tick_since(p.last_tick)))
		p.last_tick = now
		if dt > 0 && dt < 1 do p.time_value += dt * p.speed
		if p.clip_duration > 0 && p.time_value >= p.clip_duration {
			if p.loop {
				p.time_value = p.time_value - p.clip_duration * f32(int(p.time_value / p.clip_duration))
				if p.time_value < 0 do p.time_value = 0
			} else {
				p.time_value = p.clip_duration
				p.playing = false
				_ = Core.engine_anim_pause(entity, true)
			}
		}
		if p.timeline != 0 && w.set_slider != nil {
			w.set_slider(w.instance, EXT.ui_ctx, p.timeline, p.time_value)
			p.slider_applied = p.time_value
		}
	}
	if p.selected_clip >= 0 && int(p.selected_clip) < len(p.clip_names) {
		state := p.playing && !p.paused ? "playing" : "paused"
		anim_player_set_status(
			p,
			fmt.tprintf("%s  %.2fs / %.2fs  x%.2f  %s",
				p.clip_names[p.selected_clip], p.time_value, p.clip_duration, p.speed, state),
		)
	}
}

@(private)
anim_player_free :: proc() {
	p := &ANIM_PLAYER_PANEL
	anim_preview_destroy(&p.preview)
	for name in p.clip_names {
		if len(name) > 0 do delete(name, EXT.allocator)
	}
	delete(p.clip_names)
	p^ = {}
}
