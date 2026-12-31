package Core

import "core:mem"


System_Stage :: enum u32 {
	PreStartup     = 0,
	Startup        = 1,
	PostStartup    = 2,
	PreUpdate      = 3,
	Update         = 4,
	PostUpdate     = 5,
	PreRender      = 6,
	Render_Extract = 7, // BF_GPU.SceneExtract: ECS -> Render_Scene
	Render_Upload  = 8, // BF_GPU.Render_Upload:  Render_Scene -> GPU_Scene + ctx
	Render_Submit  = 9, // BF_GPU.Render_Submit:  backend.record_frame + advance
	Render         = 10,
	PostRender     = 11,
	EndOfFrame     = 12,
}

System_ID :: distinct u32

System_Domain :: enum u8 {
	Any    = 0,
	Editor = 1,
	Game   = 2,
}

System_Flag :: enum u8 {
	GPU,
}
System_Flags :: bit_set[System_Flag; u8]

System_Info :: struct {
	read_mask:          Access_Mask,
	write_mask:         Access_Mask,
	stage:              System_Stage,
	domain:             System_Domain,
	flags:              System_Flags,
	map_scope_include:  []string,
	map_scope_exclude:  []string,
}


System_Entry :: struct {
	info:     System_Info,
	id:       System_ID,
	name:     string,
	callback: proc(_: rawptr),
}

System_Dependency :: struct {
	before: System_ID,
	after:  System_ID,
}

World_Handle :: struct {
	ptr: rawptr,
}
Engine_Handle :: struct {
	ptr: rawptr,
}

External_Node_Handle :: struct {
	idx: u16,
	gen: u16,
}

EXTERNAL_NODE_HANDLE_INVALID :: External_Node_Handle{}

BF_DAG_SCHEDULER_SERVICE_NAME :: "BF_DAG.Scheduler"

Scheduler_Pre_Frame_Hook :: proc(runtime: rawptr, user_data: rawptr)

Scheduler_Frame :: struct {
	world:       World_Handle,
	engine:      Engine_Handle,
	dt:          f32,
	frame_index: u64,
	target_frame_ms: f32,
}

Scheduler_System_Context :: struct {
	frame:     ^Scheduler_Frame,
	worker_id: int,
}

Scheduler_Parallel_For_Proc :: proc(user: rawptr, begin, end: int, worker_id: int)

Scheduler_Service :: struct {
	instance:      rawptr,
	build:         proc(
		service: ^Scheduler_Service,
		systems_ptr: rawptr,
		systems_count: int,
		deps_ptr: rawptr,
		deps_count: int,
		allocator: mem.Allocator,
	) -> bool,
	begin_frame:   proc(service: ^Scheduler_Service, frame_ptr: rawptr),
	run:           proc(service: ^Scheduler_Service),
	wait:          proc(service: ^Scheduler_Service),
	start_workers: proc(service: ^Scheduler_Service),
	destroy:       proc(service: ^Scheduler_Service),
	worker_count:  proc(service: ^Scheduler_Service) -> int,


	external_create: proc(service: ^Scheduler_Service) -> External_Node_Handle,

	external_destroy: proc(service: ^Scheduler_Service, handle: External_Node_Handle) -> bool,

	external_signal: proc(service: ^Scheduler_Service, handle: External_Node_Handle) -> bool,

	external_reset: proc(service: ^Scheduler_Service, handle: External_Node_Handle) -> bool,

	external_wait_for_system_name: proc(
		service: ^Scheduler_Service,
		handle: External_Node_Handle,
		system_name: cstring,
	) -> bool,

	register_pre_frame_hook: proc(
		service: ^Scheduler_Service,
		hook: Scheduler_Pre_Frame_Hook,
		user_data: rawptr,
	) -> bool,

	unregister_pre_frame_hook: proc(
		service: ^Scheduler_Service,
		hook: Scheduler_Pre_Frame_Hook,
		user_data: rawptr,
	) -> bool,

	parallel_for: proc(
		service: ^Scheduler_Service,
		begin: int,
		end: int,
		grain: int,
		fn: Scheduler_Parallel_For_Proc,
		user: rawptr,
		worker_id: int,
	),

	// external_wait_async_for_system_name attaches a non-blocking gate: the
	// system node still completes for the DAG so the frame is not held, but its
	// callback is skipped while the external node is unsignaled. Consumers poll
	// their job state when the gate opens.
	external_wait_async_for_system_name: proc(
		service: ^Scheduler_Service,
		handle: External_Node_Handle,
		system_name: cstring,
	) -> bool,
}

scheduler_service_get :: proc() -> ^Scheduler_Service {
	return service_abi(BF_DAG_SCHEDULER_SERVICE_NAME, Scheduler_Service)
}

scheduler_service_worker_count :: proc(service: ^Scheduler_Service) -> int {
	if service == nil || service.worker_count == nil do return 0
	return service.worker_count(service)
}

scheduler_service_parallel_for :: proc(
	service: ^Scheduler_Service,
	begin: int,
	end: int,
	grain: int,
	fn: Scheduler_Parallel_For_Proc,
	user: rawptr,
	worker_id: int,
) {
	if service == nil || service.parallel_for == nil do return
	service.parallel_for(service, begin, end, grain, fn, user, worker_id)
}

ACCESS_MASK_WORD_BITS :: 64
ACCESS_MASK_WORD_COUNT :: 4
ACCESS_MASK_CAPACITY :: ACCESS_MASK_WORD_BITS * ACCESS_MASK_WORD_COUNT

Access_Mask :: struct {
	words: [ACCESS_MASK_WORD_COUNT]u64,
}

EDITOR_ACCESS_LEVEL_TERRAIN :: u32(240)
EDITOR_ACCESS_LEVEL_PCG :: u32(244)

MAPDB_ACCESS_CHUNK_STATE :: u32(241)
MAPDB_ACCESS_STREAM_PLAN :: u32(242)

PHYSICS_ACCESS_WORLD :: u32(243)

access_mask_empty :: #force_inline proc() -> Access_Mask {
	return {}
}

access_mask_from_bit :: #force_inline proc(bit_index: u32) -> Access_Mask {
	assert(bit_index < ACCESS_MASK_CAPACITY, "Access mask bit index exceeds capacity")

	mask := Access_Mask{}

	word_index := bit_index / ACCESS_MASK_WORD_BITS
	bit_index_in_word := bit_index % ACCESS_MASK_WORD_BITS

	mask.words[word_index] = u64(1) << bit_index_in_word

	return mask
}

access_mask_or :: #force_inline proc(dst: ^Access_Mask, src: Access_Mask) {
	for i in 0 ..< ACCESS_MASK_WORD_COUNT {
		dst.words[i] |= src.words[i]
	}
}

access_mask_intersects :: #force_inline proc(a: Access_Mask, b: Access_Mask) -> bool {
	for i in 0 ..< ACCESS_MASK_WORD_COUNT {
		if (a.words[i] & b.words[i]) != 0 do return true
	}
	return false
}

access_mask_has_bit :: #force_inline proc(mask: Access_Mask, bit_index: u32) -> bool {
	if bit_index >= ACCESS_MASK_CAPACITY do return false
	word_index := bit_index / ACCESS_MASK_WORD_BITS
	bit_index_in_word := bit_index % ACCESS_MASK_WORD_BITS

	return (mask.words[word_index] & (u64(1) << bit_index_in_word)) != 0
}