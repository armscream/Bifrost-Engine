
package Core

import "base:runtime"
import "core:strings"

Asset_Load_State :: enum u8 {
	Unloaded,
	Queued,
	Loading,
	Ready,
	Failed,
}

Asset_Record :: struct {
	id:          Asset_ID,
	type:        Asset_Type,
	source:      string, // normalized, relative to the asset root
	state:       Asset_Load_State,
	refs:        []Asset_ID, // model -> meshes/materials, material -> textures
	generation:  u32,        // bumped whenever this record changes
	error:       string,     // last failure message; empty on success
	// Authored source metadata for editor-owned assets (PCG graphs): hash of
	// the source text plus declared subgraphs/dependencies in refs.
	source_hash: u64,
	version:     u32,
	// Index into Asset_DB.queued plus one; 0 when the record is not queued.
	queued_index: u32,
}

@(private)
Asset_Key :: struct {
	type:   Asset_Type,
	source: string,
}

Asset_DB :: struct {
	allocator:   runtime.Allocator,
	records:     [dynamic]Asset_Record, // index + 1 == Asset_ID
	queued:      [dynamic]Asset_ID,     // records currently in .Queued state
	free_list:   [dynamic]u32,          // record indices available for reuse
	by_key:      map[Asset_Key]Asset_ID,
	generation:  u64,
	initialized: bool,
}

GLOBAL_ASSET_DB: Asset_DB

asset_db_init :: proc(db: ^Asset_DB, allocator := context.allocator) -> bool {
	if db == nil do return false
	if db.initialized do return true
	db.allocator = allocator
	db.records = make([dynamic]Asset_Record, 0, 64, allocator)
	db.queued = make([dynamic]Asset_ID, 0, 16, allocator)
	db.free_list = make([dynamic]u32, 0, 16, allocator)
	db.by_key = make(map[Asset_Key]Asset_ID, allocator)
	db.generation = 1
	db.initialized = true
	return true
}

asset_db_destroy :: proc(db: ^Asset_DB) {
	if db == nil || !db.initialized do return
	for &record in db.records {
		if len(record.source) > 0 do delete(record.source, db.allocator)
		if len(record.error) > 0 do delete(record.error, db.allocator)
		delete(record.refs, db.allocator)
	}
	delete(db.records)
	delete(db.queued)
	delete(db.free_list)
	delete(db.by_key)
	db^ = {}
}

asset_db_is_valid :: #force_inline proc(db: ^Asset_DB) -> bool {
	return db != nil && db.initialized
}

asset_db_generation :: #force_inline proc(db: ^Asset_DB) -> u64 {
	if !asset_db_is_valid(db) do return 0
	return db.generation
}

asset_source_is_safe :: proc(source: string) -> bool {
	if len(source) == 0 do return false
	if source[0] == '/' || source[0] == '\\' do return false
	if len(source) >= 2 && source[1] == ':' do return false
	start := 0
	for i := 0; i <= len(source); i += 1 {
		if i == len(source) || source[i] == '/' || source[i] == '\\' {
			if i - start == 2 && source[start] == '.' && source[start + 1] == '.' do return false
			start = i + 1
		}
	}
	return true
}

asset_source_normalize :: proc(source: string, allocator := context.allocator) -> string {
	if !asset_source_is_safe(source) do return ""

	out := make([dynamic]u8, 0, len(source), allocator)
	defer delete(out)

	i := 0
	for i < len(source) {
		c := source[i]
		if c == '/' || c == '\\' {
			i += 1
			continue
		}
		if c == '.' && i + 1 < len(source) && (source[i + 1] == '/' || source[i + 1] == '\\') {
			i += 2
			continue
		}
		break
	}

	prev_sep := false
	for i < len(source) {
		c := source[i]
		if c == '\\' do c = '/'
		if c == '/' {
			if prev_sep {
				i += 1
				continue
			}
			prev_sep = true
		} else {
			prev_sep = false
		}
		append(&out, c)
		i += 1
	}
	for len(out) > 0 && out[len(out) - 1] == '/' do pop(&out)
	if len(out) == 0 do return ""

	return strings.clone(string(out[:]), allocator)
}

asset_intern :: proc(db: ^Asset_DB, type: Asset_Type, source: string) -> Asset_ID {
	if !asset_db_is_valid(db) do return ASSET_INVALID

	normalized := asset_source_normalize(source, db.allocator)
	if len(normalized) == 0 do return ASSET_INVALID

	key := Asset_Key{type = type, source = normalized}
	if existing, found := db.by_key[key]; found {
		delete(normalized, db.allocator)
		return existing
	}

	db.generation += 1

	index: u32
	id:    Asset_ID
	if len(db.free_list) > 0 {
		index = pop(&db.free_list)
		id = Asset_ID(index + 1)
	} else {
		append(&db.records, Asset_Record{})
		index = u32(len(db.records) - 1)
		id = Asset_ID(index + 1)
	}

	record := &db.records[index]
	if len(record.source) > 0 do delete(record.source, db.allocator)
	if len(record.error) > 0 do delete(record.error, db.allocator)
	delete(record.refs, db.allocator)

	record^ = Asset_Record {
		id         = id,
		type       = type,
		source     = normalized,
		state      = .Unloaded,
		generation = u32(db.generation),
	}
	db.by_key[key] = id
	return id
}

asset_find :: proc(db: ^Asset_DB, type: Asset_Type, source: string) -> Asset_ID {
	if !asset_db_is_valid(db) do return ASSET_INVALID
	normalized := asset_source_normalize(source, db.allocator)
	if len(normalized) == 0 do return ASSET_INVALID
	defer delete(normalized, db.allocator)
	if existing, found := db.by_key[Asset_Key{type = type, source = normalized}]; found {
		return existing
	}
	return ASSET_INVALID
}

asset_get :: proc(db: ^Asset_DB, id: Asset_ID) -> ^Asset_Record {
	if !asset_db_is_valid(db) || id == ASSET_INVALID do return nil
	index := u32(id) - 1
	if index >= u32(len(db.records)) do return nil
	record := &db.records[index]
	if record.id != id do return nil
	return record
}

@(private)
asset_bump :: proc(db: ^Asset_DB, record: ^Asset_Record) {
	db.generation += 1
	record.generation = u32(db.generation)
}

@(private)
asset_queue_add :: proc(db: ^Asset_DB, record: ^Asset_Record) {
	if record.queued_index != 0 do return
	append(&db.queued, record.id)
	record.queued_index = u32(len(db.queued))
}

@(private)
asset_queue_remove :: proc(db: ^Asset_DB, record: ^Asset_Record) {
	if record.queued_index == 0 do return
	index := int(record.queued_index - 1)
	record.queued_index = 0
	last := pop(&db.queued)
	if index < len(db.queued) {
		db.queued[index] = last
		if moved := asset_get(db, last); moved != nil {
			moved.queued_index = u32(index + 1)
		}
	}
}

asset_request :: proc(db: ^Asset_DB, id: Asset_ID) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	if record.state == .Ready do return true
	if record.state == .Queued || record.state == .Loading do return true
	record.state = .Queued
	asset_queue_add(db, record)
	asset_bump(db, record)
	return true
}

asset_mark_loading :: proc(db: ^Asset_DB, id: Asset_ID) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	asset_queue_remove(db, record)
	record.state = .Loading
	asset_bump(db, record)
	return true
}

asset_mark_ready :: proc(db: ^Asset_DB, id: Asset_ID) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	asset_queue_remove(db, record)
	record.state = .Ready
	if len(record.error) > 0 {
		delete(record.error, db.allocator)
		record.error = ""
	}
	asset_bump(db, record)
	return true
}

asset_mark_unloaded :: proc(db: ^Asset_DB, id: Asset_ID) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	asset_queue_remove(db, record)
	record.state = .Unloaded
	if len(record.error) > 0 {
		delete(record.error, db.allocator)
		record.error = ""
	}
	asset_bump(db, record)
	return true
}

asset_mark_failed :: proc(db: ^Asset_DB, id: Asset_ID, message: string) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	asset_queue_remove(db, record)
	record.state = .Failed
	if len(record.error) > 0 do delete(record.error, db.allocator)
	record.error = len(message) > 0 ? strings.clone(message, db.allocator) : ""
	asset_bump(db, record)
	return true
}

asset_set_source_info :: proc(
	db: ^Asset_DB,
	id: Asset_ID,
	source_hash: u64,
	version: u32,
) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	if record.source_hash == source_hash && record.version == version do return true
	record.source_hash = source_hash
	record.version = version
	asset_bump(db, record)
	return true
}

asset_set_refs :: proc(db: ^Asset_DB, id: Asset_ID, refs: []Asset_ID) -> bool {
	record := asset_get(db, id)
	if record == nil do return false
	delete(record.refs, db.allocator)
	record.refs = nil
	if len(refs) > 0 {
		record.refs = make([]Asset_ID, len(refs), db.allocator)
		copy(record.refs, refs)
	}
	asset_bump(db, record)
	return true
}

asset_release :: proc(db: ^Asset_DB, id: Asset_ID) -> bool {
	record := asset_get(db, id)
	if record == nil do return false

	if len(record.source) > 0 {
		key := Asset_Key{type = record.type, source = record.source}
		if mapped, found := db.by_key[key]; found && mapped == id {
			delete_key(&db.by_key, key)
		}
		delete(record.source, db.allocator)
	}
	if len(record.error) > 0 do delete(record.error, db.allocator)
	delete(record.refs, db.allocator)

	asset_queue_remove(db, record)
	index := u32(id) - 1
	record^ = {}
	append(&db.free_list, index)
	db.generation += 1
	return true
}
