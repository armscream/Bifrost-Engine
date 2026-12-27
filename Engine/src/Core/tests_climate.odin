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
	for i in 1 ..= 1024 {
		settings.day_seed = u64(i) * 0x9E3779B97F4A7C15
		w := weather_day_sample(settings, climate)
		switch w.precip_type {
		case .Snow, .Sleet: snow += 1
		case .Dust:        dust += 1
		case .Rain:        rain += 1
		case .None:
		}
		testing.expect(t, w.ambient_temp_c > 0.0, "a hot desert summer stays above freezing")
	}
	testing.expect(t, snow == 0, "a hot desert never snows")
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
weather_wind_at_shares_stateless_gust :: proc(t: ^testing.T) {
	settings := atmosphere_settings_default()
	pos := [3]f32{120.0, 0.0, -60.0}
	w1 := weather_wind_at(settings, pos, 10.0)
	w2 := weather_wind_at(settings, pos, 10.0)
	w3 := weather_wind_at(settings, pos, 10.75)
	testing.expect_value(t, w1, w2)
	testing.expect(t, w1 != w3, "the gust train varies with time")
	testing.expect_value(t, w1[1], f32(0))
	mean := atmosphere_wind_at(settings, pos)
	mean_len := math.sqrt(mean[0] * mean[0] + mean[2] * mean[2])
	gust_len := math.sqrt(w1[0] * w1[0] + w1[2] * w1[2])
	testing.expect(t, mean_len > 0.0 && gust_len > 0.0)
	testing.expect(t, gust_len > mean_len * 0.2 && gust_len < mean_len * 4.0)
}
