// Engine/src/Core/tests_asset_db.odin
//
// The queued list is maintained incrementally by state transitions; gather
// stages rely on it instead of scanning every record.

package Core

import "core:testing"

@(private = "file")
test_asset_id_queued :: proc(db: ^Asset_DB, id: Asset_ID) -> bool {
	for queued in db.queued {
		if queued == id do return true
	}
	return false
}

@(test)
asset_db_queued_list_tracks_state_transitions :: proc(t: ^testing.T) {
	db: Asset_DB
	testing.expect(t, asset_db_init(&db, context.allocator))
	defer asset_db_destroy(&db)

	a := asset_intern(&db, .Texture, "textures/a.png")
	b := asset_intern(&db, .Model, "models/b.bmodel")
	c := asset_intern(&db, .Material, "materials/c.bmat")
	if a == ASSET_INVALID || b == ASSET_INVALID || c == ASSET_INVALID {
		testing.fail(t)
		return
	}

	testing.expect(t, asset_request(&db, a))
	testing.expect(t, asset_request(&db, b))
	testing.expect(t, asset_request(&db, c))
	testing.expect(t, asset_request(&db, a))
	testing.expect_value(t, len(db.queued), 3)

	// Removing a middle entry moves the last entry into its slot.
	testing.expect(t, asset_mark_loading(&db, b))
	testing.expect_value(t, len(db.queued), 2)
	testing.expect(t, !test_asset_id_queued(&db, b))
	testing.expect(t, test_asset_id_queued(&db, c))
	testing.expect(t, asset_mark_ready(&db, c))
	testing.expect_value(t, len(db.queued), 1)
	testing.expect(t, test_asset_id_queued(&db, a))

	testing.expect(t, asset_mark_failed(&db, a, "bad"))
	testing.expect_value(t, len(db.queued), 0)
	testing.expect(t, asset_request(&db, a))
	testing.expect(t, test_asset_id_queued(&db, a))

	testing.expect(t, asset_release(&db, a))
	testing.expect_value(t, len(db.queued), 0)
	d := asset_intern(&db, .Texture, "textures/d.png")
	testing.expect(t, d != ASSET_INVALID && !test_asset_id_queued(&db, d))
	testing.expect(t, asset_request(&db, d))
	testing.expect_value(t, len(db.queued), 1)
	testing.expect(t, test_asset_id_queued(&db, d))
}
