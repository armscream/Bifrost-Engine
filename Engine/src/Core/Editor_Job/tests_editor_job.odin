// Engine/src/Core/tests_editor_job.odin
//
// The editor job helper is tested against a fake Scheduler_Service so the
// external-node handshake is observable without starting BF_DAG.
package Editor_Job

import "core:sync"
import "core:testing"
import "core:time"

import Core ".."

Job_Test_State :: struct {
	hook:      Core.Scheduler_Pre_Frame_Hook,
	hook_user: rawptr,
	created:     int,
	waits:       int,
	async_waits: int,
	signals:     int,
	resets:      int,
	destroyed:   int,
	unregisters: int,
	signaled:    bool,
}

job_test_create :: proc(service: ^Core.Scheduler_Service) -> Core.External_Node_Handle {
	st := cast(^Job_Test_State)service.instance
	st.created += 1
	return Core.External_Node_Handle{idx = 1, gen = 1}
}

job_test_destroy :: proc(service: ^Core.Scheduler_Service, handle: Core.External_Node_Handle) -> bool {
	st := cast(^Job_Test_State)service.instance
	st.destroyed += 1
	return true
}

job_test_signal :: proc(service: ^Core.Scheduler_Service, handle: Core.External_Node_Handle) -> bool {
	st := cast(^Job_Test_State)service.instance
	if !st.signaled {
		st.signals += 1
		st.signaled = true
	}
	return true
}

job_test_reset :: proc(service: ^Core.Scheduler_Service, handle: Core.External_Node_Handle) -> bool {
	st := cast(^Job_Test_State)service.instance
	st.signaled = false
	st.resets += 1
	return true
}

job_test_wait :: proc(
	service: ^Core.Scheduler_Service,
	handle: Core.External_Node_Handle,
	system_name: cstring,
) -> bool {
	st := cast(^Job_Test_State)service.instance
	st.waits += 1
	return true
}

job_test_wait_async :: proc(
	service: ^Core.Scheduler_Service,
	handle: Core.External_Node_Handle,
	system_name: cstring,
) -> bool {
	st := cast(^Job_Test_State)service.instance
	st.async_waits += 1
	return true
}

job_test_register_hook :: proc(
	service: ^Core.Scheduler_Service,
	hook: Core.Scheduler_Pre_Frame_Hook,
	user_data: rawptr,
) -> bool {
	st := cast(^Job_Test_State)service.instance
	st.hook = hook
	st.hook_user = user_data
	return true
}

job_test_unregister_hook :: proc(
	service: ^Core.Scheduler_Service,
	hook: Core.Scheduler_Pre_Frame_Hook,
	user_data: rawptr,
) -> bool {
	st := cast(^Job_Test_State)service.instance
	if st.hook != hook || st.hook_user != user_data do return false
	st.hook = nil
	st.hook_user = nil
	st.unregisters += 1
	return true
}

@(private)
job_test_service :: proc(state: ^Job_Test_State) -> Core.Scheduler_Service {
	return Core.Scheduler_Service {
		instance                      = rawptr(state),
		external_create               = job_test_create,
		external_destroy              = job_test_destroy,
		external_signal               = job_test_signal,
		external_reset                = job_test_reset,
		external_wait_for_system_name = job_test_wait,
		external_wait_async_for_system_name = job_test_wait_async,
		register_pre_frame_hook       = job_test_register_hook,
		unregister_pre_frame_hook     = job_test_unregister_hook,
	}
}

@(private)
job_test_wait_done :: proc(job: ^Editor_Job) -> bool {
	for _ in 0 ..< 2000 {
		if editor_job_done(job) do return true
		time.sleep(time.Millisecond)
	}
	return editor_job_done(job)
}

Job_Test_Payload :: struct {
	release: b32,
	value:   i32,
}

job_test_blocking_proc :: proc(user: rawptr, job: ^Editor_Job) {
	payload := cast(^Job_Test_Payload)user
	for sync.atomic_load(&payload.release) == false {
		if editor_job_cancelled(job) do return
		time.sleep(time.Millisecond)
	}
	payload.value = 42
}

job_test_cancel_proc :: proc(user: rawptr, job: ^Editor_Job) {
	_ = user
	for _ in 0 ..< 2000 {
		if editor_job_cancelled(job) do return
		time.sleep(time.Millisecond)
	}
}

@(test)
test_editor_job_gates_consumer_and_resets :: proc(t: ^testing.T) {
	state: Job_Test_State
	service := job_test_service(&state)

	job: Editor_Job
	testing.expect(t, editor_job_init(&job, &service, "Test.Consumer"), "init succeeds")
	testing.expect(t, state.created == 1, "one external node")
	testing.expect(t, state.hook != nil, "a pre-frame hook is registered")
	defer editor_job_destroy(&job)

	payload := Job_Test_Payload{}
	testing.expect(t, editor_job_start(&job, job_test_blocking_proc, &payload), "job starts")
	testing.expect(t, editor_job_running(&job), "job reports running")

	// While the job runs, the hook attaches the non-blocking gate to the consumer.
	state.hook(nil, state.hook_user)
	testing.expect(t, state.async_waits > 0, "async gate attached while running")
	testing.expect_value(t, state.waits, 0)
	testing.expect(t, state.signals == 0, "not signaled while running")

	sync.atomic_store(&payload.release, true)
	testing.expect(t, job_test_wait_done(&job), "job finishes")

	// The next frame signals the node so the consumer runs.
	state.hook(nil, state.hook_user)
	testing.expect(t, state.signals > 0, "signaled after completion")
	testing.expect(t, editor_job_done(&job), "done is visible to the consumer")

	testing.expect(t, editor_job_consume(&job), "consume reports the completion")
	testing.expect(t, state.resets > 0, "consume resets the external node")
	testing.expect_value(t, payload.value, i32(42))
	testing.expect(t, !editor_job_running(&job), "no longer running")
}

@(test)
test_editor_job_worker_signals_completion :: proc(t: ^testing.T) {
	state: Job_Test_State
	service := job_test_service(&state)

	job: Editor_Job
	testing.expect(t, editor_job_init(&job, &service, "Test.Consumer"), "init succeeds")
	defer editor_job_destroy(&job)

	payload := Job_Test_Payload{}
	sync.atomic_store(&payload.release, true)
	testing.expect(t, editor_job_start(&job, job_test_blocking_proc, &payload), "job starts")
	testing.expect(t, job_test_wait_done(&job), "job finishes")
	for _ in 0 ..< 2000 {
		if state.signals > 0 do break
		time.sleep(time.Millisecond)
	}
	testing.expect(t, state.signals > 0, "worker releases the scheduler gate without waiting for a pre-frame hook")
	testing.expect(t, editor_job_consume(&job), "consume reports the completion")
}

@(test)
test_editor_job_cancel_reaches_worker :: proc(t: ^testing.T) {
	state: Job_Test_State
	service := job_test_service(&state)

	job: Editor_Job
	testing.expect(t, editor_job_init(&job, &service, "Test.Consumer"), "init succeeds")
	defer editor_job_destroy(&job)

	testing.expect(t, editor_job_start(&job, job_test_cancel_proc, nil), "job starts")
	editor_job_cancel(&job)
	testing.expect(t, editor_job_cancelled(&job), "cancel flag is visible")
	testing.expect(t, job_test_wait_done(&job), "cancelled job exits")
	testing.expect(t, editor_job_consume(&job), "consume after cancel")
}

@(test)
test_editor_job_destroy_unregisters_hook :: proc(t: ^testing.T) {
	state: Job_Test_State
	service := job_test_service(&state)

	job: Editor_Job
	testing.expect(t, editor_job_init(&job, &service, "Test.Consumer"), "init succeeds")
	testing.expect(t, state.hook != nil, "hook registered on init")

	editor_job_destroy(&job)
	testing.expect_value(t, state.unregisters, 1)
	testing.expect(t, state.hook == nil, "hook unregistered on destroy")
	testing.expect_value(t, state.destroyed, 1)
}

@(test)
test_editor_job_rejects_start_while_running :: proc(t: ^testing.T) {
	state: Job_Test_State
	service := job_test_service(&state)

	job: Editor_Job
	testing.expect(t, editor_job_init(&job, &service, "Test.Consumer"), "init succeeds")
	defer editor_job_destroy(&job)

	payload := Job_Test_Payload{}
	testing.expect(t, editor_job_start(&job, job_test_blocking_proc, &payload), "first start")
	testing.expect(t, !editor_job_start(&job, job_test_blocking_proc, &payload), "second start rejected")

	sync.atomic_store(&payload.release, true)
	testing.expect(t, job_test_wait_done(&job), "job finishes")
	_ = editor_job_consume(&job)
}
