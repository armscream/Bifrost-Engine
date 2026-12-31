package Editor_Job

import "base:runtime"
import "core:log"
import "core:sync"
import "core:thread"

import Core ".."

Editor_Job_Proc :: proc(user: rawptr, job: ^Editor_Job)

Editor_Job :: struct {
	service:     ^Core.Scheduler_Service,
	system_name: cstring,
	handle:      Core.External_Node_Handle,
	thread:      ^thread.Thread,
	user:        rawptr,
	run:         Editor_Job_Proc,
	initialized: bool,
	wait_failed: bool,

	cancel:  b32,
	done:    b32,
	running: b32,
}

editor_job_init_global :: proc(job: ^Editor_Job, system_name: cstring) -> bool {
	return editor_job_init(job, Core.scheduler_service_get(), system_name)
}

editor_job_init_registry :: proc(
	job: ^Editor_Job,
	registry: ^Core.Service_Registry,
	system_name: cstring,
) -> bool {
	if registry == nil do return false
	handle, ok := Core.service_find(registry, Core.BF_DAG_SCHEDULER_SERVICE_NAME)
	if !ok do return false
	instance := Core.service_get(registry, handle)
	if instance == nil do return false
	return editor_job_init(job, cast(^Core.Scheduler_Service)instance, system_name)
}

editor_job_init :: proc(
	job: ^Editor_Job,
	service: ^Core.Scheduler_Service,
	system_name: cstring,
) -> bool {
	if job == nil || service == nil || system_name == nil do return false
	if job.initialized do return true

	if service.external_create == nil ||
	   service.external_destroy == nil ||
	   service.external_signal == nil ||
	   service.external_reset == nil ||
	   service.external_wait_async_for_system_name == nil ||
	   service.register_pre_frame_hook == nil {
		return false
	}

	job.service = service
	job.system_name = system_name
	job.handle = service.external_create(service)
	if job.handle == Core.EXTERNAL_NODE_HANDLE_INVALID {
		job.service = nil
		job.system_name = nil
		return false
	}
	if !service.register_pre_frame_hook(service, editor_job_pre_frame, rawptr(job)) {
		service.external_destroy(service, job.handle)
		job.handle = Core.EXTERNAL_NODE_HANDLE_INVALID
		job.service = nil
		job.system_name = nil
		return false
	}
	job.initialized = true
	job.wait_failed = false
	return true
}

editor_job_start :: proc(job: ^Editor_Job, run: Editor_Job_Proc, user: rawptr) -> bool {
	if job == nil || !job.initialized || run == nil do return false
	if sync.atomic_load(&job.running) != false do return false

	editor_job_reap(job)
	if job.service != nil && job.handle != Core.EXTERNAL_NODE_HANDLE_INVALID {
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

editor_job_consume :: proc(job: ^Editor_Job) -> bool {
	if job == nil || !job.initialized do return false
	if sync.atomic_load(&job.done) == false do return false

	editor_job_reap(job)
	if job.service != nil && job.handle != Core.EXTERNAL_NODE_HANDLE_INVALID {
		job.service.external_reset(job.service, job.handle)
	}
	return true
}

editor_job_cancel :: proc(job: ^Editor_Job) {
	if job == nil || !job.initialized do return
	sync.atomic_store(&job.cancel, true)
	if job.service != nil && job.handle != Core.EXTERNAL_NODE_HANDLE_INVALID {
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

editor_job_destroy :: proc(job: ^Editor_Job) {
	if job == nil do return
	if job.initialized {
		sync.atomic_store(&job.cancel, true)
	}
	editor_job_reap(job)
	if job.service != nil {
		// The pre-frame hook stores `job` as user data; leaving it registered
		// after the owner frees the struct fires callbacks into freed memory.
		if job.service.unregister_pre_frame_hook != nil {
			_ = job.service.unregister_pre_frame_hook(
				job.service, editor_job_pre_frame, rawptr(job),
			)
		}
		if job.handle != Core.EXTERNAL_NODE_HANDLE_INVALID {
			job.service.external_destroy(job.service, job.handle)
		}
	}
	job.service = nil
	job.system_name = nil
	job.handle = Core.EXTERNAL_NODE_HANDLE_INVALID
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
		sync.atomic_store(&job.running, false)
		sync.atomic_store(&job.done, true)
		// Wake the consumer gate from the worker: waiting for the next pre-frame
		// hook deadlocks the frame that armed the external dependency.
		if job.service != nil && job.handle != Core.EXTERNAL_NODE_HANDLE_INVALID {
			job.service.external_signal(job.service, job.handle)
		}
	}
	if job.run != nil do job.run(job.user, job)
}

@(private)
editor_job_pre_frame :: proc(runtime_ptr: rawptr, user_data: rawptr) {
	_ = runtime_ptr
	job := cast(^Editor_Job)user_data
	if job == nil || !job.initialized do return
	if job.service == nil || job.handle == Core.EXTERNAL_NODE_HANDLE_INVALID do return
	if sync.atomic_load(&job.running) == false && sync.atomic_load(&job.done) == false do return

	if sync.atomic_load(&job.done) != false {
		job.service.external_signal(job.service, job.handle)
	}
	if sync.atomic_load(&job.running) != false {
		// Use the non-blocking gate: the consumer DAG task is skipped while the
		// job runs but the frame is never held waiting for the worker.
		if !job.service.external_wait_async_for_system_name(job.service, job.handle, job.system_name) {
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
