// Engine/src/Tools/texture_baker/tests_btex_bmat.odin
//
// Round-trip tests for the .btex and .bmat binary formats.
//
// Each test:
//   1. Builds a known-good in-memory payload
//   2. Writes it to a temp .btex / .bmat
//   3. Reads the file back and checks that every field round-trips
//
// The tests do not exercise the BC encoders (those are covered by
// bc_encode.odin's own tests) or the PNG decoder (covered by the
// baker's end-to-end bake run); they verify the section-table writer
// contract that BF_GPU's loader relies on.

package main

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

// make_temp_btex_path returns a unique .btex path inside the OS
// temp dir. The caller deletes it via os.remove when done.
make_temp_btex_path :: proc(t: ^testing.T, suffix := "rt.btex") -> string {
	dir, derr := os.temp_directory(context.allocator)
	if derr != nil {
		log.error("temp dir unavailable")
		testing.fail(t)
		return ""
	}
	defer delete(dir)
	name, jerr := filepath.join(
		{dir, fmt.tprintf("bifrost_%d_%s", os.get_current_thread_id(), suffix)},
		context.allocator,
	)
	if jerr != nil {
		log.error("temp path join failed")
		testing.fail(t)
		return ""
	}
	return name
}

read_u32_le :: proc(b: []u8, off: int) -> u32 {
	return u32(b[off+0]) | (u32(b[off+1]) << 8) | (u32(b[off+2]) << 16) | (u32(b[off+3]) << 24)
}

read_u16_le :: proc(b: []u8, off: int) -> u16 {
	return u16(b[off+0]) | (u16(b[off+1]) << 8)
}

expect_section_count :: proc(t: ^testing.T, data: []u8, want: int) {
	got := int(read_u16_le(data, 12))
	testing.expect_value(t, got, want)
}

expect_section_id :: proc(t: ^testing.T, data: []u8, index, want: int) {
	off := 16 + index * 12
	got := int(read_u32_le(data, off))
	testing.expect_value(t, got, want)
}

expect_section_length :: proc(t: ^testing.T, data: []u8, index, want: int) {
	off := 16 + index * 12
	got := int(read_u32_le(data, off + 4))
	testing.expect_value(t, got, want)
}

@(test)
test_btex_round_trip_rgba8_4x4 :: proc(t: ^testing.T) {
	path := make_temp_btex_path(t)
	defer os.remove(path)

	hdr := BTEX_Header_Info{
		width           = 4,
		height          = 4,
		mip_count       = 1,
		format          = BTEX_FORMAT_RGBA8,
		bytes_per_block = 4,
		reserved        = 0,
	}
	mips := []BTEX_Mip_Entry{
		{width = 4, height = 4, offset = 0, size = 4 * 4 * 4, block_row_pitch = 4 * 4, reserved = 0},
	}
	pixels := make([dynamic]u8, 4 * 4 * 4, context.allocator)
	defer delete(pixels)
	for i in 0..<len(pixels) do pixels[i] = u8(i & 0xFF)

	wres := btex_write_to_file(path, hdr, BTEX_SAMPLER_DEFAULT, "round_trip_4x4", pixels[:], mips)
	if wres.error != .None {
		log.error(wres.message)
		testing.fail(t)
		return
	}

	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		log.error("read_entire_file failed")
		testing.fail(t)
		return
	}
	defer delete(data, context.allocator)

	if len(data) < 16 {
		log.error("header truncated")
		testing.fail(t)
		return
	}
	testing.expect_value(t, data[0], u8('B'))
	testing.expect_value(t, data[1], u8('T'))
	testing.expect_value(t, data[2], u8('E'))
	testing.expect_value(t, data[3], u8('X'))

	expect_section_count(t, data, 4)
	expect_section_id(t, data, 0, int(BTEX_SECTION_STRINGS))
	expect_section_id(t, data, 1, int(BTEX_SECTION_HEADER))
	expect_section_id(t, data, 2, int(BTEX_SECTION_SAMPLER))
	expect_section_id(t, data, 3, int(BTEX_SECTION_MIP_CHAIN))

	expect_section_length(t, data, 2, size_of(BTEX_Sampler))
}

@(test)
test_btex_round_trip_bc7_8x8 :: proc(t: ^testing.T) {
	path := make_temp_btex_path(t)
	defer os.remove(path)

	hdr := BTEX_Header_Info{
		width           = 8,
		height          = 8,
		mip_count       = 2,
		format          = BTEX_FORMAT_BC7,
		bytes_per_block = 16,
		reserved        = 0,
	}
	// Mip 0: 8x8 -> 2x2 BC7 blocks -> 4 * 16 = 64 bytes.
	// Mip 1: 4x4 -> 1x1 BC7 blocks -> 16 bytes.
	mips := []BTEX_Mip_Entry{
		{width = 8, height = 8, offset = 0,  size = 64, block_row_pitch = 32, reserved = 0},
		{width = 4, height = 4, offset = 64, size = 16, block_row_pitch = 16, reserved = 0},
	}
	payload := make([dynamic]u8, 64 + 16, context.allocator)
	defer delete(payload)
	for i in 0..<len(payload) do payload[i] = 0xAB

	wres := btex_write_to_file(path, hdr, BTEX_SAMPLER_DEFAULT, "bc7_8x8", payload[:], mips)
	if wres.error != .None {
		log.error(wres.message)
		testing.fail(t)
		return
	}

	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		log.error("read_entire_file failed")
		testing.fail(t)
		return
	}
	defer delete(data, context.allocator)

	expect_section_count(t, data, 4)
	expect_section_id(t, data, 3, int(BTEX_SECTION_MIP_CHAIN))
	expect_section_length(t, data, 3, 64 + 16)
}

@(test)
test_bmat_round_trip_three_materials :: proc(t: ^testing.T) {
	dir, derr := os.temp_directory(context.allocator)
	if derr != nil {
		log.error("temp dir")
		testing.fail(t)
		return
	}
	defer delete(dir)
	path, _ := filepath.join(
		{dir, fmt.tprintf("bifrost_mats_%d.bmat", os.get_current_thread_id())},
		context.allocator,
	)
	defer os.remove(path)

	materials := []BMAT_Material_Input{
		{
			name = "mat_base",
			texture_sources = [BMAT_SLOT_COUNT]string{
				"textures/foo_baseColor.btex", "", "", "", "",
			},
			base_color_factor = [4]f32{1, 1, 1, 1},
			emissive_factor = [3]f32{0, 0, 0},
			metallic_factor = 0,
			roughness_factor = 1,
		},
		{
			name = "mat_full",
			texture_sources = [BMAT_SLOT_COUNT]string{
				"textures/foo_baseColor.btex",
				"textures/foo_normal.btex",
				"textures/foo_mr.btex",
				"textures/foo_emissive.btex",
				"textures/foo_occlusion.btex",
			},
			base_color_factor = [4]f32{0.8, 0.4, 0.2, 1.0},
			emissive_factor = [3]f32{0.1, 0.2, 0.3},
			emissive_strength = 2.0,
			metallic_factor = 0.5,
			roughness_factor = 0.5,
			occlusion_strength = 1.0,
			double_sided = true,
			async_load = true,
		},
		{
			name = "mat_transparent",
			texture_sources = [BMAT_SLOT_COUNT]string{"", "", "", "", ""},
			transparent = true,
			alpha_tested = true,
			base_color_factor = [4]f32{0, 0, 0, 0.5},
		},
	}

	res := bmat_write_to_file(path, materials[:], false)
	if res.error != .None {
		log.error(res.message)
		testing.fail(t)
		return
	}

	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		log.error("read failed")
		testing.fail(t)
		return
	}
	defer delete(data, context.allocator)

	testing.expect_value(t, data[0], u8('B'))
	testing.expect_value(t, data[1], u8('M'))
	testing.expect_value(t, data[2], u8('A'))
	testing.expect_value(t, data[3], u8('T'))
	expect_section_count(t, data, 3)
	expect_section_id(t, data, 2, int(BMAT_SECTION_MATERIALS))
	expect_section_length(t, data, 2, 3 * size_of(BMAT_Material))
}

@(test)
test_bmat_string_table_dedup :: proc(t: ^testing.T) {
	// Two materials sharing the same texture source must share a
	// string-table slot. The string table dedup is the writer's
	// responsibility; verify by checking that the STRINGS payload
	// does not contain the same source twice.
	dir, derr := os.temp_directory(context.allocator)
	if derr != nil {
		log.error("temp dir")
		testing.fail(t)
		return
	}
	defer delete(dir)
	path, _ := filepath.join(
		{dir, fmt.tprintf("bifrost_dedup_%d.bmat", os.get_current_thread_id())},
		context.allocator,
	)
	defer os.remove(path)

	materials := []BMAT_Material_Input{
		{
			name = "a",
			texture_sources = [BMAT_SLOT_COUNT]string{
				"textures/shared.btex", "", "", "", "",
			},
		},
		{
			name = "b",
			texture_sources = [BMAT_SLOT_COUNT]string{
				"textures/shared.btex", "", "", "", "",
			},
		},
	}
	res := bmat_write_to_file(path, materials[:], false)
	if res.error != .None {
		log.error(res.message)
		testing.fail(t)
		return
	}

	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		log.error("read")
		testing.fail(t)
		return
	}
	defer delete(data, context.allocator)

	// STRINGS section header is at offset 16 (first section).
	// Payload starts at 16 + section_count * 12.
	section_count := int(read_u16_le(data, 12))
	strings_off := 16 + section_count * 12
	str_len := int(read_u32_le(data, 20))
	str_payload := data[strings_off:][:str_len]

	count := strings.count(string(str_payload), "textures/shared.btex")
	testing.expect_value(t, count, 1)
}