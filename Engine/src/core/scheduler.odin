// Engine/src/Core/scheduler.odin
//
// Shared scheduler ABI surface. Lives in Core so the engine and every
// module can speak the same System_Entry / Scheduler_Service layout
// without taking a package dependency on BF_DAG.
//
// BF_DAG imports these types from Core. The engine (in Core) constructs
// []System_Entry from every loaded module's registration.systems and
// hands the slice to the BF_DAG Scheduler_Service via rawptr.
package Core

import "core:mem"

// ============================================================================
// SYSTEM STAGE + ACCESS MASKS
// ============================================================================

// System_Stage orders systems on the frame timeline. The render sub-stages
// (Render_Extract -> Render_Upload -> Render_Submit) are the explicit DAG
// stages the renderer pipeline uses; they sit between PreRender and the
// legacy .Render / .PostRender slots so existing game-side systems keep
// their meaning. See BF_GPU/Renderer.odin::renderer_register_systems.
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

// System_Domain scopes a system to the executable that runs it. Editor and
// Game systems are build-exclusive; Any runs in both. The scheduler filters
// on this during scheduler_build(), driven by RUN_EDITOR, so a game-only
// system never enters an editor build's DAG (and vice versa). Any is the zero
// value, so an untagged System_Info runs everywhere (renderer, UI, input, ECS).
System_Domain :: enum u8 {
	Any    = 0,
	Editor = 1,
	Game   = 2,
}

// System_Flag marks a system's hardware/runtime requirements. A headless build
// (rbs profile HEADLESS / -define:BF_HEADLESS=true) drops systems carrying .GPU
// from the DAG before it is compiled, so resource and GPU upload/present
// systems never run on the server. See system_runs_in_build in engine.odin.
System_Flag :: enum u8 {
	GPU,
}
System_Flags :: bit_set[System_Flag; u8]

System_Info :: struct {
	read_mask:  Access_Mask,
	write_mask: Access_Mask,
	stage:      System_Stage,
	domain:     System_Domain,
	flags:      System_Flags,
}

//* SYSTEM ENTRY
//
// System_Entry is the scheduler-side view of a registered system. The
// engine collects these from each module's registration.systems during
// scheduler_build(). The engine assigns `id` sequentially as it walks
// the module list — the scheduler later uses these IDs as stable
// identifiers across a recompile.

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

//* OPAQUE HANDLES
World_Handle :: struct {
	ptr: rawptr,
}
Engine_Handle :: struct {
	ptr: rawptr,
}

//* EXTERNAL NODE HANDLE
//
// External_Node_Handle is the ABI-stable handle BF_GPU / BF_Net / BF_Audio
// pass through the Scheduler_Service vtable to attach waits/signals to
// external synchronization nodes (GPU fences, async reads, OS events,
// audio callbacks, asset stream completions, editor background jobs).
// The layout must match BF_DAG's internal hm.Handle32 (idx: u16,
// gen: u16) so a value handed out by external_create can be resolved
// by external_wait/signal/etc. inside BF_DAG without translation.
External_Node_Handle :: struct {
	idx: u16,
	gen: u16,
}

EXTERNAL_NODE_HANDLE_INVALID :: External_Node_Handle{}

//* SCHEDULER SERVICE NAME
//
// The single, engine-wide name of the Scheduler_Service vtable. Modules
// look this up via service_find and cast the instance to
// ^Scheduler_Service. Defined here (not in BF_DAG) so modules that
// consume the service do not need a package dependency on BF_DAG.
BF_DAG_SCHEDULER_SERVICE_NAME :: "BF_DAG.Scheduler"

//* PRE-FRAME HOOK
//
// A pre-frame hook runs at the start of each scheduler frame, BEFORE
// frame_active is set, while external-node state is still mutable.
// Hooks let a renderer, asset streamer, or network layer attach
// per-frame external waits without taking a package dependency on
// BF_DAG.
//
// user_data is opaque to the scheduler; the hook's owner passes it
// through so the renderer can stash its own context (e.g. its
// pre-resolved system names, its GPU completion external handle).
Scheduler_Pre_Frame_Hook :: proc(runtime: rawptr, user_data: rawptr)

//* FRAME CONTEXT
// Scheduler_Frame is the per-frame state shared by every system in a
// frame. Systems receive a ^Scheduler_System_Context as their rawptr
// and read `ctx.frame` to reach it.
Scheduler_Frame :: struct {
	world:       World_Handle,
	engine:      Engine_Handle,
	dt:          f32,
	frame_index: u64,
	// target_frame_ms is the frame budget the engine wants the scheduler to
	// hold for its over-budget warning, derived from the frame-rate cap /
	// vsync preference. 0 leaves BF_DAG on its 60 Hz default.
	target_frame_ms: f32,
}

//* SYSTEM EXECUTION CONTEXT
// This is created by the scheduler for each system invocation.
//
// `worker_id` is the worker that ACTUALLY claimed/executed the DAG node.
// It must not be confused with Frame_DAG.owner_worker or preferred_worker.
//
// The context is execution-local and must not be retained by a system.
// Execution-local state supplied by BF_DAG.
Scheduler_System_Context :: struct {
	frame:     ^Scheduler_Frame,
	worker_id: int,
}

//* PARALLEL FOR
//
// Scheduler_Parallel_For_Proc is invoked for a contiguous sub-range
// [begin, end) of a parallel-for split. It may run concurrently on several
// worker threads, so `user` must point at state the callback can partition
// safely. `worker_id` identifies the worker that actually ran the chunk.
Scheduler_Parallel_For_Proc :: proc(user: rawptr, begin, end: int, worker_id: int)

//* SCHEDULER SERVICE VTABLE
//
// Scheduler_Service is the vtable the engine calls into once all modules
// have registered their systems. Registered under the service name
// "BF_DAG.Scheduler" by the BF_DAG module.
//
// All procs take ^Scheduler_Service rather than rawptr so BF_DAG's
// implementation can recover the typed vtable from `service.instance`.
// Cross-ABI data (System_Entry slice, Scheduler_Frame) is passed as
// rawptr + length — both ends agree on the layout because the types
// live here in Core.
Scheduler_Service :: struct {
	instance:      rawptr,
	// build compiles a Frame_DAG from the systems the engine gathered
	// from every loaded module.
	//   systems_ptr / systems_count : []System_Entry
	//   deps_ptr / deps_count       : []System_Dependency
	// The caller owns the slices; the service does NOT free them.
	build:         proc(
		service: ^Scheduler_Service,
		systems_ptr: rawptr,
		systems_count: int,
		deps_ptr: rawptr,
		deps_count: int,
		allocator: mem.Allocator,
	) -> bool,
	// begin_frame resets per-frame runtime state and enqueues root nodes.
	// frame_ptr points at a caller-owned Scheduler_Frame whose storage
	// must outlive the matching wait() call.
	begin_frame:   proc(service: ^Scheduler_Service, frame_ptr: rawptr),
	// run drains the DAG on the calling (main) thread.
	run:           proc(service: ^Scheduler_Service),
	// wait blocks the calling thread until every worker (including
	// the main worker that ran `run`) has finished the current frame.
	wait:          proc(service: ^Scheduler_Service),
	// start_workers spawns the worker thread pool. Must be called
	// after build() and before the first begin_frame().
	start_workers: proc(service: ^Scheduler_Service),
	// destroy tears the scheduler down. Called by the service registry
	// via Service_Registration.destroy.
	destroy:       proc(service: ^Scheduler_Service),
	worker_count:  proc(service: ^Scheduler_Service) -> int,

	// ---------------------------------------------------------------
	// External-node API. Modules use these to wire meaningful external
	// synchronization boundaries (GPU fences, async reads, OS events,
	// asset stream completions) into the DAG. See BF_DAG/external.odin
	// for the full semantics of each operation.
	// ---------------------------------------------------------------

	// external_create allocates a new external node and returns its
	// handle. The returned handle is `EXTERNAL_NODE_HANDLE_INVALID` on
	// failure; otherwise it must be destroyed with external_destroy.
	external_create: proc(service: ^Scheduler_Service) -> External_Node_Handle,

	// external_destroy frees an external node. Pending waiters are
	// gracefully cancelled so they don't deadlock the next frame.
	external_destroy: proc(service: ^Scheduler_Service, handle: External_Node_Handle) -> bool,

	// external_signal marks the external node as signaled. If the node
	// has any registered waiters they are released (their DAG node's
	// remaining counter is decremented); subsequent waits on the same
	// node short-circuit until external_reset is called.
	external_signal: proc(service: ^Scheduler_Service, handle: External_Node_Handle) -> bool,

	// external_reset clears the signaled flag so the node can be
	// waited on again. Call this once per frame after a frame's
	// downstream work has been satisfied (e.g. after the present
	// step or at the start of the next frame, depending on the
	// ownership model). Returns false if the handle is stale.
	external_reset: proc(service: ^Scheduler_Service, handle: External_Node_Handle) -> bool,

	// external_wait_for_system_name attaches an external wait on
	// `handle` to the DAG node whose System_Entry.name matches
	// `system_name`. Must be called from a pre-frame hook (or before
	// the frame is otherwise active). Returns false if the system
	// name is unknown, the handle is stale, or the node has already
	// advanced past NODE_WAITING.
	external_wait_for_system_name: proc(
		service: ^Scheduler_Service,
		handle: External_Node_Handle,
		system_name: cstring,
	) -> bool,

	// register_pre_frame_hook schedules `hook` to run inside
	// begin_frame, before the frame becomes active. Multiple hooks
	// fire in registration order. Returns true on success.
	register_pre_frame_hook: proc(
		service: ^Scheduler_Service,
		hook: Scheduler_Pre_Frame_Hook,
		user_data: rawptr,
	) -> bool,

	// parallel_for splits [begin, end) into chunks of at least `grain`
	// elements and runs them on the worker pool. The calling worker runs
	// chunks too and returns only once every chunk has completed. `worker_id`
	// is the id of the calling worker (from Scheduler_System_Context).
	//
	// The callback is data-parallel: it may be entered concurrently from
	// multiple workers, and the caller must not rely on chunk order.
	parallel_for: proc(
		service: ^Scheduler_Service,
		begin: int,
		end: int,
		grain: int,
		fn: Scheduler_Parallel_For_Proc,
		user: rawptr,
		worker_id: int,
	),
}

//* HELPERS
scheduler_service_worker_count :: proc(service: ^Scheduler_Service) -> int {
	if service == nil || service.worker_count == nil do return 0
	return service.worker_count(service)
}

// scheduler_service_parallel_for is the nil-safe entry point for modules that
// only hold a service pointer. It forwards to the vtable's parallel_for.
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

//* ACCESS MASKS
ACCESS_MASK_WORD_BITS :: 64
ACCESS_MASK_WORD_COUNT :: 4
ACCESS_MASK_CAPACITY :: ACCESS_MASK_WORD_BITS * ACCESS_MASK_WORD_COUNT

Access_Mask :: struct {
	words: [ACCESS_MASK_WORD_COUNT]u64,
}

// EDITOR_ACCESS_LEVEL_TERRAIN serialises two same-stage editor systems: the
// level extension writes it when it mutates the heightfield, and BF_Editor's
// UiStep reads it because its viewport pick calls the extension's terrain pick
// provider. Without the edge the two could run concurrently and read the
// heightfield while it is being sculpted or moved.
EDITOR_ACCESS_LEVEL_TERRAIN :: u32(240)

// MAPDB_ACCESS_CHUNK_STATE gates chunk residency and state bits: the streaming
// plan system reads it, the stream apply system writes it. MAPDB_ACCESS_STREAM_PLAN
// is the plan buffer: the plan system writes it and the apply system reads it.
// Together the masks serialize plan -> apply inside .PreUpdate and keep any
// other chunk mutator from running concurrently with either.
MAPDB_ACCESS_CHUNK_STATE :: u32(241)
MAPDB_ACCESS_STREAM_PLAN :: u32(242)

// PHYSICS_ACCESS_WORLD gates the fixed-step physics simulation. Character
// movement performs swept queries and body writes through the physics service
// outside the fixed step, so it shares this access word.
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
