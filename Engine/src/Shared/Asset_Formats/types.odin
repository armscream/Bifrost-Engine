// Engine/src/Shared/Asset_Formats/types.odin
//
// Minimal math mirrors so the shared format package has no dependency on
// Core / BF_Math. Layouts match BF_Math's Vec2 / Vec3 / Vec4.

package asset_formats

Vec2 :: struct {
	x, y: f32,
}

Vec3 :: struct {
	x, y, z: f32,
}

Vec4 :: struct {
	x, y, z, w: f32,
}

Aabb :: struct {
	min: Vec3,
	max: Vec3,
}
