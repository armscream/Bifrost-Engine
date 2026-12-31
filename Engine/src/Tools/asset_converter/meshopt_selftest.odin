// Engine/src/Tools/asset_converter/meshopt_selftest.odin
//
// `asset_converter --self-test-meshopt` exercises the vendored meshoptimizer's
// attribute-aware simplifier on a deterministic grid and validates the result.
//
// The prebuilt lib was previously suspected of corrupting the heap on real
// assets. Project/rbs/asset_converter_build.odin now rebuilds the lib from the
// vendored C++ source and drops the meshopt_stale marker on success. This test
// proves the freshly built lib on a synthetic mesh before a cook trusts it:
// a crash here means the lib is unsafe; an out-of-range index means the binding
// and the lib disagree. It calls the attribute entry point directly so no
// fallback can mask a broken library.

package asset_converter

import "core:c"
import "core:fmt"

import cook "../asset_cook"
import meshopt "../../dependencies/meshoptimizer"

@(private)
SELFTEST_GRID :: 17 // 17x17 = 289 vertices, 512 triangles

// run_meshopt_selftest returns true when the attribute simplifier produces a
// coherent, in-range index buffer.
run_meshopt_selftest :: proc() -> bool {
	n := SELFTEST_GRID
	verts := make([dynamic]cook.Vertex_Record, 0, n * n, context.allocator)
	defer delete(verts)
	for z in 0 ..< n {
		for x in 0 ..< n {
			append(&verts, cook.Vertex_Record {
				position = {f32(x), f32((x + z) % 3) * 0.1, f32(z)},
				normal   = {0, 1, 0},
				uv       = {f32(x) / f32(n - 1), f32(z) / f32(n - 1)},
				tangent  = {1, 0, 0, 1},
			})
		}
	}

	indices := make([dynamic]u32, 0, (n - 1) * (n - 1) * 6, context.allocator)
	defer delete(indices)
	for z in 0 ..< n - 1 {
		for x in 0 ..< n - 1 {
			i0 := u32(z * n + x)
			i1 := i0 + 1
			i2 := i0 + u32(n)
			i3 := i2 + 1
			append(&indices, i0, i2, i1, i1, i2, i3)
		}
	}

	// Same attribute layout the cook uses: normal.xyz | uv.xy | tangent.xyz.
	attributes := make([]f32, len(verts) * 8, context.allocator)
	defer delete(attributes)
	for v in 0 ..< len(verts) {
		off := v * 8
		attributes[off + 0] = verts[v].normal[0]
		attributes[off + 1] = verts[v].normal[1]
		attributes[off + 2] = verts[v].normal[2]
		attributes[off + 3] = verts[v].uv[0]
		attributes[off + 4] = verts[v].uv[1]
		attributes[off + 5] = verts[v].tangent[0]
		attributes[off + 6] = verts[v].tangent[1]
		attributes[off + 7] = verts[v].tangent[2]
	}
	weights := [8]f32{1, 1, 1, 2, 2, 0.5, 0.5, 0.5}

	// Worst-case destination size is index_count, not the target.
	dst := make([]u32, len(indices), context.allocator)
	defer delete(dst)

	err: f32
	out_count := int(meshopt.simplifyWithAttributes(
		raw_data(dst),
		raw_data(indices),
		c.size_t(len(indices)),
		cast([^]f32)raw_data(verts),
		c.size_t(len(verts)),
		c.size_t(cook.VERTEX_RECORD_STRIDE),
		raw_data(attributes),
		c.size_t(8 * size_of(f32)),
		raw_data(weights[:]),
		c.size_t(8),
		nil,
		c.size_t(len(indices) / 2),
		0.02,
		0,
		&err,
	))

	ok := true
	switch {
	case out_count <= 0:
		fmt.eprintf("meshopt self-test: simplifier returned 0 indices\n")
		ok = false
	case out_count > len(indices):
		fmt.eprintf("meshopt self-test: returned %d > input %d\n", out_count, len(indices))
		ok = false
	case out_count % 3 != 0:
		fmt.eprintf("meshopt self-test: index count %d is not a multiple of 3\n", out_count)
		ok = false
	}
	if ok && out_count < len(indices) && err <= 0 {
		// A curved grid that dropped triangles must report a positive geometric
		// error; zero means meshopt read positions with a bad stride.
		fmt.eprintf("meshopt self-test: simplified %d -> %d indices with zero error\n", len(indices), out_count)
		ok = false
	}
	if ok {
		for i in 0 ..< out_count {
			if dst[i] >= u32(len(verts)) {
				fmt.eprintf(
					"meshopt self-test: index %d references vertex %d of %d\n",
					i, dst[i], len(verts),
				)
				ok = false
				break
			}
		}
	}
	if !ok do return false

	fmt.printfln(
		"meshopt self-test OK: %d -> %d indices (attribute-aware, error %.4f)",
		len(indices), out_count, err,
	)
	return true
}
