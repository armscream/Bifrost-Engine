// Engine/src/Core/Editor/preview_viewport.odin
//
// Preview viewport service ABI (section 3.8 of Plans/nodegraphplan.md). One
// viewport owns an offscreen render target, its own camera and a preview actor.
// The provider (BF_GPU) exposes the rendered image as a CoreUI texture handle
// that a CalcUI panel embeds; there is no CPU readback. A missing provider
// makes every helper a safe no-op.
package Editor

import Core ".."

PREVIEW_VIEWPORT_SERVICE_NAME    :: "BF_GPU.PreviewViewports"
PREVIEW_VIEWPORT_SERVICE_VERSION :: u32(1)

PREVIEW_VIEWPORT_MAX :: 4

Preview_Viewport_Handle :: distinct u64
PREVIEW_VIEWPORT_HANDLE_INVALID :: Preview_Viewport_Handle(0)

Preview_Viewport_Camera :: struct {
	position:      [3]f32,
	target:        [3]f32,
	up:            [3]f32,
	fov_degrees:   f32,
	near_plane:    f32,
	far_plane:     f32,
}

Preview_Viewport_Desc :: struct {
	actor:         Preview_Actor_Handle,
	width:         u32,
	height:        u32,
	visible:       bool,
	clear_colour:  [4]f32,
	camera:        Preview_Viewport_Camera,
}

Preview_Viewport_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	create:          proc(instance: rawptr, desc: ^Preview_Viewport_Desc) -> Preview_Viewport_Handle,
	update:          proc(instance: rawptr, handle: Preview_Viewport_Handle, desc: ^Preview_Viewport_Desc) -> bool,
	destroy_viewport: proc(instance: rawptr, handle: Preview_Viewport_Handle),
	set_visible:     proc(instance: rawptr, handle: Preview_Viewport_Handle, visible: bool) -> bool,
	resize:          proc(instance: rawptr, handle: Preview_Viewport_Handle, width, height: u32) -> bool,
	// texture_handle returns the CoreUI texture id for the rendered target, or
	// CoreUI.UI_ICON_NONE (0) when unavailable. The renderer owns the image,
	// view, sampler and descriptor set.
	texture_handle:  proc(instance: rawptr, handle: Preview_Viewport_Handle) -> u32,
	camera:          proc(instance: rawptr, handle: Preview_Viewport_Handle, out: ^Preview_Viewport_Camera) -> bool,
	set_camera:      proc(instance: rawptr, handle: Preview_Viewport_Handle, camera: ^Preview_Viewport_Camera) -> bool,
}

@(private)
preview_viewport_service :: proc() -> ^Preview_Viewport_Service_ABI {
	return Core.service_abi(PREVIEW_VIEWPORT_SERVICE_NAME, Preview_Viewport_Service_ABI)
}

engine_preview_viewport_create :: proc(desc: ^Preview_Viewport_Desc) -> Preview_Viewport_Handle {
	svc := preview_viewport_service()
	if desc == nil || svc == nil || svc.create == nil do return PREVIEW_VIEWPORT_HANDLE_INVALID
	return svc.create(svc.instance, desc)
}

engine_preview_viewport_update :: proc(
	handle: Preview_Viewport_Handle,
	desc: ^Preview_Viewport_Desc,
) -> bool {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || desc == nil || svc == nil || svc.update == nil {
		return false
	}
	return svc.update(svc.instance, handle, desc)
}

engine_preview_viewport_destroy :: proc(handle: Preview_Viewport_Handle) {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || svc == nil || svc.destroy_viewport == nil do return
	svc.destroy_viewport(svc.instance, handle)
}

engine_preview_viewport_set_visible :: proc(handle: Preview_Viewport_Handle, visible: bool) -> bool {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || svc == nil || svc.set_visible == nil do return false
	return svc.set_visible(svc.instance, handle, visible)
}

engine_preview_viewport_resize :: proc(handle: Preview_Viewport_Handle, width, height: u32) -> bool {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || width == 0 || height == 0 || svc == nil || svc.resize == nil {
		return false
	}
	return svc.resize(svc.instance, handle, width, height)
}

engine_preview_viewport_texture_handle :: proc(handle: Preview_Viewport_Handle) -> u32 {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || svc == nil || svc.texture_handle == nil do return 0
	return svc.texture_handle(svc.instance, handle)
}

engine_preview_viewport_camera :: proc(
	handle: Preview_Viewport_Handle,
	out: ^Preview_Viewport_Camera,
) -> bool {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || out == nil || svc == nil {
		return false
	}
	if svc.camera == nil do return false
	return svc.camera(svc.instance, handle, out)
}

engine_preview_viewport_set_camera :: proc(
	handle: Preview_Viewport_Handle,
	camera: ^Preview_Viewport_Camera,
) -> bool {
	svc := preview_viewport_service()
	if handle == PREVIEW_VIEWPORT_HANDLE_INVALID || camera == nil || svc == nil {
		return false
	}
	if svc.set_camera == nil do return false
	return svc.set_camera(svc.instance, handle, camera)
}
