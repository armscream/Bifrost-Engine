// Engine/src/Core/editor_job.odin
//
// Reusable long-job helper for editor tools. A job runs on its own worker
// thread and gates one named DAG system node through a BF_DAG external node:
// while the job runs, the consumer system does not start, and the frame the job
// completes the consumer runs once with the result.
//
// Lifetime: register_pre_frame_hook has no unregister, so the Editor_Job storage
// must stay valid for the editor session. Call editor_job_destroy before the
// scheduler shuts down and keep the struct alive (a module global is the normal
// choice); a destroyed job leaves an inert hook that returns immediately.
package Core

import "base:runtime"
import "core:log"
import "core:sync"
import "core:thread"

// Editor_Job_Proc runs on the job's worker thread. It must not touch UI,
// MapDB or Level extension state; use editor_job_cancelled to poll for a
// cancel request and publish results through `user` before returning.
Editor_Job_Proc :: proc(user: rawptr, job: ^Editor_Job)

Editor_Job :: struct {
	service:     ^Scheduler_Service,
	system_name: cstring,
	handle:      External_Node_Handle,
	thread:      ^thread.Thread,
	user:        rawptr,
	run:         Editor_Job_Proc,
	initialized: bool,
	wait_failed: bool,

	// Worker -> consumer handoff. done is published before running is cleared.
	cancel:  b32,
	done:    b32,
	running: b32,
}

// editor_job_init_global binds to the engine's scheduler service. This works
// after scheduler_build; extension activation runs earlier.
editor_job_init_global :: proc(job: ^Editor_Job, system_name: cstring) -> bool {
	return editor_job_init(job, engine_scheduler_get(), system_name)
}

// editor_job_init_registry resolves the scheduler from a service registry. This
// is the entry point for an editor extension: pass the registry from
// Lib_Context in module_register, before engine_scheduler_get is populated.
editor_job_init_registry :: proc(
	job: ^Editor_Job,
	registry: ^Service_Registry,
	system_name: cstring,
) -> bool {
	if registry == nil do return false
	handle, ok := service_find(registry, BF_DAG_SCHEDULER_SERVICE_NAME)
	if !ok do return false
	instance := service_get(registry, handle)
	if instance == nil do return false
	return editor_job_init(job, cast(^Scheduler_Service)instance, system_name)
}

// editor_job_init allocates the external node and registers the pre-frame hook.
// Pass engine_scheduler_get() from an editor extension. Returns false when the
// scheduler is unavailable or lacks the external-node surface.
editor_job_init :: proc(
	job: ^Editor_Job,
	service: ^Scheduler_Service,
	system_name: cstring,
) -> bool {
	if job == nil || service == nil || system_name == nil do return false
	if job.initialized do return true

	if service.external_create == nil ||
	   service.external_destroy == nil ||
	   service.external_signal == nil ||
	   service.external_reset == nil ||
	   service.external_wait_for_system_name == nil ||
	   service.register_pre_frame_hook == nil {
		return false
	}

	job.service = service
	job.system_name = system_name
	job.handle = service.external_create(service)
	if job.handle == EXTERNAL_NODE_HANDLE_INVALID {
		job.service = nil
		job.system_name = nil
		return false
	}
	if !service.register_pre_frame_hook(service, editor_job_pre_frame, rawptr(job)) {
		service.external_destroy(service, job.handle)
		job.handle = EXTERNAL_NODE_HANDLE_INVALID
		job.service = nil
		job.system_name = nil
		return false
	}
	job.initialized = true
	job.wait_failed = false
	return true
}

// editor_job_start begins one job. An older finished thread is reaped first; a
// job that is still running rejects the start instead of running two at once.
editor_job_start :: proc(job: ^Editor_Job, run: Editor_Job_Proc, user: rawptr) -> bool {
	if job == nil || !job.initialized || run == nil do return false
	if sync.atomic_load(&job.running) != false do return false

	editor_job_reap(job)
	if job.service != nil && job.handle != EXTERNAL_NODE_HANDLE_INVALID {
		job.service.external_reset(job.service, job.handle)
	}

	job.user = user
	job.run = run
	sync.atomic_store(&job.cancel, false)
	sync.atomic_store(&job.done, false)
	sync.atomic_store(&job.running, true)
	job.thread = thread.create_and_start_with_poly_data(job, editor_job_worker)
	if job.thread == nil {
		sync.atomic_store(&job.running, false)
		return false
	}
	return true
}

// editor_job_consume reaps a finished job and resets its external node so the
// next job can gate the same system again. Returns true once per completed job.
editor_job_consume :: proc(job: ^Editor_Job) -> bool {
	if job == nil || !job.initialized do return false
	if sync.atomic_load(&job.done) == false do return false

	editor_job_reap(job)
	if job.service != nil && job.handle != EXTERNAL_NODE_HANDLE_INVALID {
		job.service.external_reset(job.service, job.handle)
	}
	return true
}

// editor_job_cancel asks the job to stop. The job must poll
// editor_job_cancelled; cancel also releases a gated consumer so it can show
// the request instead of waiting for the worker to exit.
editor_job_cancel :: proc(job: ^Editor_Job) {
	if job == nil || !job.initialized do return
	sync.atomic_store(&job.cancel, true)
	if job.service != nil && job.handle != EXTERNAL_NODE_HANDLE_INVALID {
		job.service.external_signal(job.service, job.handle)
	}
}

editor_job_running :: proc(job: ^Editor_Job) -> bool {
	return job != nil && sync.atomic_load(&job.running) != false
}

editor_job_done :: proc(job: ^Editor_Job) -> bool {
	return job != nil && sync.atomic_load(&job.done) != false
}

editor_job_cancelled :: proc(job: ^Editor_Job) -> bool {
	return job != nil && sync.atomic_load(&job.cancel) != false
}

// editor_job_destroy cancels a running job, joins the worker and frees the
// external node. The pre-frame hook stays registered but sees initialized=false
// and returns immediately.
editor_job_destroy :: proc(job: ^Editor_Job) {
	if job == nil do return
	if job.initialized {
		sync.atomic_store(&job.cancel, true)
	}
	editor_job_reap(job)
	if job.service != nil && job.handle != EXTERNAL_NODE_HANDLE_INVALID {
		job.service.external_destroy(job.service, job.handle)
	}
	job.service = nil
	job.system_name = nil
	job.handle = EXTERNAL_NODE_HANDLE_INVALID
	job.user = nil
	job.run = nil
	job.initialized = false
	job.wait_failed = false
	sync.atomic_store(&job.cancel, false)
	sync.atomic_store(&job.done, false)
	sync.atomic_store(&job.running, false)
}

@(private)
editor_job_reap :: proc(job: ^Editor_Job) {
	if job.thread == nil do return
	thread.join(job.thread)
	thread.destroy(job.thread)
	job.thread = nil
}

@(private)
editor_job_worker :: proc(job: ^Editor_Job) {
	context = runtime.default_context()
	defer {
		sync.atomic_store(&job.done, true)
		sync.atomic_store(&job.running, false)
	}
	if job.run != nil do job.run(job.user, job)
}

// editor_job_pre_frame attaches the job's completion gate to its consumer node.
// It runs before frame_active is set, which is the only place the external wait
// may be armed. A finished job is signaled first so the node runs this frame.
@(private)
editor_job_pre_frame :: proc(runtime_ptr: rawptr, user_data: rawptr) {
	_ = runtime_ptr
	job := cast(^Editor_Job)user_data
	if job == nil || !job.initialized do return
	if job.service == nil || job.handle == EXTERNAL_NODE_HANDLE_INVALID do return
	if sync.atomic_load(&job.running) == false && sync.atomic_load(&job.done) == false do return

	if sync.atomic_load(&job.done) != false {
		job.service.external_signal(job.service, job.handle)
	}
	if sync.atomic_load(&job.running) != false {
		if !job.service.external_wait_for_system_name(job.service, job.handle, job.system_name) {
			if !job.wait_failed {
				job.wait_failed = true
				log.warnf(
					"[EditorJob] consumer system %q not found; the job gate is inactive",
					string(job.system_name),
				)
			}
		}
	}
}
