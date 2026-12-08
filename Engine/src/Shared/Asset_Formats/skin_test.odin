// Engine/src/Shared/Asset_Formats/skin_test.odin
//
// The packed skin format is written by the cook and read by the runtime, so a
// round-trip through the shared helpers is the one place to pin the bit layout.

package asset_formats

import "core:testing"

@(test)
test_skin_pack_indices_roundtrip :: proc(t: ^testing.T) {
	idx := [4]u8{1, 2, 3, 4}
	packed := skin_pack_indices(idx)
	testing.expect_value(t, packed, u32(0x04030201))
	testing.expect_value(t, skin_unpack_indices(packed), idx)
}

@(test)
test_skin_pack_weights_normalizes :: proc(t: ^testing.T) {
	w := [4]f32{0.5, 0.25, 0.25, 0.0}
	got := skin_unpack_weights(skin_pack_weights(w))
	sum := got[0] + got[1] + got[2] + got[3]
	testing.expect(t, sum > 0.999 && sum < 1.001, "quantized weights renormalize to one")
	testing.expect(t, got[0] > 0.49 && got[0] < 0.51, "the dominant weight is preserved")
}
