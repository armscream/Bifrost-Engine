#+test
// Engine/src/Core/tests_climate.odin
//
// Climate conditioning of the procedural weather seed: the seeded day must
// stay inside the authored climate envelope (no snow in a hot desert, snow in
// a boreal winter) and neutral seeds must leave the authored look untouched.

package Core

import "core:math"
import "core:testing"

@(test)
climate_weather_is_deterministic_and_bounded :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0xDEADBEEFCAFEBABE
	climate := climate_settings_default()
	climate.biome = .Tropical
	climate.latitude_deg = 10.0

	w1 := weather_day_sample(settings, climate)
	w2 := weather_day_sample(settings, climate)
	testing.expect(t, w1 == w2, "same seed and climate produce the same day")
	testing.expect(t, w1.ambient_temp_c > -60.0 && w1.ambient_temp_c < 60.0)
	testing.expect(t, w1.wind_temp_c != w1.ambient_temp_c)
	testing.expect(t, w1.wind_chill_c <= w1.ambient_temp_c + 0.001)
	testing.expect(t, w1.snow_line_m >= 0.0)
	testing.expect(t, w1.precip_intensity >= 0.0 && w1.precip_intensity <= 1.0)
	testing.expect(t, w1.storm_intensity >= 0.0 && w1.storm_intensity <= 1.0)

	other := climate
	other.world_seed = 77
	testing.expect(t, weather_day_sample(settings, other) != w1, "the world seed selects a different climate stream")
}

@(test)
climate_hot_desert_never_snows_and_can_dust :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := Climate_Settings {
		biome           = .Hot_Desert,
		season          = .Summer,
		latitude_deg    = 24.0,
		elevation_m     = 300.0,
		weather_enabled = true,
	}
	snow := 0
	dust := 0
	rain := 0
	hail := 0
	for i in 1 ..= 1024 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		switch w.precip_type {
		case .Snow, .Sleet: snow += 1
		case .Dust:        dust += 1
		case .Rain:        rain += 1
		case .Hail:        hail += 1
		case .None:
		}
		testing.expect(t, w.ambient_temp_c > 0.0, "a hot desert summer stays above freezing")
	}
	testing.expect(t, snow == 0, "a hot desert never snows")
	testing.expect(t, hail == 0, "a hot desert never hails")
	testing.expect(t, dust > 0, "windy arid days can lift dust")
	testing.expect(t, rain < 80, "hot deserts stay mostly dry")
}

@(test)
climate_tropical_stays_wet_and_snow_free :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := Climate_Settings {
		biome           = .Tropical,
		season          = .Summer,
		latitude_deg    = 5.0,
		weather_enabled = true,
	}
	wet := 0
	snow := 0
	for i in 1 ..= 1024 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		if w.precip_type == .Snow || w.precip_type == .Sleet do snow += 1
		if w.precip_intensity > 0.0 do wet += 1
	}
	testing.expect(t, snow == 0, "the tropics never snow at low elevation")
	testing.expect(t, wet > 200, "the tropics see many precipitation days")
}

@(test)
climate_boreal_winter_produces_snow :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := Climate_Settings {
		biome           = .Boreal,
		season          = .Winter,
		latitude_deg    = 65.0,
		elevation_m     = 200.0,
		weather_enabled = true,
	}
	normals := climate_normals(climate)
	testing.expect(t, normals.temp_mean_c < 0.0, "boreal winter sits below freezing")
	snow := 0
	for i in 1 ..= 512 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		if weather_day_sample(settings, climate).precip_type == .Snow do snow += 1
	}
	testing.expect(t, snow > 20, "a boreal winter brings snow")
}

@(test)
climate_cloud_base_drives_sleet_phase :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := climate_settings_default()
	climate.season = .Spring
	climate.season_phase = 0.0
	climate.latitude_deg = 45.0
	climate.elevation_m = 0.0
	normals := climate_normals(climate)
	testing.expect(t, normals.cloud_base_m > 500.0, "temperate cloud base sits well above the ground")

	desert := climate_normals(Climate_Settings {
		biome           = .Hot_Desert,
		season          = .Summer,
		latitude_deg    = 24.0,
		elevation_m     = 300.0,
		weather_enabled = true,
	})
	testing.expect(t, desert.cloud_base_m > 300.0, "desert cloud base sits above the elevated ground")

	aloft_sleet := 0
	for i in 1 ..= 256 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		cloud_temp_c := w.ambient_temp_c - CLIMATE_TEMPERATURE_LAPSE_C_PER_M *
			max(w.cloud_base_m - climate.elevation_m, 0.0)
		if w.precip_type == .Sleet && w.ambient_temp_c > 1.5 && cloud_temp_c <= -1.0 {
			aloft_sleet += 1
		}
	}
	testing.expect(t, aloft_sleet > 0, "snow aloft melts to sleet before a warm surface")
}

@(test)
climate_cloud_base_shifts_cloud_decks_and_fog_height :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0x51C10D
	temperate := climate_settings_default()
	desert := Climate_Settings {
		biome           = .Hot_Desert,
		season          = .Summer,
		latitude_deg    = 24.0,
		elevation_m     = 300.0,
		weather_enabled = true,
	}
	wt := weather_day_sample(settings, temperate)
	wd := weather_day_sample(settings, desert)
	testing.expect(t, wd.cloud_base_m > wt.cloud_base_m)
	for i in 0 ..< 3 {
		testing.expect(
			t, wd.cloud_altitude[i] > wt.cloud_altitude[i],
			"a higher condensation level lifts the cloud deck",
		)
	}
	low_fog := Day_Weather{cloud_base_m = 700.0}
	high_fog := Day_Weather{cloud_base_m = 3200.0}
	weather_derive_optics(temperate, &low_fog)
	weather_derive_optics(temperate, &high_fog)
	testing.expect(
		t, high_fog.fog_falloff_scale > low_fog.fog_falloff_scale,
		"a high cloud base keeps ground fog shallow",
	)
}

@(test)
climate_hail_forms_in_cold_alof_storms_and_overrides :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := Climate_Settings {
		biome           = .Temperate,
		season          = .Spring,
		latitude_deg    = 45.0,
		elevation_m     = 0.0,
		weather_enabled = true,
	}
	hail := 0
	for i in 1 ..= 4096 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		if w.precip_type == .Hail {
			hail += 1
			testing.expect(t, w.storm_intensity >= 0.15)
			testing.expect(t, w.hail_intensity > 0.0)
			testing.expect_value(t, w.rain_intensity, f32(0))
			testing.expect_value(t, w.snow_intensity, f32(0))
		}
	}
	testing.expect(t, hail > 0, "cold-aloft spring storms can hail")

	forced := weather_day_sample(settings, climate)
	weather_apply_overrides(&forced, Weather_Overrides{
		has_precip_type = true,
		precip_type = .Hail,
		has_precip_intensity = true,
		precip_intensity = 0.5,
	})
	testing.expect_value(t, forced.precip_type, Precip_Type.Hail)
	testing.expect_value(t, forced.rain_intensity, f32(0))
	testing.expect_value(t, forced.snow_intensity, f32(0))
	testing.expect_value(t, forced.hail_intensity, f32(0.5))
	testing.expect(t, math.abs(forced.precip_accum_rate - 0.225) < 1e-5)
}

@(test)
climate_latitude_season_and_elevation_shift_temperature :: proc(t: ^testing.T) {
	cold := climate_settings_default()
	cold.latitude_deg = 70.0
	cold.season = .Winter
	warm := climate_settings_default()
	warm.latitude_deg = 10.0
	warm.season = .Summer
	high := climate_settings_default()
	high.elevation_m = 3000.0
	base := climate_settings_default()

	testing.expect(t, climate_normals(cold).temp_mean_c < climate_normals(warm).temp_mean_c)
	// 3 km of elevation at 6.5 C/km removes about 19.5 C.
	testing.expect(
		t,
		climate_normals(high).temp_mean_c < climate_normals(base).temp_mean_c - 15.0,
		"elevation lapses temperature",
	)
	testing.expect(
		t,
		climate_normals(cold).snow_line_m < climate_normals(warm).snow_line_m,
		"a cold season moves the snow line down",
	)
}

@(test)
climate_neutral_seed_and_disabled_weather_keep_authored_look :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0
	climate := climate_settings_default()
	w0 := weather_day_sample(settings, climate)
	testing.expect(t, w0.overcast == 0.0)
	testing.expect(t, w0.precip_type == .None && w0.precip_intensity == 0.0)
	testing.expect(t, w0.storm_intensity == 0.0)
	testing.expect(t, w0.ambient_temp_c == climate_normals(climate).temp_mean_c)
	testing.expect(t, atmosphere_apply_weather(settings, w0) == settings)

	settings.day_seed = 0xCAFE
	disabled := climate
	disabled.weather_enabled = false
	wd := weather_day_sample(settings, disabled)
	testing.expect(t, wd.precip_type == .None && wd.precip_intensity == 0.0)
	testing.expect(t, wd.wind_speed == settings.wind_speed)
	testing.expect(t, wd.overcast == 0.0)
	testing.expect(t, wd.authored, "disabled weather keeps the authored sample exact")
	testing.expect(t, atmosphere_apply_weather(settings, wd) == settings)
}

@(test)
climate_settings_serialize_round_trip :: proc(t: ^testing.T) {
	settings := Climate_Settings {
		biome           = .Coastal,
		season          = .Autumn,
		season_phase    = 0.4,
		latitude_deg    = -33.5,
		elevation_m     = 420.0,
		world_seed      = 0x0123456789ABCDEF,
		temp_offset_c   = 1.5,
		precip_bias     = -0.2,
		humidity_bias   = 0.1,
		wind_bias       = 0.3,
		dust_bias       = 0.05,
		snow_line_m     = 1800.0,
		weather_enabled = false,
	}
	encoded := climate_settings_encode(settings)
	decoded, ok := climate_settings_decode(encoded[:])
	testing.expect(t, ok)
	testing.expect_value(t, decoded, settings)

	_, short := climate_settings_decode(encoded[:len(encoded) - 1])
	testing.expect(t, !short, "short payloads are rejected")
}

@(private = "file")
climate_sun_hours :: proc(climate: Climate_Settings, latitude_deg: f32) -> f32 {
	settings := atmosphere_settings_default()
	c := climate
	c.latitude_deg = latitude_deg
	hours := f32(0)
	steps := 96
	for i in 0 ..< steps {
		settings.time_of_day = (f32(i) + 0.5) * 24.0 / f32(steps)
		if atmosphere_sun_direction(settings, c)[1] > 0.0 do hours += 24.0 / f32(steps)
	}
	return hours
}

@(test)
climate_solar_geometry_follows_season_and_latitude :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.time_of_day = 12.0
	settings.sun_azimuth = 0.0
	summer := climate_settings_default()
	winter := summer
	winter.season = .Winter

	summer_noon := atmosphere_sun_direction(settings, summer)
	winter_noon := atmosphere_sun_direction(settings, winter)
	testing.expect(t, summer_noon[1] > 0.8, "summer noon is high at 45 N")
	testing.expect(t, winter_noon[1] < summer_noon[1] - 0.3, "winter noon sits lower")
	testing.expect(
		t,
		math.abs(summer_noon[0] * summer_noon[0] + summer_noon[1] * summer_noon[1] +
			summer_noon[2] * summer_noon[2] - 1.0) < 1e-3,
	)

	equator := summer
	equator.latitude_deg = 0.0
	high := summer
	high.latitude_deg = 65.0
	testing.expect(
		t,
		atmosphere_sun_direction(settings, equator)[1] >
		atmosphere_sun_direction(settings, high)[1],
		"noon elevation drops with latitude",
	)

	summer_hours := climate_sun_hours(summer, 60.0)
	winter_hours := climate_sun_hours(winter, 60.0)
	testing.expect(t, summer_hours > winter_hours + 4.0, "summer days are longer than winter days")
	equator_hours := climate_sun_hours(equator, 0.0)
	testing.expect(t, equator_hours > 11.5 && equator_hours < 12.5)

	// Polar day at 85 N midsummer: the sun never sets.
	settings.time_of_day = 0.0
	polar := summer
	polar.latitude_deg = 85.0
	testing.expect(t, atmosphere_sun_direction(settings, polar)[1] > 0.0)

	// sun_azimuth rotates the arc around Y without changing elevation.
	rotated := settings
	rotated.time_of_day = 9.0
	rotated.sun_azimuth = 0.0
	base_dir := atmosphere_sun_direction(rotated, summer)
	rotated.sun_azimuth = 1.0
	rot_dir := atmosphere_sun_direction(rotated, summer)
	testing.expect(t, math.abs(base_dir[1] - rot_dir[1]) < 1e-5)
	testing.expect(
		t,
		math.abs(base_dir[0] - rot_dir[0]) > 0.01 || math.abs(base_dir[2] - rot_dir[2]) > 0.01,
	)
}

@(test)
climate_wind_temperature_and_chill_respond_to_weather :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := climate_settings_default()
	hotter := false
	colder := false
	for i in 1 ..= 256 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		if w.wind_temp_c > w.ambient_temp_c + 0.01 do hotter = true
		if w.wind_temp_c < w.ambient_temp_c - 0.01 do colder = true
		testing.expect(t, w.wind_chill_c <= w.ambient_temp_c + 0.001)
	}
	testing.expect(t, hotter && colder, "the advected air mass can be warmer or colder than ambient")
	testing.expect(t, weather_wind_chill_c(-10.0, 12.0) < weather_wind_chill_c(-10.0, 2.0))
	testing.expect(t, weather_wind_chill_c(20.0, 12.0) == 20.0)
}

@(test)
weather_thermal_norm_maps_physical_range :: proc(t: ^testing.T) {
	testing.expect_value(t, weather_temperature_c_to_norm(WEATHER_THERMAL_MIN_C), f32(0))
	testing.expect_value(t, weather_temperature_c_to_norm(WEATHER_THERMAL_MAX_C), f32(1))
	testing.expect(t, weather_temperature_c_to_norm(0.0) > weather_temperature_c_to_norm(-10.0))
	testing.expect_value(t, weather_temperature_c_to_norm(500.0), f32(1))
}

@(test)
climate_dust_and_aerosol_tint_follow_biome_weather :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	hot := Climate_Settings {
		biome           = .Hot_Desert,
		season          = .Summer,
		latitude_deg    = 24.0,
		elevation_m     = 300.0,
		weather_enabled = true,
	}
	dust_days := 0
	for i in 1 ..= 1024 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, hot)
		testing.expect(t, w.dust_intensity >= 0.0 && w.dust_intensity <= 1.0)
		for c in 0 ..< 3 {
			testing.expect(t, w.aerosol_tint[c] > 0.5 && w.aerosol_tint[c] < 1.6)
		}
		if w.precip_type == .Dust {
			dust_days += 1
			testing.expect(t, w.dust_intensity > 0.0)
			testing.expect(t, w.aerosol_tint[2] > w.aerosol_tint[0], "dust extinction is strongest in blue")
		} else {
			testing.expect(t, w.dust_intensity == 0.0)
		}
	}
	testing.expect(t, dust_days > 0, "windy arid days lift dust")

	settings.day_seed = 0
	w0 := weather_day_sample(settings, hot)
	testing.expect_value(t, w0.dust_intensity, f32(0))
	testing.expect_value(t, w0.aerosol_tint, AEROSOL_TINT_NEUTRAL)

	settings.day_seed = 0xCAFE
	trop := Climate_Settings {
		biome           = .Tropical,
		season          = .Summer,
		latitude_deg    = 5.0,
		weather_enabled = true,
	}
	wt := weather_day_sample(settings, trop)
	testing.expect(t, wt.aerosol_tint[2] >= wt.aerosol_tint[0], "tropical air stays neutral-to-blue")
}

@(test)
climate_spectral_aerosol_extinction_tints_sun :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.haze = 1.0
	settings.time_of_day = 12.0
	climate := climate_settings_default()
	dir := atmosphere_sun_direction(settings, climate)
	neutral := atmosphere_sun_transmittance(dir, settings, AEROSOL_TINT_NEUTRAL)
	dusty := atmosphere_sun_transmittance(dir, settings, {0.82, 0.96, 1.34})
	testing.expect(t, dusty[2] < neutral[2], "dust extinguishes blue strongly")
	testing.expect(t, dusty[0] > neutral[0], "dust leaves red warmer")
	testing.expect(
		t,
		dusty[2] / max(dusty[0], 1e-6) < neutral[2] / max(neutral[0], 1e-6),
		"dusty sun shifts warm",
	)
}

@(test)
climate_overcast_dims_sun_and_lifts_grey_ambient :: proc(t: ^testing.T) {
	clear := atmosphere_settings_default()
	testing.expect(t, atmosphere_cloud_overcast(clear) < 0.05)
	testing.expect(t, atmosphere_cloud_attenuation(clear) > 0.95)

	overcast := clear
	overcast.cloud_layers = {
		{coverage = 1.0, density = 2.0, altitude = 2000.0, speed = 1.0, scale = 1.0, kind = .Stratus},
		{coverage = 1.0, density = 2.0, altitude = 4000.0, speed = 1.0, scale = 1.0, kind = .Stratus},
		{coverage = 1.0, density = 2.0, altitude = 8000.0, speed = 1.0, scale = 1.0, kind = .Stratus},
	}
	testing.expect(t, atmosphere_cloud_overcast(overcast) > 0.99)
	atten := atmosphere_cloud_attenuation(overcast)
	testing.expect(t, atten <= 0.25 && atten >= 0.05, "full overcast leaves only a sliver of direct sun")
	testing.expect(t, atmosphere_cloud_diffuse_scale(overcast) > 1.0, "diffuse ambient lifts under overcast")

	cirrus := clear
	cirrus.cloud_layers[0] = Cloud_Layer_Settings {
		coverage = 1.0,
		density  = 2.0,
		altitude = 8000.0,
		speed    = 1.0,
		scale    = 1.0,
		kind     = .Cirrus,
	}
	cirrus.cloud_layers[1].coverage = 0.0
	cirrus.cloud_layers[2].coverage = 0.0
	stratus := cirrus
	stratus.cloud_layers[0].kind = .Stratus
	testing.expect(
		t,
		atmosphere_cloud_overcast(cirrus) < atmosphere_cloud_overcast(stratus),
		"cirrus does not close the sky like stratus",
	)

	clear.time_of_day = 12.0
	overcast.time_of_day = 12.0
	climate := climate_settings_default()
	dir := atmosphere_sun_direction(clear, climate)
	clear_amb := atmosphere_sky_ambient(dir, clear, AEROSOL_TINT_NEUTRAL)
	over_amb := atmosphere_sky_ambient(dir, overcast, AEROSOL_TINT_NEUTRAL)
	clear_lum := clear_amb[0] * 0.2126 + clear_amb[1] * 0.7152 + clear_amb[2] * 0.0722
	over_lum := over_amb[0] * 0.2126 + over_amb[1] * 0.7152 + over_amb[2] * 0.0722
	testing.expect(t, over_lum > clear_lum, "overcast keeps the sky ambient bright")
	clear_sat := (max(clear_amb[0], max(clear_amb[1], clear_amb[2])) - min(clear_amb[0], min(clear_amb[1], clear_amb[2]))) / max(clear_lum, 1e-5)
	over_sat := (max(over_amb[0], max(over_amb[1], over_amb[2])) - min(over_amb[0], min(over_amb[1], over_amb[2]))) / max(over_lum, 1e-5)
	testing.expect(t, over_sat < clear_sat, "overcast ambient reads as a grey dome")
}

@(test)
weather_wind_at_shares_stateless_gust :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	pos_low := [3]f32{120.0, 0.0, -60.0}
	pos_high := [3]f32{120.0, 24.0, -60.0}
	w1 := weather_wind_at(settings, pos_high, 10.0)
	w2 := weather_wind_at(settings, pos_high, 10.0)
	w3 := weather_wind_at(settings, pos_high, 10.75)
	low := weather_wind_at(settings, pos_low, 10.0)
	testing.expect_value(t, w1, w2)
	testing.expect(t, w1 != w3, "the gust train varies with time")
	mean := atmosphere_wind_at(settings, pos_high)
	mean_len := math.sqrt(mean[0] * mean[0] + mean[2] * mean[2])
	gust_len := math.sqrt(w1[0] * w1[0] + w1[2] * w1[2])
	low_len := math.sqrt(low[0] * low[0] + low[2] * low[2])
	testing.expect(t, mean_len > 0.0 && gust_len > 0.0)
	testing.expect(t, gust_len > mean_len * 0.2 && gust_len < mean_len * 4.0)
	testing.expect(t, low_len < gust_len, "ground shear slows wind near the surface")
	testing.expect(t, abs(w1[1]) <= gust_len * 0.11, "vertical wind stays bounded")
	testing.expect(t, w1[1] != 0.0, "vertical wind has turbulence")
}

@(test)
weather_precipitation_drivers_match_phase :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climates := []Climate_Settings{
		{biome = .Tropical, season = .Summer, latitude_deg = 5.0, weather_enabled = true},
		{biome = .Boreal, season = .Winter, latitude_deg = 65.0, weather_enabled = true},
		{biome = .Temperate, season = .Autumn, latitude_deg = 50.0, weather_enabled = true},
	}
	for climate in climates {
		for i in 1 ..= 256 {
			settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
			w := weather_day_sample(settings, climate)
			_ = w
			switch w.precip_type {
			case .Rain:
				testing.expect_value(t, w.rain_intensity, w.precip_intensity)
				testing.expect_value(t, w.snow_intensity, f32(0))
				testing.expect_value(t, w.hail_intensity, f32(0))
			case .Snow:
				testing.expect_value(t, w.snow_intensity, w.precip_intensity)
				testing.expect_value(t, w.rain_intensity, f32(0))
				testing.expect_value(t, w.hail_intensity, f32(0))
			case .Sleet:
				testing.expect(t, w.rain_intensity > 0.0 && w.rain_intensity == w.snow_intensity)
				testing.expect_value(t, w.hail_intensity, f32(0))
			case .Hail:
				testing.expect_value(t, w.hail_intensity, w.precip_intensity)
				testing.expect_value(t, w.rain_intensity, f32(0))
				testing.expect_value(t, w.snow_intensity, f32(0))
			case .None, .Dust:
				testing.expect_value(t, w.rain_intensity, f32(0))
				testing.expect_value(t, w.snow_intensity, f32(0))
				testing.expect_value(t, w.hail_intensity, f32(0))
			}
			testing.expect(t, w.wetness_rate >= 0.0 && w.wetness_rate <= WEATHER_WETNESS_RISE_RATE)
			testing.expect(t, w.precip_accum_rate >= 0.0 && w.precip_accum_rate <= 1.0)
			testing.expect(t, w.snow_cover_equilibrium >= 0.0 && w.snow_cover_equilibrium <= 1.0)
			if w.snow_cover_equilibrium > 0.0 do testing.expect(t, w.ambient_temp_c < 3.0)
		}
	}
	settings.day_seed = 0
	w0 := weather_day_sample(settings, climates[0])
	testing.expect_value(t, w0.rain_intensity, f32(0))
	testing.expect_value(t, w0.snow_intensity, f32(0))
	testing.expect_value(t, w0.hail_intensity, f32(0))
	testing.expect_value(t, w0.wetness_rate, f32(0))
	testing.expect_value(t, w0.snow_cover_equilibrium, f32(0))
}

@(test)
weather_surface_step_wets_accumulates_and_clears :: proc(t: ^testing.T) {
	surface: Weather_Surface_State
	rain := Day_Weather {
		rain_intensity = 1.0,
		wetness_rate = WEATHER_WETNESS_RISE_RATE,
		ambient_temp_c = 10.0,
	}
	// A single second of rain only damps the ground and starts a puddle film;
	// standing water is meant to build slowly over a minute or more.
	for _ in 0 ..< 60 {
		surface = weather_surface_step(surface, rain, 1.0 / 60.0, 0.0)
	}
	testing.expect(t, surface.wetness > 0.02 && surface.wetness < 0.25)
	testing.expect(t, surface.puddles > 0.0 && surface.puddles < 0.03)
	for _ in 0 ..< 6000 {
		surface = weather_surface_step(surface, rain, 1.0 / 60.0, 0.0)
	}
	testing.expect(t, surface.wetness > 0.25 && surface.wetness <= WEATHER_WETNESS_MAX)
	testing.expect(t, surface.puddles > 0.5 && surface.puddles <= WEATHER_PUDDLE_MAX)
	testing.expect_value(t, surface.snow_cover, f32(0))

	dry := Day_Weather {ambient_temp_c = 28.0}
	wetted := surface
	for _ in 0 ..< 1200 {
		surface = weather_surface_step(surface, dry, 1.0 / 60.0, 1.0)
	}
	testing.expect(t, surface.wetness < wetted.wetness - 0.05, "warm sun dries surfaces")
	testing.expect(t, surface.puddles < wetted.puddles, "warm sun drains puddles")

	snow := Day_Weather {
		snow_intensity = 1.0,
		snow_cover_equilibrium = 0.9,
		ambient_temp_c = -8.0,
	}
	snow_state: Weather_Surface_State
	for _ in 0 ..< 6000 {
		snow_state = weather_surface_step(snow_state, snow, 1.0 / 60.0, 0.0)
	}
	testing.expect(t, snow_state.snow_cover > 0.25)
	testing.expect(t, snow_state.snow_cover <= WEATHER_SNOW_COVER_MAX)
	cover := snow_state.snow_cover
	snow_state = weather_surface_step(snow_state, dry, 3.0, 1.0)
	testing.expect(t, snow_state.snow_cover < cover, "warm sun melts snow cover")

	// All covers clamp at their reasonable limits even from runaway values.
	capped := weather_surface_step(
		Weather_Surface_State{wetness = 5.0, puddles = 5.0, snow_cover = 5.0, dust_cover = 5.0},
		dry,
		0.0,
		1.0,
	)
	testing.expect_value(t, capped.wetness, WEATHER_WETNESS_MAX)
	testing.expect_value(t, capped.puddles, WEATHER_PUDDLE_MAX)
	testing.expect_value(t, capped.snow_cover, WEATHER_SNOW_COVER_MAX)
	testing.expect_value(t, capped.dust_cover, WEATHER_DUST_COVER_MAX)
}

@(test)
weather_surface_step_accumulates_and_washes_dust :: proc(t: ^testing.T) {
	calm := Day_Weather {dust_intensity = 0.9, wind_speed = 2.0, ambient_temp_c = 30.0}
	calm_state: Weather_Surface_State
	for _ in 0 ..< 60 {
		calm_state = weather_surface_step(calm_state, calm, 1.0 / 60.0, 1.0)
	}
	testing.expect_value(t, calm_state.dust_cover, f32(0))

	dust := Day_Weather {
		dust_intensity = 0.9,
		wind_speed     = 16.0,
		humidity       = 0.1,
		ambient_temp_c = 30.0,
	}
	dust_state: Weather_Surface_State
	for _ in 0 ..< 4000 {
		dust_state = weather_surface_step(dust_state, dust, 1.0 / 60.0, 1.0)
	}
	testing.expect(t, dust_state.dust_cover > 0.3)
	testing.expect(t, dust_state.dust_cover <= WEATHER_DUST_COVER_MAX)
	testing.expect_value(t, dust_state.snow_cover, f32(0))

	rain := Day_Weather {
		rain_intensity = 1.0,
		wetness_rate   = WEATHER_WETNESS_RISE_RATE,
		ambient_temp_c = 10.0,
	}
	washed := dust_state
	for _ in 0 ..< 600 {
		washed = weather_surface_step(washed, rain, 1.0 / 60.0, 0.0)
	}
	dry := Day_Weather {ambient_temp_c = 30.0}
	settled := dust_state
	for _ in 0 ..< 600 {
		settled = weather_surface_step(settled, dry, 1.0 / 60.0, 1.0)
	}
	testing.expect(t, washed.dust_cover < settled.dust_cover, "rain washes dust out faster than dry air")
	testing.expect(t, settled.dust_cover < dust_state.dust_cover)
}

@(test)
weather_drift_gates_snow_and_sand_on_wind_and_cover :: proc(t: ^testing.T) {
	calm := weather_drift_at(Day_Weather{wind_speed = 2.0}, 1.0)
	testing.expect_value(t, calm.kind, Weather_Drift_Kind.None)
	testing.expect_value(t, calm.intensity, f32(0))

	no_cover := weather_drift_at(Day_Weather{wind_speed = 16.0}, 0.0)
	testing.expect_value(t, no_cover.kind, Weather_Drift_Kind.None)

	snow := weather_drift_at(
		Day_Weather{wind_speed = 16.0, snow_intensity = 0.8, snow_cover_equilibrium = 0.9},
		0.8,
	)
	testing.expect_value(t, snow.kind, Weather_Drift_Kind.Snow)
	testing.expect(t, snow.intensity > 0.25 && snow.intensity <= 1.0)
	testing.expect(
		t,
		snow.height >= WEATHER_DRIFT_SNOW_HEIGHT_MIN && snow.height <= WEATHER_DRIFT_SNOW_HEIGHT_MAX,
	)
	testing.expect(t, snow.falloff > 0.0)

	cover_only := weather_drift_at(Day_Weather{wind_speed = 14.0}, 1.0)
	testing.expect_value(t, cover_only.kind, Weather_Drift_Kind.Snow)
	testing.expect(t, cover_only.intensity > 0.0)

	dry_dust := weather_drift_at(
		Day_Weather{wind_speed = 16.0, dust_intensity = 0.9, humidity = 0.1},
		0.0,
	)
	testing.expect_value(t, dry_dust.kind, Weather_Drift_Kind.Dust)
	testing.expect(t, dry_dust.intensity > 0.25 && dry_dust.intensity <= 1.0)
	testing.expect(
		t,
		dry_dust.height >= WEATHER_DRIFT_DUST_HEIGHT_MIN &&
		dry_dust.height <= WEATHER_DRIFT_DUST_HEIGHT_MAX,
	)

	humid_dust := weather_drift_at(
		Day_Weather{wind_speed = 16.0, dust_intensity = 0.9, humidity = 0.95},
		0.0,
	)
	testing.expect(
		t,
		humid_dust.intensity < dry_dust.intensity,
		"dry air lifts more sand than humid air",
	)
}

@(test)
weather_drift_squall_and_visibility_drop :: proc(t: ^testing.T) {
	storm := Day_Weather {
		wind_speed     = 14.0,
		storm_intensity = 0.8,
		rain_intensity = 0.7,
		visibility     = 0.8,
	}
	drift := weather_drift_at(storm, 0.0)
	testing.expect(t, drift.squall > 0.20, "storms drive squall fronts")
	testing.expect(t, weather_drift_visibility(drift) < 1.0)
	clear_vis := weather_effective_visibility(Day_Weather{visibility = 1.0}, 0.0)
	storm_vis := weather_effective_visibility(storm, 0.0)
	testing.expect(t, storm_vis < clear_vis, "squall and storm lower visibility")

	sand := Day_Weather {
		wind_speed    = 16.0,
		dust_intensity = 0.9,
		humidity      = 0.1,
		visibility    = 1.0,
	}
	testing.expect(t, weather_effective_visibility(sand, 0.0) < 0.75, "sandstorm drops visibility")
	snow_vis := weather_effective_visibility(Day_Weather{wind_speed = 16.0, visibility = 1.0}, 1.0)
	testing.expect(t, snow_vis < 0.90, "blowing snow drops visibility")
	calm_vis := weather_effective_visibility(Day_Weather{visibility = 1.0}, 1.0)
	testing.expect_value(t, calm_vis, f32(1.0))
}

@(test)
weather_front_storm_cell_and_drift_noise_are_deterministic :: proc(t: ^testing.T) {
	weather := Day_Weather {
		wind_speed      = 20.0,
		wind_direction  = 0.4,
		storm_intensity = 1.0,
	}
	pos := [3]f32{120.0, 0.0, -60.0}
	f1 := weather_front_at(weather, pos, 10.0)
	f2 := weather_front_at(weather, pos, 10.0)
	testing.expect_value(t, f1, f2)
	testing.expect(t, f1 >= 0.0 && f1 <= 1.0)
	testing.expect(t, weather_front_at(weather, pos, 70.0) != f1, "fronts advect with time")

	c1 := weather_storm_cell_at(weather, pos, 10.0)
	c2 := weather_storm_cell_at(weather, pos, 10.0)
	testing.expect_value(t, c1, c2)
	testing.expect(t, c1 >= 0.0 && c1 <= 1.0)

	m1 := weather_precip_modulation(weather, pos, 10.0)
	m2 := weather_precip_modulation(weather, pos, 10.0)
	testing.expect_value(t, m1, m2)
	testing.expect(t, m1 >= 0.72 && m1 <= 1.32)
	testing.expect(t, weather_precip_modulation(weather, pos, 70.0) != m1)

	n1 := weather_drift_noise_at(weather, pos, 10.0, 3.0)
	n2 := weather_drift_noise_at(weather, pos, 10.0, 3.0)
	testing.expect_value(t, n1, n2)
	testing.expect(t, n1 >= 0.0 && n1 <= 1.8)
	testing.expect(t, weather_drift_noise_at(weather, pos, 25.0, 3.0) != n1, "drift noise advects")
}

@(test)
weather_lightning_schedule_is_deterministic_and_storm_gated :: proc(t: ^testing.T) {
	storm := Day_Weather {
		wind_speed       = 20.0,
		wind_direction   = 0.4,
		storm_intensity  = 1.0,
		precip_type      = .Rain,
		rain_intensity   = 0.8,
		precip_intensity = 0.8,
	}
	calm := Day_Weather {
		wind_speed     = 20.0,
		wind_direction = 0.4,
	}
	pos := [3]f32{120.0, 0.0, -60.0}
	testing.expect_value(t, weather_lightning_at(calm, pos, 3.0), Weather_Lightning{})
	testing.expect_value(t, weather_lightning_at(storm, pos, 4.25), weather_lightning_at(storm, pos, 4.25))
	// Lightning stays a rain feature: snow, sleet and dust storms stay dark.
	snow_storm := storm
	snow_storm.precip_type = .Snow
	snow_storm.rain_intensity = 0.0
	snow_storm.snow_intensity = 0.8
	testing.expect_value(t, weather_lightning_at(snow_storm, pos, 4.25), Weather_Lightning{})
	sleet_storm := storm
	sleet_storm.precip_type = .Sleet
	sleet_storm.rain_intensity = 0.4
	sleet_storm.snow_intensity = 0.4
	testing.expect_value(t, weather_lightning_at(sleet_storm, pos, 4.25), Weather_Lightning{})
	dust_storm := storm
	dust_storm.precip_type = .Dust
	dust_storm.rain_intensity = 0.0
	dust_storm.precip_intensity = 0.0
	dust_storm.dust_intensity = 0.8
	testing.expect_value(t, weather_lightning_at(dust_storm, pos, 4.25), Weather_Lightning{})

	max_intensity: f32
	saw_seed := false
	strike_time := f32(-1.0)
	for i in 0 ..< 600 {
		time := f32(i) * WEATHER_LIGHTNING_SLICE_S
		l := weather_lightning_at(storm, pos, time)
		testing.expect(t, l.intensity >= 0.0 && l.intensity <= 1.0)
		if l.intensity > max_intensity do max_intensity = l.intensity
		if l.intensity > 0.0 && l.seed != 0 do saw_seed = true
		if strike_time < 0.0 && l.intensity > 0.1 do strike_time = time
	}
	testing.expect(t, max_intensity > 0.05, "storm produces strikes")
	testing.expect(t, saw_seed, "a strike carries a seeded direction/brightness")
	if strike_time >= 0.0 {
		start := weather_lightning_at(storm, pos, strike_time).intensity
		later := weather_lightning_at(storm, pos, strike_time + 0.06).intensity
		testing.expect(t, later < start, "a strike decays through its slice")
	}
}

@(test)
weather_lightning_next_strike_schedule_and_thunder_delay :: proc(t: ^testing.T) {
	storm := Day_Weather {
		wind_speed       = 20.0,
		wind_direction   = 0.4,
		storm_intensity  = 1.0,
		precip_type      = .Rain,
		rain_intensity   = 0.8,
		precip_intensity = 0.8,
	}
	pos := [3]f32{120.0, 0.0, -60.0}
	start := f32(6.0)
	first, ok := weather_lightning_next_strike(storm, pos, start, 30.0)
	testing.expect(t, ok, "a storm schedules a strike inside the horizon")
	if !ok do return
	testing.expect(t, first.time > start && first.time <= start + 30.0)
	testing.expect(t, first.intensity >= 0.35 && first.intensity <= 1.0)
	again, again_ok := weather_lightning_next_strike(storm, pos, start, 30.0)
	testing.expect_value(t, again_ok, true)
	testing.expect_value(t, again, first)

	// The strike sits on a slice boundary and the flash reads its peak there.
	slice := math.floor(first.time / WEATHER_LIGHTNING_SLICE_S)
	testing.expect(t, math.abs(f32(slice) * WEATHER_LIGHTNING_SLICE_S - first.time) < 1e-4)
	epsilon := f32(0.001)
	flash := weather_lightning_at(storm, pos, first.time + epsilon)
	decay := math.exp(-epsilon / WEATHER_LIGHTNING_DECAY_S)
	testing.expect(t, flash.intensity >= first.intensity * decay - 1e-5)

	// Scanning from just after the strike returns a later strike.
	second, second_ok := weather_lightning_next_strike(storm, pos, first.time + epsilon, 30.0)
	testing.expect(t, second_ok && second.time > first.time)

	// Calm, snow, sleet and dust weather never schedule lightning.
	_, calm_ok := weather_lightning_next_strike(Day_Weather{}, pos, 0.0, 8.0)
	testing.expect(t, !calm_ok)
	snow_storm := storm
	snow_storm.precip_type = .Snow
	snow_storm.rain_intensity = 0.0
	snow_storm.snow_intensity = 0.8
	_, snow_ok := weather_lightning_next_strike(snow_storm, pos, 0.0, 30.0)
	testing.expect(t, !snow_ok)
	sleet_storm := storm
	sleet_storm.precip_type = .Sleet
	sleet_storm.rain_intensity = 0.4
	sleet_storm.snow_intensity = 0.4
	_, sleet_ok := weather_lightning_next_strike(sleet_storm, pos, 0.0, 30.0)
	testing.expect(t, !sleet_ok)
	dust_storm := storm
	dust_storm.precip_type = .Dust
	dust_storm.rain_intensity = 0.0
	dust_storm.precip_intensity = 0.0
	dust_storm.dust_intensity = 0.8
	_, dust_ok := weather_lightning_next_strike(dust_storm, pos, 0.0, 30.0)
	testing.expect(t, !dust_ok)
	_, zero_horizon := weather_lightning_next_strike(storm, pos, start, 0.0)
	testing.expect(t, !zero_horizon)

	// Thunder delay converts strike distance to sound flight time.
	testing.expect(t, math.abs(weather_thunder_delay_s(343.0) - 1.0) < 1e-4)
	testing.expect_value(t, weather_thunder_delay_s(-10.0), f32(0.0))
	bolt := weather_lightning_bolt(first.seed)
	testing.expect(t, math.abs(
		weather_lightning_thunder_delay(first.seed) - bolt.distance_m / 343.0) < 1e-4)
	testing.expect(t, weather_lightning_thunder_delay(first.seed) > 0.9)
}

@(test)
weather_runtime_next_lightning_tracks_state :: proc(t: ^testing.T) {
	storm := Day_Weather {
		wind_speed       = 20.0,
		wind_direction   = 0.4,
		storm_intensity  = 1.0,
		precip_type      = .Rain,
		rain_intensity   = 0.8,
		precip_intensity = 0.8,
	}
	state := Weather_Runtime_State{weather = storm, time = 6.0}
	pos := [3]f32{120.0, 0.0, -60.0}
	direct, direct_ok := weather_lightning_next_strike(storm, pos, state.time, 30.0)
	runtime, runtime_ok := weather_runtime_next_lightning(&state, pos, 30.0)
	testing.expect(t, direct_ok)
	testing.expect_value(t, runtime_ok, direct_ok)
	testing.expect_value(t, runtime, direct)
	_, nil_ok := weather_runtime_next_lightning(nil, pos, 30.0)
	testing.expect(t, !nil_ok)
}

@(test)
weather_flow_and_bolt_geometry_are_deterministic :: proc(t: ^testing.T) {
	weather := Day_Weather{wind_speed = 14.0, wind_direction = 0.6}
	pos := [3]f32{80.0, 5.0, -40.0}
	f1 := weather_flow_at(weather, pos, 12.0)
	f2 := weather_flow_at(weather, pos, 12.0)
	testing.expect_value(t, f1, f2)
	speed := math.sqrt(f1[0] * f1[0] + f1[1] * f1[1])
	testing.expect(t, speed > 0.5 && speed < 20.0, "flow stays bounded around the drift advection")
	testing.expect(t, weather_flow_at(weather, pos, 30.0) != f1, "drift flow advects with time")
	dir := [2]f32{f32(math.cos(0.6)), f32(math.sin(0.6))}
	testing.expect(t, f1[0] * dir[0] + f1[1] * dir[1] > 0.0, "mean flow follows the wind direction")
	calm := weather_flow_at(Day_Weather{}, pos, 12.0)
	testing.expect(t, math.abs(calm[0]) < 4.0 && math.abs(calm[1]) < 4.0)

	b1 := weather_lightning_bolt(0xDEADBEEF)
	b2 := weather_lightning_bolt(0xDEADBEEF)
	testing.expect_value(t, b1, b2)
	testing.expect(t, b1.azimuth_rad >= 0.0 && b1.azimuth_rad < 2.0 * math.PI)
	testing.expect(t, b1.distance_m >= 320.0 && b1.distance_m <= 1120.0)
	testing.expect(t, b1.lean >= -1.0 && b1.lean <= 1.0)
	testing.expect(t, weather_lightning_bolt(0x12345678) != b1, "different strikes seed different bolts")
}

@(test)
weather_derive_optics_refreshes_forced_dust_tint :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0x1234
	climate := climate_settings_default()
	w := weather_day_sample(settings, climate)
	w.precip_type = .Dust
	w.precip_intensity = 1.0
	w.dust_intensity = 1.0
	w.overcast = 0.2
	w.humidity = 0.2
	weather_derive_optics(climate, &w)
	testing.expect(
		t,
		w.aerosol_tint[2] > w.aerosol_tint[0] + 0.25,
		"forced dust gains ochre extinction even in a neutral biome",
	)
	testing.expect(t, w.haze_add > 0.9, "dust thickens the aerosol veil")
	testing.expect(t, w.visibility > 0.0 && w.visibility <= 1.0)

	settings.day_seed = 0
	w0 := weather_day_sample(settings, climate)
	testing.expect_value(t, w0.aerosol_tint, AEROSOL_TINT_NEUTRAL)
}

@(test)
weather_overrides_force_phase_and_optics :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0x1234
	climate := climate_settings_default()
	w := weather_day_sample(settings, climate)
	weather_apply_overrides(&w, Weather_Overrides{has_overcast = true, overcast = 5.0})
	testing.expect_value(t, w.overcast, 1.0)

	w.ambient_temp_c = 5.0
	weather_apply_overrides(&w, Weather_Overrides{has_wind_speed = true, wind_speed = 20.0})
	testing.expect_value(t, w.wind_speed, 20.0)
	testing.expect(t, w.wind_chill_c < w.ambient_temp_c, "forced wind refreshes wind chill")

	weather_apply_overrides(&w, Weather_Overrides{
		has_precip_type = true,
		precip_type = .Rain,
		has_precip_intensity = true,
		precip_intensity = 0.8,
		has_storm = true,
		storm = 0.7,
		has_humidity = true,
		humidity = 0.9,
	})
	testing.expect_value(t, w.precip_type, Precip_Type.Rain)
	testing.expect(t, math.abs(w.rain_intensity - 0.8) < 1e-5)
	testing.expect_value(t, w.snow_intensity, 0.0)
	testing.expect_value(t, w.snow_cover_equilibrium, 0.0)
	testing.expect(t, math.abs(w.precip_accum_rate - 0.52) < 1e-5)
	testing.expect(
		t,
		math.abs(w.wetness_rate - WEATHER_WETNESS_RISE_RATE * w.precip_accum_rate) < 1e-6,
	)

	weather_apply_overrides(&w, Weather_Overrides{
		has_precip_type = true,
		precip_type = .Snow,
		has_precip_intensity = true,
		precip_intensity = 0.6,
	})
	testing.expect_value(t, w.precip_type, Precip_Type.Snow)
	testing.expect_value(t, w.rain_intensity, 0.0)
	testing.expect(t, math.abs(w.snow_intensity - 0.6) < 1e-5)
	testing.expect_value(t, w.snow_cover_equilibrium, 1.0)
	testing.expect(t, math.abs(w.precip_accum_rate - 0.21) < 1e-5)

	dust := weather_day_sample(settings, climate)
	weather_apply_overrides(&dust, Weather_Overrides{
		has_precip_type = true,
		precip_type = .Dust,
		has_precip_intensity = true,
		precip_intensity = 0.9,
		has_dust = true,
		dust = 0.9,
		has_humidity = true,
		humidity = 0.2,
		has_storm = true,
		storm = 0.0,
	})
	weather_derive_optics(climate, &dust)
	testing.expect_value(t, dust.precip_type, Precip_Type.Dust)
	testing.expect(t, dust.dust_intensity >= 0.9)
	testing.expect_value(t, dust.precip_accum_rate, 0.0)
	testing.expect(
		t,
		dust.aerosol_tint[2] > dust.aerosol_tint[0] + 0.25,
		"forced dust refreshes the ochre extinction",
	)

	none := dust
	weather_apply_overrides(&none, Weather_Overrides{
		has_precip_type = true,
		precip_type = .None,
		has_dust = true,
		dust = 0.0,
	})
	testing.expect_value(t, none.precip_type, Precip_Type.None)
	testing.expect_value(t, none.dust_intensity, 0.0)
	testing.expect_value(t, none.precip_intensity, 0.0)
	testing.expect_value(t, none.precip_accum_rate, 0.0)
}

@(test)
weather_preview_apply_and_time_helpers :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0x9876
	climate := climate_settings_default()
	base := weather_day_sample(settings, climate)
	preview := weather_preview_default()
	_, ok := weather_preview_overrides(preview)
	testing.expect(t, !ok, "preview defaults leave the seeded day untouched")
	testing.expect_value(t, weather_preview_apply(climate, base, preview), base)
	testing.expect_value(t, weather_preview_time(preview, 12.5), 12.5)

	preview.time_override = true
	preview.weather_time_s = 33.0
	testing.expect_value(t, weather_preview_time(preview, 12.5), 33.0)
	preview.weather_time_s = -4.0
	testing.expect_value(t, weather_preview_time(preview, 12.5), 0.0)

	forced_preview := weather_preview_default()
	forced_preview.day_override = true
	forced_preview.overcast = 0.95
	forced_preview.storm = 0.8
	forced_preview.wind_speed = 22.0
	forced_preview.wind_direction = 1.25
	forced_preview.humidity = 0.9
	forced_preview.dust = 0.0
	forced_preview.precip_type = .Snow
	forced_preview.precip_intensity = 0.75
	ov, has_ov := weather_preview_overrides(forced_preview)
	testing.expect(t, has_ov && ov.has_precip_type && ov.has_wind_speed)
	forced := weather_preview_apply(climate, base, forced_preview)
	testing.expect_value(t, forced.overcast, 0.95)
	testing.expect_value(t, forced.storm_intensity, 0.8)
	testing.expect_value(t, forced.wind_speed, 22.0)
	testing.expect_value(t, forced.wind_direction, 1.25)
	testing.expect_value(t, forced.humidity, 0.9)
	testing.expect_value(t, forced.precip_type, Precip_Type.Snow)
	testing.expect(t, math.abs(forced.snow_intensity - 0.75) < 1e-5)
	testing.expect_value(t, forced.rain_intensity, 0.0)
	testing.expect_value(t, forced.dust_intensity, 0.0)
	testing.expect_value(t, forced.snow_cover_equilibrium, 1.0)

	dust_preview := forced_preview
	dust_preview.precip_type = .Dust
	dust_preview.dust = 0.85
	dust_preview.precip_intensity = 0.85
	dust_preview.humidity = 0.15
	dust := weather_preview_apply(climate, base, dust_preview)
	testing.expect_value(t, dust.precip_type, Precip_Type.Dust)
	testing.expect(t, dust.dust_intensity >= 0.85)
	testing.expect(
		t,
		dust.aerosol_tint[2] > dust.aerosol_tint[0] + 0.25,
		"preview dust derives the ochre tint",
	)

	// Independent driver overrides leave the rest of the seeded day intact.
	driver_preview := weather_preview_default()
	driver_preview.has_temperature_override = true
	driver_preview.temperature_c = 4.0
	driver_preview.has_wind_override = true
	driver_preview.wind_speed = 12.0
	driver_preview.has_precip_override = true
	driver_preview.precip_intensity = 0.5
	dry := base
	dry.precip_type = .None
	dry.precip_intensity = 0.0
	dry.rain_intensity = 0.0
	dry.snow_intensity = 0.0
	dry.hail_intensity = 0.0
	driven := weather_preview_apply(climate, dry, driver_preview)
	testing.expect(t, math.abs(driven.ambient_temp_c - 4.0) < 1e-5)
	testing.expect(t, math.abs(driven.wind_speed - 12.0) < 1e-5)
	testing.expect(t, driven.wind_chill_c < driven.ambient_temp_c)
	testing.expect_value(t, driven.precip_type, Precip_Type.Rain)
	testing.expect(t, math.abs(driven.rain_intensity - 0.5) < 1e-5)
	testing.expect_value(t, driven.overcast, base.overcast)
	driver_preview.temperature_c = -5.0
	frozen := weather_preview_apply(climate, dry, driver_preview)
	testing.expect_value(t, frozen.precip_type, Precip_Type.Snow)
	testing.expect(t, math.abs(frozen.snow_intensity - 0.5) < 1e-5)

	testing.expect_value(t, weather_next_day_seed(0), u64(1))
	testing.expect_value(t, weather_next_day_seed(41), u64(42))
	testing.expect_value(t, weather_next_day_seed(~u64(0)), u64(1))
}

@(test)
weather_runtime_state_helpers_expose_local_weather :: proc(t: ^testing.T) {
	storm := Day_Weather {
		wind_speed       = 18.0,
		wind_direction   = 0.4,
		storm_intensity  = 1.0,
		precip_type      = .Rain,
		rain_intensity   = 0.8,
		precip_intensity = 0.8,
		visibility       = 0.9,
	}
	state := Weather_Runtime_State{weather = storm, time = 4.25}
	pos := [3]f32{120.0, 0.0, -60.0}
	strike := weather_lightning_at(storm, pos, state.time)
	testing.expect_value(t, weather_runtime_lightning_at(&state, pos), strike)

	local := weather_local_state_at(&state, pos)
	testing.expect_value(t, local.lightning, strike)
	testing.expect(t, local.front >= 0.0 && local.front <= 1.0)
	testing.expect(t, local.storm_cell >= 0.0 && local.storm_cell <= 1.0)
	testing.expect(t, local.precip_intensity > 0.0 && local.precip_intensity <= 1.0)
	testing.expect(t, local.rain_intensity > 0.0 && local.rain_intensity <= 1.0)
	testing.expect_value(t, local.dust_intensity, f32(0))
	testing.expect(t, local.visibility > 0.0 && local.visibility <= 1.0)

	blizzard := Weather_Runtime_State {
		weather = Day_Weather{wind_speed = 16.0, visibility = 1.0, snow_intensity = 0.8, snow_cover_equilibrium = 0.9},
		surface = Weather_Surface_State{snow_cover = 0.8},
		time    = 1.0,
	}
	testing.expect(t, weather_local_state_at(&blizzard, pos).visibility < 0.9)
	testing.expect(t, weather_local_state_at(&blizzard, pos).snow_intensity > 0.0)

	empty: Weather_Runtime_State
	empty_local := weather_local_state_at(&empty, pos)
	testing.expect_value(t, empty_local.precip_intensity, f32(0))
	testing.expect_value(t, empty_local.lightning, Weather_Lightning{})
	testing.expect_value(t, weather_local_state_at(nil, pos), Weather_Local_State{})
	testing.expect_value(t, weather_runtime_lightning_at(nil, pos), Weather_Lightning{})
}

@(test)
weather_storm_features_correlate_with_overcast :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := climate_settings_default()
	overcast_days: int
	stormy_overcast: int
	// Counts and sums for the overcast buckets.
	high_wind: f32
	high_wind_n: int
	low_wind: f32
	low_wind_n: int
	high_rain: f32
	high_rain_n: int
	low_rain: f32
	low_rain_n: int
	for i in 1 ..= 2048 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		if w.overcast > 0.70 {
			overcast_days += 1
			if w.storm_intensity > 0.05 do stormy_overcast += 1
			high_wind += w.wind_speed; high_wind_n += 1
			if w.rain_intensity > 0.0 {
				high_rain += w.rain_intensity; high_rain_n += 1
			}
		} else if w.overcast < 0.35 {
			low_wind += w.wind_speed; low_wind_n += 1
			if w.rain_intensity > 0.0 {
				low_rain += w.rain_intensity; low_rain_n += 1
			}
		}
	}
	testing.expect(t, overcast_days > 0 && stormy_overcast > 0, "some thick overcast turns stormy")
	testing.expect(t, stormy_overcast < overcast_days, "overcast does not always mean a storm")
	testing.expect(t, high_wind_n > 0 && low_wind_n > 0)
	testing.expect(t, high_wind / f32(high_wind_n) > low_wind / f32(low_wind_n), "heavy overcast is windier")
	testing.expect(t, high_rain_n > 0 && low_rain_n > 0)
	testing.expect(t, high_rain / f32(high_rain_n) > low_rain / f32(low_rain_n), "heavy overcast rains harder")

	light := Day_Weather {
		storm_intensity  = 0.5,
		precip_type      = .Rain,
		rain_intensity   = 0.15,
		precip_intensity = 0.15,
		wind_speed       = 10.0,
		wind_direction   = 0.4,
	}
	heavy := light
	heavy.rain_intensity = 0.9
	heavy.precip_intensity = 0.9
	pos := [3]f32{120.0, 0.0, -60.0}
	light_strikes := 0
	heavy_strikes := 0
	for i in 0 ..< 960 {
		sample_time := f32(i) * WEATHER_LIGHTNING_SLICE_S + 0.01
		if weather_lightning_at(light, pos, sample_time).intensity > 0.0 do light_strikes += 1
		if weather_lightning_at(heavy, pos, sample_time).intensity > 0.0 do heavy_strikes += 1
	}
	testing.expect(t, light_strikes > 0 && heavy_strikes > light_strikes * 2,
		"lightning favours heavy rain")
}

@(test)
weather_precip_intensity_spans_drizzle_to_downpour :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := Climate_Settings {
		biome           = .Tropical,
		season          = .Summer,
		latitude_deg    = 5.0,
		weather_enabled = true,
	}
	min_i: f32 = 1.0
	max_i: f32 = 0.0
	for i in 1 ..= 2048 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		if w.precip_intensity <= 0.0 do continue
		if w.precip_intensity < min_i do min_i = w.precip_intensity
		if w.precip_intensity > max_i do max_i = w.precip_intensity
	}
	testing.expect(t, min_i < 0.4, "the seed can produce light rain")
	testing.expect(t, max_i > 0.85, "the seed can produce heavy rain")
}

@(test)
weather_moon_ambient_dims_under_overcast :: proc(t: ^testing.T) {
	weather := Day_Weather{moon_intensity = 1.0}
	clear := atmosphere_moon_ambient_with_overcast(weather, 0.0)
	cloudy := atmosphere_moon_ambient_with_overcast(weather, 1.0)
	testing.expect(t, clear[0] > 0.0)
	testing.expect(t, cloudy[0] > 0.0 && cloudy[0] < clear[0] * 0.5,
		"heavy overcast dims the night ambient")
}

@(test)
atmosphere_twilight_sun_fades_smoothly_below_horizon :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	prev := f32(1.0)
	for y in ([5]f32{0.01, -0.01, -0.04, -0.08, -0.11}) {
		horiz := math.sqrt(1.0 - y * y)
		dir := [3]f32{0.6 * horiz, y, 0.8 * horiz}
		tr := atmosphere_sun_twilight_transmittance(dir, settings, AEROSOL_TINT_NEUTRAL)
		lum := 0.2126 * tr[0] + 0.7152 * tr[1] + 0.0722 * tr[2]
		testing.expect(t, lum <= prev + 1e-6, "twilight sun radiance dims monotonically below the horizon")
		testing.expect(t, tr[0] >= tr[1] && tr[1] >= tr[2], "low sun reddens smoothly")
		prev = lum
	}
	deep_y := f32(-0.13)
	deep_h := math.sqrt(1.0 - deep_y * deep_y)
	deep := [3]f32{0.6 * deep_h, deep_y, 0.8 * deep_h}
	ended := atmosphere_sun_twilight_transmittance(deep, settings, AEROSOL_TINT_NEUTRAL)
	testing.expect(t, ended[0] == 0.0 && ended[1] == 0.0 && ended[2] == 0.0)
}

@(test)
weather_dew_point_and_diurnal_phase_track_climate :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.day_seed = 0x5A17
	climate := climate_settings_default()
	settings.time_of_day = 3.0
	cold := weather_day_sample(settings, climate)
	settings.time_of_day = 15.0
	warm := weather_day_sample(settings, climate)
	testing.expect(t, warm.diurnal_phase > cold.diurnal_phase)
	testing.expect(t, warm.ambient_temp_c > cold.ambient_temp_c)
	testing.expect_value(t, weather_day_sample(settings, climate), warm)

	// Dew point tracks humidity and never exceeds air temperature.
	testing.expect(t, math.abs(weather_dew_point_c(20.0, 1.0) - 20.0) < 1e-3)
	dew := weather_dew_point_c(20.0, 0.5)
	testing.expect(t, dew < 20.0 && dew > 0.0)
	testing.expect(t, weather_dew_point_c(-10.0, 0.8) <= -10.0 + 1e-4)

	// The authored look (seed 0) ignores the diurnal wave.
	settings.day_seed = 0
	authored := weather_day_sample(settings, climate)
	testing.expect_value(t, authored.ambient_temp_c, climate_normals(climate).temp_mean_c)
}

@(private = "file")
weather_test_phase_delta :: proc(a, b: f32) -> f32 {
	d := abs(a - b)
	return min(d, 1.0 - d)
}

@(test)
weather_moon_phase_advances_with_the_day :: proc(t: ^testing.T) {
	step := f32(1.0 / ATMOSPHERE_MOON_SYNODIC_DAYS)
	p0 := weather_moon_phase_at(0, 0.0)
	p1 := weather_moon_phase_at(1, 0.0)
	p2 := weather_moon_phase_at(2, 0.0)
	testing.expect(t, p0 >= 0.0 && p0 < 1.0)
	testing.expect(t, math.abs(p1 - p0 - step) < 1e-5, "consecutive days advance the moon phase")
	testing.expect(t, math.abs(p2 - p1 - step) < 1e-5)

	// The phase is continuous across midnight and stays wrapped into 0..1.
	before := weather_moon_phase_at(4, 0.9999)
	after := weather_moon_phase_at(5, 0.0)
	testing.expect(t, weather_test_phase_delta(before, after) < 1e-4)
	wrapped := weather_moon_phase_at(1000, 0.0)
	testing.expect(t, wrapped >= 0.0 && wrapped < 1.0)

	settings := atmosphere_settings_default()
	settings.time_of_day = 12.0
	climate := climate_settings_default()
	settings.day_seed = 1
	day1 := weather_day_sample(settings, climate)
	settings.day_seed = 2
	day2 := weather_day_sample(settings, climate)
	testing.expect(t, weather_test_phase_delta(day1.moon_phase, day2.moon_phase) > step * 0.5)
}

@(test)
weather_is_continuous_across_midnight :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	climate := climate_settings_default()
	settings.day_seed = 42
	settings.time_of_day = 23.9995
	before := weather_day_sample(settings, climate)
	settings.day_seed = 43
	settings.time_of_day = 0.0005
	after := weather_day_sample(settings, climate)
	testing.expect(t, math.abs(before.overcast - after.overcast) < 0.01)
	testing.expect(t, math.abs(before.humidity - after.humidity) < 0.01)
	testing.expect(t, math.abs(before.wind_speed - after.wind_speed) < 0.05)
	testing.expect(t, math.abs(before.ambient_temp_c - after.ambient_temp_c) < 0.1)
	testing.expect(t, weather_test_phase_delta(before.moon_phase, after.moon_phase) < 1e-4)
}

@(test)
atmosphere_clock_rolls_day_seed_and_season :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	settings.time_of_day = 23.99
	settings.day_seed = 10
	climate := climate_settings_default()
	climate.season = .Summer
	climate.season_phase = 0.99
	hours_to_midnight := f32(0.02)
	dt := (hours_to_midnight / 24.0) * ATMOSPHERE_DAY_CYCLE_SECONDS
	rolled := atmosphere_advance_clock(&settings, &climate, dt)
	testing.expect(t, rolled, "crossing midnight rolls the day")
	testing.expect_value(t, settings.day_seed, u64(11))
	testing.expect(t, math.abs(settings.time_of_day - 0.01) < 1e-3)
	testing.expect_value(t, climate.season, Climate_Season.Autumn)
	testing.expect(t, math.abs(climate.season_phase - (0.99 + 1.0 / CLIMATE_SEASON_DAYS - 1.0)) < 1e-4)

	// A small step inside the day advances time without rolling the seed.
	settings = atmosphere_settings_default()
	settings.time_of_day = 12.0
	settings.day_seed = 0
	climate = climate_settings_default()
	rolled = atmosphere_advance_clock(&settings, &climate, 1.0)
	testing.expect(t, !rolled && settings.day_seed == 0)
	testing.expect(t, settings.time_of_day > 12.0)
}
