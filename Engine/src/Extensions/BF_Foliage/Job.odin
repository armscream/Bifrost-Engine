// Asynchronous foliage generation and bake jobs. Each request runs on a
// persistent Editor_Job against a heap-owned species snapshot so the editor
// keeps responding and stale or cancelled results are discarded on consume.
package BF_Foliage

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:time"

import EditorJob "../../Core/Editor_Job"

FOLIAGE_JOB_SYSTEM_NAME :: "BF_Foliage.JobStep"

Foliage_Job_Kind :: enum u8 {
	Generate,
	Bake,
}

Foliage_Bake_Context :: struct {
	split:               bool,
	stem:                string,
	mesh_path:           string,
	model_path:          string,
	skeleton_path:       string,
	animation_path:      string,
	trunk_mesh_path:     string,
	trunk_model_path:    string,
	branch_mesh_path:    string,
	branch_model_path:   string,
	mesh_source:         string,
	trunk_mesh_source:   string,
	branch_mesh_source:  string,
	skeleton_source:     string,
	model_source:        string,
	trunk_model_source:  string,
	branch_model_source: string,
}

Foliage_Job :: struct {
	editor:          EditorJob.Editor_Job,
	kind:            Foliage_Job_Kind,
	request_id:      u64,
	variant_active:  bool,
	variant_index:   u32,
	asset_root:      string, // owned; resolves modular attachment sources
	species:         Foliage_Species, // owned heap snapshot
	bake:            Foliage_Bake_Context,
	generation:      Foliage_Generation,
	bake_result:     Foliage_Bake_Result,
	have_generation: bool,
	have_bake:       bool,
	cancelled:       bool,
	elapsed_ms:      f64,
}

Foliage_Pending_Preview :: struct {
	active:         bool,
	request_id:     u64,
	variant_active: bool,
	variant_index:  u32,
	asset_root:     string, // owned
	species:        Foliage_Species, // owned heap snapshot
}

Foliage_Job_Runtime :: struct {
	initialized:       bool,
	preview:           Foliage_Job,
	preview_active:    bool,
	pending_preview:   Foliage_Pending_Preview,
	bake:              Foliage_Job,
	bake_active:       bool,
	scheduler_ready:   bool,
	scheduler_checked: bool,
}

FOLIAGE_JOBS: Foliage_Job_Runtime

foliage_bake_context_free :: proc(ctx: ^Foliage_Bake_Context, allocator: mem.Allocator) {
	if ctx == nil do return
	for field in ([]string{
		ctx.stem,
		ctx.mesh_path,
		ctx.model_path,
		ctx.skeleton_path,
		ctx.animation_path,
		ctx.trunk_mesh_path,
		ctx.trunk_model_path,
		ctx.branch_mesh_path,
		ctx.branch_model_path,
		ctx.mesh_source,
		ctx.trunk_mesh_source,
		ctx.branch_mesh_source,
		ctx.skeleton_source,
		ctx.model_source,
		ctx.trunk_model_source,
		ctx.branch_model_source,
	}) {
		if len(field) > 0 do delete(field, allocator)
	}
	ctx^ = {}
}

@(private = "file")
foliage_bake_join :: proc(parts: []string, allocator: mem.Allocator) -> string {
	joined, err := filepath.join(parts, allocator)
	if err != nil do return ""
	return joined
}

@(private = "file")
foliage_bake_join_named :: proc(
	dir, stem, suffix, ext: string,
	allocator: mem.Allocator,
) -> string {
	buf: [320]u8
	name := fmt.bprintf(buf[:], "%s%s.%s", stem, suffix, ext)
	return foliage_bake_join({dir, name}, allocator)
}

// foliage_bake_context_init resolves the asset output folders and owned path
// slices for one bake. It runs on the calling thread before the job starts.
foliage_bake_context_init :: proc(
	ctx: ^Foliage_Bake_Context,
	species: ^Foliage_Species,
	asset_root: string,
	allocator: mem.Allocator,
) -> bool {
	if ctx == nil || species == nil || len(asset_root) == 0 do return false
	ctx^ = {}
	ok := false
	defer {
		if !ok do foliage_bake_context_free(ctx, allocator)
	}

	foliage_dir := foliage_bake_join({asset_root, "foliage"}, allocator)
	if len(foliage_dir) == 0 do return false
	defer delete(foliage_dir, allocator)
	meshes_dir := foliage_bake_join({foliage_dir, "meshes"}, allocator)
	models_dir := foliage_bake_join({foliage_dir, "models"}, allocator)
	skeletons_dir := foliage_bake_join({foliage_dir, "skeletons"}, allocator)
	animations_dir := foliage_bake_join({foliage_dir, "animations"}, allocator)
	defer delete(meshes_dir, allocator)
	defer delete(models_dir, allocator)
	defer delete(skeletons_dir, allocator)
	defer delete(animations_dir, allocator)
	if len(meshes_dir) == 0 || len(models_dir) == 0 ||
	   len(skeletons_dir) == 0 || len(animations_dir) == 0 {
		return false
	}
	for dir in ([]string{meshes_dir, models_dir, skeletons_dir, animations_dir}) {
		if err := os.make_directory_all(dir); err != nil do return false
	}

	stem_name := species.output.name
	if len(stem_name) == 0 do stem_name = species.name
	stem := foliage_safe_stem(stem_name, allocator)
	if len(stem) == 0 do return false
	ctx.stem = stem
	ctx.split = species.parts.separate_trunk_branches

	ctx.mesh_path = foliage_bake_join_named(meshes_dir, stem, "", "bmesh", allocator)
	ctx.model_path = foliage_bake_join_named(models_dir, stem, "", "bmodel", allocator)
	ctx.skeleton_path = foliage_bake_join_named(skeletons_dir, stem, "", "bSK", allocator)
	ctx.animation_path = foliage_bake_join_named(animations_dir, stem, "", "bANIM", allocator)
	ctx.trunk_mesh_path = foliage_bake_join_named(meshes_dir, stem, "_trunk", "bmesh", allocator)
	ctx.trunk_model_path = foliage_bake_join_named(models_dir, stem, "_trunk", "bmodel", allocator)
	ctx.branch_mesh_path = foliage_bake_join_named(meshes_dir, stem, "_branch", "bmesh", allocator)
	ctx.branch_model_path = foliage_bake_join_named(models_dir, stem, "_branch", "bmodel", allocator)
	if len(ctx.mesh_path) == 0 || len(ctx.model_path) == 0 ||
	   len(ctx.skeleton_path) == 0 || len(ctx.animation_path) == 0 ||
	   len(ctx.trunk_mesh_path) == 0 || len(ctx.trunk_model_path) == 0 ||
	   len(ctx.branch_mesh_path) == 0 || len(ctx.branch_model_path) == 0 {
		return false
	}

	ctx.mesh_source = fmt.aprintf("foliage/meshes/%s.bmesh", stem, allocator = allocator)
	ctx.trunk_mesh_source = fmt.aprintf("foliage/meshes/%s_trunk.bmesh", stem, allocator = allocator)
	ctx.branch_mesh_source = fmt.aprintf("foliage/meshes/%s_branch.bmesh", stem, allocator = allocator)
	ctx.skeleton_source = fmt.aprintf("foliage/skeletons/%s.bSK", stem, allocator = allocator)
	ctx.model_source = fmt.aprintf("foliage/models/%s.bmodel", stem, allocator = allocator)
	ctx.trunk_model_source = fmt.aprintf("foliage/models/%s_trunk.bmodel", stem, allocator = allocator)
	ctx.branch_model_source = fmt.aprintf("foliage/models/%s_branch.bmodel", stem, allocator = allocator)
	ok = true
	return true
}

@(private)
foliage_job_reset :: proc(job: ^Foliage_Job) {
	if job == nil do return
	allocator := runtime.heap_allocator()
	foliage_species_free(&job.species, allocator)
	if len(job.asset_root) > 0 do delete(job.asset_root, allocator)
	foliage_bake_context_free(&job.bake, allocator)
	foliage_generation_free(&job.generation, allocator)
	foliage_bake_result_free(&job.bake_result, allocator)
	editor := job.editor
	job^ = Foliage_Job{editor = editor}
}

@(private)
foliage_job_execute :: proc(job: ^Foliage_Job) {
	if job == nil do return
	allocator := runtime.heap_allocator()
	saved_context := context
	context = runtime.default_context()
	context.allocator = allocator
	defer context = saved_context

	start := time.tick_now()
	cancel := &job.editor.cancel
	switch job.kind {
	case .Generate:
		job.generation = foliage_generate_with_root(&job.species, job.asset_root, allocator, cancel)
		job.have_generation = true
	case .Bake:
		job.generation = foliage_generate_with_root(&job.species, job.asset_root, allocator, cancel)
		job.have_generation = true
		if job.generation.cancelled || foliage_generation_cancelled(cancel) {
			job.cancelled = true
		} else if !job.generation.ok {
			foliage_cook_set_error(&job.bake_result, "foliage geometry is empty", allocator)
			job.have_bake = true
		} else if job.bake.split {
			job.bake_result = foliage_cook_bake_split(
				&job.species, &job.generation,
				job.bake.trunk_mesh_path, job.bake.trunk_model_path,
				job.bake.branch_mesh_path, job.bake.branch_model_path,
				job.bake.skeleton_path, job.bake.animation_path,
				job.bake.stem,
				job.bake.trunk_mesh_source, job.bake.branch_mesh_source,
				job.bake.skeleton_source,
				allocator, cancel, job.asset_root,
			)
			job.have_bake = true
			if job.bake_result.message == "cancelled" do job.cancelled = true
		} else {
			job.bake_result = foliage_cook_bake(
				&job.species, &job.generation,
				job.bake.mesh_path, job.bake.model_path,
				job.bake.skeleton_path, job.bake.animation_path,
				job.bake.stem, job.bake.mesh_source, job.bake.skeleton_source,
				allocator, cancel,
			)
			job.have_bake = true
			if job.bake_result.message == "cancelled" do job.cancelled = true
		}
	}
	job.elapsed_ms = time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
}

@(private)
foliage_job_worker :: proc(user: rawptr, _: ^EditorJob.Editor_Job) {
	if user == nil do return
	foliage_job_execute(cast(^Foliage_Job)user)
}

@(private)
foliage_job_init_one :: proc(job: ^EditorJob.Editor_Job) -> bool {
	if EXT.services != nil && EditorJob.editor_job_init_registry(job, EXT.services, FOLIAGE_JOB_SYSTEM_NAME) {
		return true
	}
	return EditorJob.editor_job_init_global(job, FOLIAGE_JOB_SYSTEM_NAME)
}

@(private)
foliage_jobs_ensure :: proc() -> bool {
	if !FOLIAGE_JOBS.scheduler_checked {
		FOLIAGE_JOBS.scheduler_checked = true
		preview_ok := foliage_job_init_one(&FOLIAGE_JOBS.preview.editor)
		bake_ok := preview_ok && foliage_job_init_one(&FOLIAGE_JOBS.bake.editor)
		if preview_ok && !bake_ok {
			EditorJob.editor_job_destroy(&FOLIAGE_JOBS.preview.editor)
			preview_ok = false
		}
		FOLIAGE_JOBS.scheduler_ready = preview_ok && bake_ok
		FOLIAGE_JOBS.initialized = true
	}
	return FOLIAGE_JOBS.scheduler_ready
}

@(private)
foliage_job_stop :: proc(job: ^Foliage_Job, active: ^bool) {
	if !active^ do return
	EditorJob.editor_job_cancel(&job.editor)
	for !EditorJob.editor_job_done(&job.editor) {
		time.sleep(time.Millisecond)
	}
	_ = EditorJob.editor_job_consume(&job.editor)
	active^ = false
	foliage_job_reset(job)
}

@(private)
foliage_pending_preview_clear :: proc() {
	if !FOLIAGE_JOBS.pending_preview.active do return
	heap := runtime.heap_allocator()
	foliage_species_free(&FOLIAGE_JOBS.pending_preview.species, heap)
	if len(FOLIAGE_JOBS.pending_preview.asset_root) > 0 {
		delete(FOLIAGE_JOBS.pending_preview.asset_root, heap)
	}
	FOLIAGE_JOBS.pending_preview = {}
}

// foliage_jobs_cancel_preview invalidates pending preview work and asks any
// running preview job to stop; the job step discards its result when done.
foliage_jobs_cancel_preview :: proc() {
	foliage_pending_preview_clear()
	if FOLIAGE_JOBS.preview_active {
		EditorJob.editor_job_cancel(&FOLIAGE_JOBS.preview.editor)
	}
}

// foliage_jobs_cancel_work drains both jobs synchronously so the editor state
// can be torn down safely (panel rebuild or unload).
foliage_jobs_cancel_work :: proc() {
	foliage_pending_preview_clear()
	foliage_job_stop(&FOLIAGE_JOBS.preview, &FOLIAGE_JOBS.preview_active)
	foliage_job_stop(&FOLIAGE_JOBS.bake, &FOLIAGE_JOBS.bake_active)
	foliage_job_reset(&FOLIAGE_JOBS.preview)
	foliage_job_reset(&FOLIAGE_JOBS.bake)
}

foliage_jobs_shutdown :: proc() {
	foliage_jobs_cancel_work()
	if FOLIAGE_JOBS.preview.editor.initialized {
		EditorJob.editor_job_destroy(&FOLIAGE_JOBS.preview.editor)
	}
	if FOLIAGE_JOBS.bake.editor.initialized {
		EditorJob.editor_job_destroy(&FOLIAGE_JOBS.bake.editor)
	}
	FOLIAGE_JOBS = {}
}

@(private)
foliage_jobs_start_pending_preview :: proc() {
	if !FOLIAGE_JOBS.pending_preview.active do return
	pending := FOLIAGE_JOBS.pending_preview
	FOLIAGE_JOBS.pending_preview = {}

	job := &FOLIAGE_JOBS.preview
	job.kind = .Generate
	job.request_id = pending.request_id
	job.variant_active = pending.variant_active
	job.variant_index = pending.variant_index
	job.asset_root = pending.asset_root
	job.species = pending.species
	job.generation = {}
	job.have_generation = false
	job.cancelled = false
	job.elapsed_ms = 0
	sync.atomic_store(&job.editor.cancel, false)
	if foliage_jobs_ensure() && EditorJob.editor_job_start(&job.editor, foliage_job_worker, rawptr(job)) {
		FOLIAGE_JOBS.preview_active = true
		return
	}

	foliage_job_execute(job)
	foliage_preview_finish(job)
	foliage_job_reset(job)
}

// foliage_preview_request snapshots the active species for a generation job.
// A running job is cancelled and the latest snapshot is queued instead.
foliage_preview_request :: proc(
	species: ^Foliage_Species,
	variant_active: bool,
	variant_index: u32,
	request_id: u64,
	asset_root: string = "",
) {
	if species == nil do return
	allocator := runtime.heap_allocator()
	snapshot := foliage_species_clone(species, allocator)
	foliage_pending_preview_clear()
	FOLIAGE_JOBS.pending_preview = Foliage_Pending_Preview {
		active         = true,
		request_id     = request_id,
		variant_active = variant_active,
		variant_index  = variant_index,
		asset_root     = len(asset_root) > 0 ? strings.clone(asset_root, allocator) : "",
		species        = snapshot,
	}
	if FOLIAGE_JOBS.preview_active {
		EditorJob.editor_job_cancel(&FOLIAGE_JOBS.preview.editor)
		return
	}
	foliage_jobs_start_pending_preview()
}

foliage_jobs_bake_busy :: proc() -> bool {
	return FOLIAGE_JOBS.bake_active
}

// foliage_bake_request starts a bake of the active species snapshot. Returns
// false if a bake is already running or the output paths cannot be resolved.
foliage_bake_request :: proc(species: ^Foliage_Species, asset_root: string) -> bool {
	if species == nil || FOLIAGE_JOBS.bake_active do return false
	allocator := runtime.heap_allocator()
	snapshot := foliage_species_clone(species, allocator)
	ctx: Foliage_Bake_Context
	if !foliage_bake_context_init(&ctx, &snapshot, asset_root, allocator) {
		foliage_species_free(&snapshot, allocator)
		return false
	}
	job := &FOLIAGE_JOBS.bake
	job.kind = .Bake
	job.request_id = 0
	job.asset_root = len(asset_root) > 0 ? strings.clone(asset_root, allocator) : ""
	job.species = snapshot
	job.bake = ctx
	job.generation = {}
	job.bake_result = {}
	job.have_generation = false
	job.have_bake = false
	job.cancelled = false
	job.elapsed_ms = 0
	sync.atomic_store(&job.editor.cancel, false)
	if foliage_jobs_ensure() && EditorJob.editor_job_start(&job.editor, foliage_job_worker, rawptr(job)) {
		FOLIAGE_JOBS.bake_active = true
		return true
	}

	foliage_job_execute(job)
	foliage_bake_finish(job)
	foliage_job_reset(job)
	return true
}

foliage_jobs_cancel_bake :: proc() -> bool {
	if !FOLIAGE_JOBS.bake_active do return false
	EditorJob.editor_job_cancel(&FOLIAGE_JOBS.bake.editor)
	return true
}

// foliage_job_step is the .Update consumer system. It is gated by the job's
// external node so completed work is installed on the main thread.
foliage_job_step :: proc(_: rawptr) {
	if !FOLIAGE_JOBS.initialized do return
	if !FOLIAGE_EDITOR.built do return
	if FOLIAGE_JOBS.preview_active {
		if EditorJob.editor_job_consume(&FOLIAGE_JOBS.preview.editor) {
			FOLIAGE_JOBS.preview_active = false
			foliage_preview_finish(&FOLIAGE_JOBS.preview)
			foliage_job_reset(&FOLIAGE_JOBS.preview)
		}
	}
	if !FOLIAGE_JOBS.preview_active && FOLIAGE_JOBS.pending_preview.active {
		foliage_jobs_start_pending_preview()
	}
	if FOLIAGE_JOBS.bake_active {
		if EditorJob.editor_job_consume(&FOLIAGE_JOBS.bake.editor) {
			FOLIAGE_JOBS.bake_active = false
			foliage_bake_finish(&FOLIAGE_JOBS.bake)
			foliage_job_reset(&FOLIAGE_JOBS.bake)
		}
	}
}
