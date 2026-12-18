// Engine/src/Core/sdk_asset.odin
package Core

import hm "core:container/handle_map"
import mth "BF_Math"

//* SHARED TYPES
Asset_ID :: distinct u32 
ASSET_INVALID :: Asset_ID(0)
Scene_ID :: hm.Handle16

Asset_Ref :: struct {
	id: Asset_ID, 
	type: Asset_Type,
}

Asset_Type :: enum u8 {
	Unknown,
	Model,
	Mesh,
	Material,
	Texture,
	Shader,
	Skeleton,
	Animation,
	Particle,
	Audio,
	Physics_Shape,
	World,
	PCG_Graph,
	Physics_Asset,
	Vehicle_Asset,
	Flight_Asset,
	Ballistic_Profile,
	Armor_Material,
	Physics_Material,
}

Model_Asset :: struct {
	id: Asset_ID,
	meshes: []Asset_Ref,
	materials: []Asset_Ref,
	skeleton: Asset_Ref,
	bounds: mth.AABB,
	flags: Model_Flags,
}
Model_Flags :: bit_set[Model_Flag]
Model_Flag :: enum u8 {
	Static,
	Skinned,
	Morph,
	Instanced, //(arent they all instances ideally?)
}

//* ASSET DATABASE (SDK mirror)
//
// The authoritative database lives in engine memory (asset_db.odin) and is
// handed to components through CORE_LIB_INTERFACE_ASSET_DB. Game code talks
// to it through these helpers only; it never touches BF_GPU or BF_MapDB.

engine_asset_db :: proc() -> ^Asset_DB {
	return &GLOBAL_ASSET_DB
}

// engine_asset_request queues an asset for the renderer loader. Returns
// false when the id is not resident in the database.
engine_asset_request :: proc(id: Asset_ID) -> bool {
	return asset_request(&GLOBAL_ASSET_DB, id)
}

// engine_asset_state reports the payload lifecycle of an asset.
engine_asset_state :: proc(id: Asset_ID) -> Asset_Load_State {
	record := asset_get(&GLOBAL_ASSET_DB, id)
	if record == nil do return .Unloaded
	return record.state
}

// engine_asset_source returns the normalized source of an asset, or "".
engine_asset_source :: proc(id: Asset_ID) -> string {
	record := asset_get(&GLOBAL_ASSET_DB, id)
	if record == nil do return ""
	return record.source
}

