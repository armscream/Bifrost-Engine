// Engine/src/Extensions/BF_Editor_Physics/tests_benchmarks.odin
//
// Stage 10 editor overlay benchmark smoke: 100/1k/10k body emission stays
// bounded by the fixed overlay vertex budget.
package BF_Editor_Physics

import "core:log"
import "core:testing"
import "core:time"

import Core "../../Core"
import mth "../../Core/BF_Math"

PHYSICS_EDITOR_OVERLAY_BENCH_BUDGET_MS :: f32(100.0)

@(private)
overlay_bench_run :: proc(boxes: int, out_verts: ^[PHYSICS_EDITOR_OVERLAY_CAP]Core.Overlay_Line_Vertex) -> (ms: f32, count: int, overflow: bool) {
	builder := physics_overlay_builder_init(&out_verts[0], len(out_verts))
	rot: quaternion128 = quaternion(w = 1, x = 0, y = 0, z = 0)
	start := time.tick_now()
	for i in 0 ..< boxes {
		center := mth.Vec3{f32(i % 100) * 2.0, 0, f32(i / 100) * 2.0}
		physics_overlay_add_box(&builder, center, {0.5, 0.5, 0.5}, rot, {1, 1, 1, 1})
	}
	ms = f32(time.duration_milliseconds(time.tick_since(start)))
	return ms, builder.count, builder.overflow
}

@(test)
test_physics_editor_overlay_vertex_budget_and_benchmark :: proc(t: ^testing.T) {
	verts := new([PHYSICS_EDITOR_OVERLAY_CAP]Core.Overlay_Line_Vertex)
	defer free(verts)
	for boxes in ([3]int{100, 1000, 10000}) {
		ms, count, overflow := overlay_bench_run(boxes, verts)
		log.infof("[BENCH] editor_overlay boxes=%d verts=%d ms=%.3f budget_ms=%.1f", boxes, count, ms, PHYSICS_EDITOR_OVERLAY_BENCH_BUDGET_MS)
		testing.expectf(
			t, ms <= PHYSICS_EDITOR_OVERLAY_BENCH_BUDGET_MS,
			"overlay %d boxes took %.2f ms over %.1f ms budget",
			boxes, ms, PHYSICS_EDITOR_OVERLAY_BENCH_BUDGET_MS,
		)
		testing.expect(t, count <= PHYSICS_EDITOR_OVERLAY_CAP, "overlay count stays within the vertex budget")
		if boxes == 100 do testing.expect(t, !overflow, "small overlay fits")
		if boxes >= 1000 do testing.expect(t, overflow, "large overlay reports budget overflow")
	}
}
