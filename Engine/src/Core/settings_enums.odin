
package Core


Quantization_Level :: enum {
	U8,
	U16,
	F32,
}

Index_Buffer_Format :: enum {
	Auto,
	U16,
	U32,
}

Texture_Compression_Format :: enum {
	None,
	BC,
	ASTC,
	ETC2,
}

Texture_Encoder_Kind :: enum {
	Auto,
	BC7ENC,
	RGBCX,
	None,
}

Colour_Space :: enum {
	Linear,
	sRGB,
}

Lod_Ratio_Mode :: enum {
	BaseRelative,
	Sequential,
}


texture_compression_to_string :: proc(v: Texture_Compression_Format) -> string {
	switch v {
	case .None:
		return "None"
	case .BC:
		return "BC"
	case .ASTC:
		return "ASTC"
	case .ETC2:
		return "ETC2"
	}
	return "None"
}

texture_encoder_to_string :: proc(v: Texture_Encoder_Kind) -> string {
	switch v {
	case .Auto:
		return "Auto"
	case .BC7ENC:
		return "BC7ENC"
	case .RGBCX:
		return "RGBCX"
	case .None:
		return "None"
	}
	return "Auto"
}

colour_space_to_string :: proc(v: Colour_Space) -> string {
	switch v {
	case .Linear:
		return "Linear"
	case .sRGB:
		return "sRGB"
	}
	return "Linear"
}

index_format_to_string :: proc(v: Index_Buffer_Format) -> string {
	switch v {
	case .Auto:
		return "Auto"
	case .U16:
		return "U16"
	case .U32:
		return "U32"
	}
	return "Auto"
}

quant_level_to_string :: proc(v: Quantization_Level) -> string {
	switch v {
	case .U8:
		return "U8"
	case .U16:
		return "U16"
	case .F32:
		return "F32"
	}
	return "F32"
}

lod_ratio_mode_to_string :: proc(v: Lod_Ratio_Mode) -> string {
	switch v {
	case .BaseRelative:
		return "BaseRelative"
	case .Sequential:
		return "Sequential"
	}
	return "BaseRelative"
}


parse_texture_compression :: proc(s: string) -> (Texture_Compression_Format, bool) {
	switch s {
	case "None": return .None, true
	case "BC":   return .BC, true
	case "ASTC": return .ASTC, true
	case "ETC2": return .ETC2, true
	}
	return .None, false
}

parse_texture_encoder :: proc(s: string) -> (Texture_Encoder_Kind, bool) {
	switch s {
	case "Auto":   return .Auto, true
	case "BC7ENC": return .BC7ENC, true
	case "RGBCX":  return .RGBCX, true
	case "None":   return .None, true
	}
	return .Auto, false
}

parse_colour_space :: proc(s: string) -> (Colour_Space, bool) {
	switch s {
	case "Linear": return .Linear, true
	case "sRGB":   return .sRGB, true
	}
	return .Linear, false
}

parse_index_format :: proc(s: string) -> (Index_Buffer_Format, bool) {
	switch s {
	case "Auto": return .Auto, true
	case "U16":  return .U16, true
	case "U32":  return .U32, true
	}
	return .Auto, false
}

parse_quant_level :: proc(s: string) -> (Quantization_Level, bool) {
	switch s {
	case "U8":  return .U8, true
	case "U16": return .U16, true
	case "F32": return .F32, true
	}
	return .F32, false
}

parse_lod_ratio_mode :: proc(s: string) -> (Lod_Ratio_Mode, bool) {
	switch s {
	case "BaseRelative": return .BaseRelative, true
	case "Sequential":   return .Sequential, true
	}
	return .BaseRelative, false
}
