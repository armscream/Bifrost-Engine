// Engine/src/Core/tests_asset_db.odin
//
// Unit tests for the Core asset identity database. Pure host-side state:
// no GPU, no window, no engine init.
//
// Run:
//   odin test Engine/src/Core

package Core

import "core:testing"

@(test)
test_asset_source_normalize_rejects_traversal :: proc(t: ^testing.T) {
	testing.expect_value(t, asset_source_normalize("../secret.bmesh"), "")
	testing.expect_value(t, asset_source_normalize("meshes/../../secret.bmesh"), "")
	testing.expect_value(t, asset_source_normalize("/abs/path.bmesh"), "")
	testing.expect_value(t, asset_source_normalize("C:/abs/path.bmesh"), "")
}

@(test)
test_asset_source_normalize_collapses_separators :: proc(t: ^testing.T) {
	s := asset_source_normalize(".\\meshes\\\\hero.bmesh")
	defer delete(s)
	testing.expect_value(t, s, "meshes/hero.bmesh")
}

@(test)
test_asset_intern_dedup_and_release :: proc(t: ^testing.T) {
	db: Asset_DB
	testing.expect(t, asset_db_init(&db, context.allocator), "init")
	defer asset_db_destroy(&db)

	a := asset_intern(&db, .Model, "models/hero.bmodel")
	b := asset_intern(&db, .Model, "./models//hero.bmodel")
	testing.expect(t, a != ASSET_INVALID, "intern a")
	testing.expect_value(t, a, b)

	// A different type is a different identity.
	c := asset_intern(&db, .Mesh, "models/hero.bmodel")
	testing.expect(t, c != a, "type participates in identity")

	gen_before := asset_db_generation(&db)
	testing.expect(t, asset_release(&db, a), "release")
	testing.expect(t, asset_get(&db, a) == nil, "released id is invalid")
	testing.expect(t, asset_db_generation(&db) > gen_before, "release bumps generation")
	testing.expect(t, asset_db_generation(&db) != 0, "generation is non-zero")

	// Re-interning produces a resident record again.
	d := asset_intern(&db, .Model, "models/hero.bmodel")
	testing.expect(t, asset_get(&db, d) != nil, "re-interned record is resident")
}

@(test)
test_asset_lifecycle_transitions :: proc(t: ^testing.T) {
	db: Asset_DB
	testing.expect(t, asset_db_init(&db, context.allocator), "init")
	defer asset_db_destroy(&db)

	id := asset_intern(&db, .Texture, "textures/brick.btex")
	record := asset_get(&db, id)
	testing.expect(t, record != nil, "record")
	testing.expect_value(t, record.state, Asset_Load_State.Unloaded)

	testing.expect(t, asset_request(&db, id), "request")
	testing.expect_value(t, asset_get(&db, id).state, Asset_Load_State.Queued)

	testing.expect(t, asset_mark_loading(&db, id), "loading")
	testing.expect_value(t, asset_get(&db, id).state, Asset_Load_State.Loading)

	testing.expect(t, asset_mark_ready(&db, id), "ready")
	testing.expect_value(t, asset_get(&db, id).state, Asset_Load_State.Ready)

	// Ready stays ready when re-requested.
	testing.expect(t, asset_request(&db, id), "request ready")
	testing.expect_value(t, asset_get(&db, id).state, Asset_Load_State.Ready)
}

@(test)
test_asset_failure_records_reason :: proc(t: ^testing.T) {
	db: Asset_DB
	testing.expect(t, asset_db_init(&db, context.allocator), "init")
	defer asset_db_destroy(&db)

	id := asset_intern(&db, .Model, "models/broken.bmodel")
	testing.expect(t, asset_mark_failed(&db, id, "bad magic"), "fail")
	record := asset_get(&db, id)
	testing.expect_value(t, record.state, Asset_Load_State.Failed)
	testing.expect_value(t, record.error, "bad magic")

	testing.expect(t, asset_mark_ready(&db, id), "recover")
	record = asset_get(&db, id)
	testing.expect_value(t, record.state, Asset_Load_State.Ready)
	testing.expect_value(t, record.error, "")
}

@(test)
test_asset_refs_are_owned :: proc(t: ^testing.T) {
	db: Asset_DB
	testing.expect(t, asset_db_init(&db, context.allocator), "init")
	defer asset_db_destroy(&db)

	model := asset_intern(&db, .Model, "models/hero.bmodel")
	mesh := asset_intern(&db, .Mesh, "meshes/hero.bmesh")

	refs := []Asset_ID{mesh}
	testing.expect(t, asset_set_refs(&db, model, refs), "set refs")
	record := asset_get(&db, model)
	testing.expect_value(t, len(record.refs), 1)
	testing.expect_value(t, record.refs[0], mesh)

	testing.expect(t, asset_set_refs(&db, model, nil), "clear refs")
	testing.expect_value(t, len(asset_get(&db, model).refs), 0)
}

@(test)
test_asset_intern_invalid_source :: proc(t: ^testing.T) {
	db: Asset_DB
	testing.expect(t, asset_db_init(&db, context.allocator), "init")
	defer asset_db_destroy(&db)
	testing.expect_value(t, asset_intern(&db, .Model, ""), ASSET_INVALID)
	testing.expect_value(t, asset_intern(&db, .Model, "../x"), ASSET_INVALID)
}
