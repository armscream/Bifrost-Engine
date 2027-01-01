// Engine/src/Core/atmosphere.odin
//
// CPU-side mirrors of the Hillaire atmosphere constants used by the GPU LUT
// bakes. Used to resolve a per-map time-of-day sun (direction, transmittance
// tinted key colour, sky ambient) and the macro wind field. Pure functions so
// the renderer, lighting, shadow cascades and editor all agree on one sun.
package Core

import "core:math"

ATMOSPHERE_SUN_KEY_LUMINANCE :: f32(3.0)

@(private = "file")
ATMO_PLANET_RADIUS :: f32(6360000.0)
@(private = "file")
ATMO_ATMOSPHERE_HEIGHT :: f32(100000.0)
@(private = "file")
ATMO_RAYLEIGH_HEIGHT :: f32(8000.0)
@(private = "file")
ATMO_MIE_HEIGHT :: f32(1200.0)
@(private = "file")
ATMO_HAZE_HEIGHT :: f32(2600.0)
@(private = "file")
ATMO_OZONE_CENTER :: f32(25000.0)
@(private = "file")
ATMO_OZONE_WIDTH :: f32(15000.0)

@(private = "file")
ATMO_BETA_RAYLEIGH :: [3]f32{5.8e-6, 13.5e-6, 33.1e-6}
@(private = "file")
ATMO_BETA_MIE :: [3]f32{21.0e-6, 21.0e-6, 21.0e-6}
@(private = "file")
ATMO_BETA_HAZE :: [3]f32{18.0e-6, 18.0e-6, 18.0e-6}
@(private = "file")
ATMO_BETA_OZONE :: [3]f32{0.975e-6, 2.8215e-6, 0.1275e-6}

CLIMATE_AXIAL_TILT_RAD :: f32(0.4091051767) // 23.44 degrees

// climate_solar_declination maps the season axis to the sun's declination:
// Spring rises 0..+tilt, Summer +tilt..0, Autumn 0..-tilt, Winter -tilt..0.
@(private = "file")
climate_solar_declination :: proc(climate: Climate_Settings) -> f32 {
	season_idx := int(climate.season)
	if season_idx < 0 || season_idx >= CLIMATE_SEASON_COUNT do season_idx = int(Climate_Season.Summer)
	angle := (f32(season_idx) + clamp(climate.season_phase, 0.0, 1.0)) * (f32(math.PI) * 0.5)
	return CLIMATE_AXIAL_TILT_RAD * math.sin(angle)
}

// atmosphere_sun_direction places the sun with solar geometry for the map's
// latitude, season and time_of_day: declination comes from the season axis,
// the hour angle from solar time (12:00 is solar noon), and elevation from
// latitude. sun_azimuth offsets the solar azimuth as an artistic rotation
// around +Y. Returns a unit direction toward the sun (world space; y < 0 at
// night).
atmosphere_sun_direction :: proc(settings: Atmosphere_Settings, climate: Climate_Settings) -> [3]f32 {
	tod := settings.time_of_day
	for tod < 0 do tod += 24.0
	for tod >= 24 do tod -= 24.0

	lat := clamp(climate.latitude_deg, -90.0, 90.0) * (f32(math.PI) / 180.0)
	decl := climate_solar_declination(climate)
	hour_angle := (tod - 12.0) * (f32(math.PI) / 12.0)

	sin_lat := math.sin(lat)
	cos_lat := math.cos(lat)
	sin_dec := math.sin(decl)
	cos_dec := math.cos(decl)
	cos_h := math.cos(hour_angle)

	// Equatorial horizontal components: east toward the morning sun, north
	// toward the celestial pole. The vertical axis is the sine of elevation.
	up := sin_lat * sin_dec + cos_lat * cos_dec * cos_h
	east := -cos_dec * math.sin(hour_angle)
	north := sin_dec * cos_lat - cos_dec * sin_lat * cos_h

	cs := math.cos(settings.sun_azimuth)
	sn := math.sin(settings.sun_azimuth)
	dir := [3]f32{east * cs - north * sn, up, east * sn + north * cs}
	l := math.sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2])
	if l > 1e-5 do return {dir[0] / l, dir[1] / l, dir[2] / l}
	return {0, 1, 0}
}

// AEROSOL_TINT_NEUTRAL leaves the haze extinction and scattering neutral.
// Values above 1 extinguish more of that channel and scatter less of it: dust
// has stronger blue extinction (yellow-orange sun, brown horizon), haze stays
// near neutral-to-blue.
AEROSOL_TINT_NEUTRAL :: [3]f32{1.0, 1.0, 1.0}

@(private = "file")
atmo_extinction :: proc(
	altitude: f32,
	settings: Atmosphere_Settings,
	aerosol_tint: [3]f32,
) -> [3]f32 {
	alt := max(altitude, 0.0)
	density_ray := math.exp(-alt / ATMO_RAYLEIGH_HEIGHT)
	density_mie := math.exp(-alt / ATMO_MIE_HEIGHT)
	density_haze := math.exp(-alt / ATMO_HAZE_HEIGHT)
	x := (alt - ATMO_OZONE_CENTER) / ATMO_OZONE_WIDTH
	density_ozo := max(1.0 - x * x, 0.0)
	ray := settings.rayleigh * density_ray
	mie := settings.mie * density_mie * 1.11
	haze := settings.haze * density_haze * 1.11
	ozo := settings.ozone * density_ozo
	tint := [3]f32{
		max(aerosol_tint[0], 0.2),
		max(aerosol_tint[1], 0.2),
		max(aerosol_tint[2], 0.2),
	}
	return {
		ATMO_BETA_RAYLEIGH[0] * ray + ATMO_BETA_MIE[0] * mie + ATMO_BETA_HAZE[0] * haze * tint[0] + ATMO_BETA_OZONE[0] * ozo,
		ATMO_BETA_RAYLEIGH[1] * ray + ATMO_BETA_MIE[1] * mie + ATMO_BETA_HAZE[1] * haze * tint[1] + ATMO_BETA_OZONE[1] * ozo,
		ATMO_BETA_RAYLEIGH[2] * ray + ATMO_BETA_MIE[2] * mie + ATMO_BETA_HAZE[2] * haze * tint[2] + ATMO_BETA_OZONE[2] * ozo,
	}
}

// atmosphere_sun_transmittance integrates extinction from sea level along the
// sun direction to the top of the atmosphere. Returns the RGB transmittance
// (1 = full white sun above the atmosphere). Zero when the sun is below the
// horizon (the planet occludes it).
atmosphere_sun_transmittance :: proc(
	dir: [3]f32,
	settings: Atmosphere_Settings,
	aerosol_tint: [3]f32,
) -> [3]f32 {
	l := math.sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2])
	if !(l > 1e-5) do return {0, 0, 0}
	d := [3]f32{dir[0] / l, dir[1] / l, dir[2] / l}
	if d[1] <= 0.0 do return {0, 0, 0}

	r_top := ATMO_PLANET_RADIUS + ATMO_ATMOSPHERE_HEIGHT
	// Ray origin at the planet surface (0, R, 0): t^2 + 2 R d.y t - (rTop^2 - R^2) = 0.
	b := ATMO_PLANET_RADIUS * d[1]
	c := r_top * r_top - ATMO_PLANET_RADIUS * ATMO_PLANET_RADIUS
	t_max := -b + math.sqrt(b * b + c)
	if !(t_max > 0.0) do return {0, 0, 0}

	steps := 32
	dt := t_max / f32(steps)
	od := [3]f32{0, 0, 0}
	for i in 0 ..< steps {
		t := (f32(i) + 0.5) * dt
		p := [3]f32{d[0] * t, ATMO_PLANET_RADIUS + d[1] * t, d[2] * t}
		radius := math.sqrt(p[0] * p[0] + p[1] * p[1] + p[2] * p[2])
		ext := atmo_extinction(radius - ATMO_PLANET_RADIUS, settings, aerosol_tint)
		od[0] += ext[0] * dt
		od[1] += ext[1] * dt
		od[2] += ext[2] * dt
	}
	return {math.exp(-od[0]), math.exp(-od[1]), math.exp(-od[2])}
}

// atmosphere_sun_twilight_transmittance extends the direct transmittance just
// past the horizon: it clamps to a shallow sunset elevation for the colour and
// fades smoothly to zero at the end of civil twilight instead of cutting off at
// the geometric horizon.
ATMOSPHERE_TWILIGHT_END :: f32(-0.12)

atmosphere_sun_twilight_transmittance :: proc(
	dir: [3]f32,
	settings: Atmosphere_Settings,
	aerosol_tint: [3]f32,
) -> [3]f32 {
	l := math.sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2])
	if !(l > 1e-5) do return {0, 0, 0}
	d := [3]f32{dir[0] / l, dir[1] / l, dir[2] / l}
	if d[1] >= 0.01 do return atmosphere_sun_transmittance(d, settings, aerosol_tint)
	if d[1] <= ATMOSPHERE_TWILIGHT_END do return {0, 0, 0}
	// Keep the low-sun reddening colour at the clamped horizon elevation.
	horiz := math.sqrt(d[0] * d[0] + d[2] * d[2])
	if !(horiz > 1e-5) do return {0, 0, 0}
	y := f32(0.01)
	scale := math.sqrt(1.0 - y * y) / horiz
	clamped := [3]f32{d[0] * scale, y, d[2] * scale}
	tr := atmosphere_sun_transmittance(clamped, settings, aerosol_tint)
	fade := weather_smoothstep(ATMOSPHERE_TWILIGHT_END, 0.0, d[1])
	return {tr[0] * fade, tr[1] * fade, tr[2] * fade}
}

// atmosphere_resolve_sun returns the frame's key light for the active sky mode.
// Procedural mode derives direction and transmittance-tinted radiance from the
// map's time_of_day; HDRI/Hybrid keep the baked environment sun. `ambient` is
// applied to the radiance like the existing renderer convention.
atmosphere_resolve_sun :: proc(
	settings: Atmosphere_Settings,
	climate: Climate_Settings,
	sky_mode: Atmosphere_Mode,
	env_dir, env_radiance: [3]f32,
	ambient: f32,
	aerosol_tint: [3]f32,
) -> (dir: [3]f32, radiance: [3]f32) {
	dir = env_dir
	radiance = env_radiance
	if sky_mode == .Procedural {
		dir = atmosphere_sun_direction(settings, climate)
		tr := atmosphere_sun_twilight_transmittance(dir, settings, aerosol_tint)
		scale := ATMOSPHERE_SUN_KEY_LUMINANCE * max(settings.sun_intensity, 0.0)
		radiance = {tr[0] * scale, tr[1] * scale, tr[2] * scale}
	}
	radiance = {radiance[0] * ambient, radiance[1] * ambient, radiance[2] * ambient}
	return
}

// atmosphere_overcast combines the authored cloud deck with the seeded/forced
// weather overcast driver, mirroring bf_atmo_overcast in Atmosphere.glsl.
atmosphere_overcast :: proc(settings: Atmosphere_Settings, weather_overcast: f32) -> f32 {
	return clamp(max(weather_overcast, atmosphere_cloud_overcast(settings)), 0.0, 1.0)
}

// atmosphere_sky_ambient approximates the sky's diffuse irradiance for the
// procedural sky so terrain and props do not read the (often night) HDRI cube
// as their only ambient. Fades through twilight and tints warm near the horizon.
atmosphere_sky_ambient :: proc(
	sun_dir: [3]f32,
	settings: Atmosphere_Settings,
	aerosol_tint: [3]f32,
) -> [3]f32 {
	return atmosphere_sky_ambient_with_overcast(sun_dir, settings, aerosol_tint, 0.0)
}

// atmosphere_sky_ambient_with_overcast is the shared ambient path including
// the weather overcast driver so CPU ambient matches the GPU sky/SH probe.
atmosphere_sky_ambient_with_overcast :: proc(
	sun_dir: [3]f32,
	settings: Atmosphere_Settings,
	aerosol_tint: [3]f32,
	weather_overcast: f32,
) -> [3]f32 {
	elev := sun_dir[1]
	day := clamp((elev + 0.12) / 0.35, 0.0, 1.0)
	day = day * day * (3.0 - 2.0 * day)
	if day <= 0.0 do return {0, 0, 0}
	horizon := 1.0 - clamp(elev / 0.45, 0.0, 1.0)
	blue := [3]f32{0.24, 0.44, 0.95}
	warm := [3]f32{1.0, 0.55, 0.28}
	col := [3]f32{
		blue[0] * (1.0 - horizon * 0.55) + warm[0] * horizon * 0.55,
		blue[1] * (1.0 - horizon * 0.55) + warm[1] * horizon * 0.55,
		blue[2] * (1.0 - horizon * 0.55) + warm[2] * horizon * 0.55,
	}
	// Aerosol veil from Mie and haze whitens and brightens the diffuse sky; the
	// Chappuis ozone band mostly absorbs green so ambient shifts bluer.
	veil := clamp(
		0.08 * max(settings.mie, 0.0) + 0.20 * max(settings.haze, 0.0), 0.0, 0.85,
	)
	col[0] = col[0] * (1.0 - veil) + 1.00 * veil
	col[1] = col[1] * (1.0 - veil) + 0.96 * veil
	col[2] = col[2] * (1.0 - veil) + 0.90 * veil
	oz := max(settings.ozone, 0.0)
	col[0] *= math.exp(-0.020 * oz)
	col[1] *= math.exp(-0.050 * oz)
	col[2] *= math.exp(-0.006 * oz)
	// Aerosol tint shifts the diffuse sky toward the dust/haze colour (weaker
	// blue under dust, neutral-to-blue haze).
	col[0] /= max(aerosol_tint[0], 0.2)
	col[1] /= max(aerosol_tint[1], 0.2)
	col[2] /= max(aerosol_tint[2], 0.2)
	// Solid overcast reads as a flat grey dome instead of a blue sky.
	if overcast := atmosphere_overcast(settings, weather_overcast); overcast > 0.0 {
		grey := [3]f32{0.62, 0.65, 0.70}
		w := clamp(0.82 * overcast, 0.0, 1.0)
		col[0] = col[0] * (1.0 - w) + grey[0] * w
		col[1] = col[1] * (1.0 - w) + grey[1] * w
		col[2] = col[2] * (1.0 - w) + grey[2] * w
	}
	k := ATMOSPHERE_SUN_KEY_LUMINANCE * 0.24 * max(settings.sun_intensity, 0.0) * day *
		(1.0 + 0.25 * veil)
	// Dim the ambient by the transmitted sun luminance so a low, heavily
	// attenuated overcast sun does not leave terrain brighter than the sky.
	tr_dir := sun_dir
	if tr_dir[1] < 0.02 {
		horiz := math.sqrt(tr_dir[0] * tr_dir[0] + tr_dir[2] * tr_dir[2])
		if horiz > 1e-5 {
			scale := math.sqrt(f32(1.0 - 0.02 * 0.02)) / horiz
			tr_dir = {tr_dir[0] * scale, 0.02, tr_dir[2] * scale}
		} else {
			tr_dir = {0.0, 1.0, 0.0}
		}
	}
	tr := atmosphere_sun_transmittance(tr_dir, settings, aerosol_tint)
	tr_lum := 0.2126 * tr[0] + 0.7152 * tr[1] + 0.0722 * tr[2]
	k *= clamp(tr_lum / 0.7, 0.06, 1.0)
	return {col[0] * k, col[1] * k, col[2] * k}
}

// atmosphere_cloud_overcast derives the cloud deck overcast driver in 0..1.
// Cirrus ice is thin and does not close the sky like a water cloud deck.
atmosphere_cloud_overcast :: proc(settings: Atmosphere_Settings) -> f32 {
	total := f32(0)
	for i in 0 ..< 3 {
		layer := settings.cloud_layers[i]
		kind_weight := f32(1.0)
		switch layer.kind {
		case .Cirrus:      kind_weight = 0.15
		case .Altocumulus: kind_weight = 0.85
		case .Stratus, .Cumulus:
		}
		total += clamp(layer.coverage, 0.0, 1.0) * clamp(layer.density, 0.0, 2.0) *
			kind_weight * (1.0 - 0.18 * f32(i))
	}
	t := clamp((total - 0.25) / 0.75, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
}

// atmosphere_cloud_attenuation is the fraction of direct sunlight that reaches
// the ground through the procedural cloud deck (0.18 at full overcast).
atmosphere_cloud_attenuation :: proc(settings: Atmosphere_Settings) -> f32 {
	return 1.0 - 0.82 * atmosphere_cloud_overcast(settings)
}

// atmosphere_cloud_diffuse_scale lifts the diffuse sky ambient as overcast
// rises so the ground stays lit by the grey dome instead of going dark.
atmosphere_cloud_diffuse_scale :: proc(settings: Atmosphere_Settings) -> f32 {
	return 1.0 + 0.15 * atmosphere_cloud_overcast(settings)
}

// atmosphere_cloud_diffuse_scale_for is the driver-aware mirror of
// bf_atmo_cloud_diffuse_scale in Atmosphere.glsl.
atmosphere_cloud_diffuse_scale_for :: proc(
	settings: Atmosphere_Settings,
	weather_overcast: f32,
) -> f32 {
	return 1.0 + 0.15 * atmosphere_overcast(settings, weather_overcast)
}

// atmosphere_wind_vector is the map's macro wind vector (world XZ, no Y),
// metres per second.
atmosphere_wind_vector :: proc(settings: Atmosphere_Settings) -> [3]f32 {
	speed := max(settings.wind_speed, 0.0)
	return {math.cos(settings.wind_direction) * speed, 0.0, math.sin(settings.wind_direction) * speed}
}

// atmosphere_wind_at returns the deterministic wind vector at a world position:
// the map's macro wind perturbed per 128 m cell so adjacent chunks vary in
// direction/speed predictably without any per-chunk CPU state.
atmosphere_wind_at :: proc(settings: Atmosphere_Settings, position: [3]f32) -> [3]f32 {
	cell := f32(128.0)
	cx := math.floor(position[0] / cell)
	cz := math.floor(position[2] / cell)
	h := math.sin(cx * 12.9898 + cz * 78.233) * 43758.5453
	h = h - math.floor(h)
	h2 := math.sin(cx * 39.3467 + cz * 11.135) * 24634.6345
	h2 = h2 - math.floor(h2)
	angle := settings.wind_direction + (h - 0.5) * 0.6
	speed := max(settings.wind_speed, 0.0) * (0.75 + 0.5 * h2)
	return {math.cos(angle) * speed, 0.0, math.sin(angle) * speed}
}

// CPU mirror of Includes/Common/Wind.glsl: the same stateless temporal gust
// train shared by foliage and clouds, on top of the 128 m cell mean wind.
@(private = "file")
weather_wind_hash1 :: proc(n: i32) -> f32 {
	x := u32(n)
	x *= 1597334677
	x ~= x >> 16
	x *= 0x7feb352d
	x ~= x >> 15
	x *= 0x846ca68b
	x ~= x >> 16
	return f32(x & 0xFFFF) / 65535.0
}

@(private = "file")
weather_wind_noise1 :: proc(x: f32, seed: i32) -> f32 {
	fl := math.floor(x)
	i := i32(fl)
	f := x - fl
	u := f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
	a := weather_wind_hash1(i + seed)
	b := weather_wind_hash1(i + 1 + seed)
	return a + (b - a) * u
}

@(private = "file")
weather_wind_smoother01 :: proc(t_in: f32) -> f32 {
	t := clamp(t_in, 0.0, 1.0)
	return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
}

// Shared vertical wind / ground shear constants mirrored in Wind.glsl.
WEATHER_WIND_SHEAR_HEIGHT_M :: f32(18.0)
WEATHER_WIND_SHEAR_MIN :: f32(0.35)

weather_wind_ground_shear :: proc(height_above_ground: f32) -> f32 {
	t := clamp(height_above_ground / WEATHER_WIND_SHEAR_HEIGHT_M, 0.0, 1.0)
	t = t * t * (3.0 - 2.0 * t)
	return WEATHER_WIND_SHEAR_MIN + (1.0 - WEATHER_WIND_SHEAR_MIN) * t
}

weather_wind_vertical_at :: proc(position: [3]f32, time, horizontal_speed: f32) -> f32 {
	speed := clamp(horizontal_speed, 0.0, 120.0)
	n1 := weather_wind_noise1(
		position[0] * 0.047 + position[2] * 0.031 + time * 0.23, 733)
	n2 := weather_wind_noise1(
		position[2] * 0.071 - position[0] * 0.019 + time * 0.41, 811)
	return ((n1 - 0.5) * 0.14 + (n2 - 0.5) * 0.06) * speed
}

// weather_wind_at returns the shared wind vector (world XYZ, metres/second)
// at a world position and deterministic time. Horizontal wind is sheared near
// the ground and the vector carries a small vertical turbulence component.
weather_wind_at :: proc(
	settings: Atmosphere_Settings,
	position: [3]f32,
	time: f32,
	ground_y: f32 = 0.0,
) -> [3]f32 {
	base := atmosphere_wind_at(settings, position)
	speed := math.sqrt(base[0] * base[0] + base[2] * base[2])
	if speed < 0.02 do return {}
	macro := max(settings.wind_speed, 0.1)
	field_gust := clamp(speed / macro, 0.4, 1.6)

	energy := clamp(speed / 10.0, 0.08, 2.6)
	coherence := weather_smoothstep(0.5, 1.4, 0.5 * energy)
	// Constant gust clock (Wind.glsl::bf_wind_gust): scaling the elapsed time by a
	// wind-energy rate snapped the phase whenever the weather wind changed.
	gust_seed := transmute(i32)position[0] ~ transmute(i32)position[2]
	slow := weather_wind_noise1(time * 0.30, gust_seed)
	fast := weather_wind_noise1(time * 1.40, gust_seed + 1009)
	slot_coord := time * 0.40 + slow * 0.35
	slot_index := math.floor(slot_coord)
	slot_phase := slot_coord - slot_index
	slot_rand := weather_wind_hash1(i32(slot_index) + gust_seed + 211)
	slot_amp := 0.35 + 0.65 * slot_rand
	attack := weather_wind_smoother01(slot_phase / 0.34)
	release := 1.0 - weather_wind_smoother01((slot_phase - 0.34) / 0.46)
	pulse := attack * release * slot_amp
	// Gust fronts fade out in calm air and swell gently in strong wind.
	gust_scale := weather_smoothstep(0.15, 0.85, coherence)
	temporal := 0.94 + 0.16 * (slow - 0.5) * (0.4 + 0.6 * gust_scale) +
		0.34 * pulse * (0.7 + 0.3 * fast) * gust_scale +
		0.05 * (fast - 0.5) * gust_scale
	floor_gust := 0.25 + 0.5 * coherence
	gust := max(field_gust * temporal, floor_gust)
	shear := weather_wind_ground_shear(max(position[1] - ground_y, 0.0))
	hx := base[0] * gust * shear
	hz := base[2] * gust * shear
	vertical := weather_wind_vertical_at(position, time, math.sqrt(hx * hx + hz * hz))
	return {hx, vertical, hz}
}

// Precip_Type is the dominant precipitation a sampled day carries. Dust is
// wind-lifted sand/dust rather than precipitation but shares the driver.
Precip_Type :: enum u8 {
	None,
	Rain,
	Snow,
	Sleet,
	Dust,
	Hail,
}

// Weather flags uploaded into Gpu_Frame_Global_Context.weather_flags.
WEATHER_FLAG_PRECIP_ACTIVE :: u32(1)
WEATHER_FLAG_DUST_ACTIVE :: u32(2)
WEATHER_FLAG_STORM :: u32(4)
WEATHER_FLAG_OVERCAST :: u32(8)
WEATHER_FLAG_DRIFT_ACTIVE :: u32(16)
WEATHER_FLAG_SNOW_DRIFT :: u32(32)
WEATHER_FLAG_SANDSTORM :: u32(64)
WEATHER_FLAG_SQUALL :: u32(128)
WEATHER_FLAG_LIGHTNING :: u32(256)

// Normalised thermal G-buffer domain shared with Common/Weather.glsl.
WEATHER_THERMAL_MIN_C :: f32(-40.0)
WEATHER_THERMAL_MAX_C :: f32(55.0)

// Surface cover limits and slow accumulation rates (normalised units per
// second). Puddles, snow and dust build over a minute or more and clamp at a
// partial cover so the sparse shader masks still leave bare ground.
WEATHER_WETNESS_MAX :: f32(0.92)
WEATHER_PUDDLE_MAX :: f32(0.70)
WEATHER_SNOW_COVER_MAX :: f32(0.85)
WEATHER_DUST_COVER_MAX :: f32(0.55)
WEATHER_WETNESS_RISE_RATE :: f32(0.080)
WEATHER_WETNESS_DRY_RATE :: f32(0.030)
WEATHER_PUDDLE_RISE_RATE :: f32(0.020)
WEATHER_PUDDLE_DRAIN_RATE :: f32(0.005)
WEATHER_SNOW_ACCUM_RATE :: f32(0.012)
WEATHER_SNOW_MELT_RATE :: f32(0.010)
WEATHER_DUST_ACCUM_RATE :: f32(0.012)
WEATHER_DUST_CLEAR_RATE :: f32(0.008)

weather_temperature_c_to_norm :: proc(temp_c: f32) -> f32 {
	return clamp(
		(temp_c - WEATHER_THERMAL_MIN_C) / (WEATHER_THERMAL_MAX_C - WEATHER_THERMAL_MIN_C),
		0.0, 1.0,
	)
}

// Day_Weather is the deterministic daily weather sample derived from
// Atmosphere_Settings.day_seed inside the authored climate envelope. The scalar
// fields are normalised [0,1] weather drivers; the scale fields are multipliers
// applied to the authored look.
Day_Weather :: struct {
	overcast:                f32,
	humidity:                f32,
	visibility:              f32,
	haze:                    f32,
	ground_fog:              f32,
	froxel_fog:              f32,
	sun_scale:               f32,
	rayleigh_scale:          f32,
	mie_scale:               f32,
	ozone_scale:            f32,
	haze_add:                f32,
	fog_density_scale:       f32,
	fog_density_add:         f32,
	fog_falloff_scale:       f32,
	fog_base_height_add:     f32,
	froxel_density_scale:    f32,
	fog_sun_scatter_scale:   f32,
	fog_anisotropy_add:      f32,
	height_fog_blend_scale:  f32,
	wind_direction:          f32,
	wind_speed:              f32,
	moon_intensity:          f32,
	moon_phase:              f32,
	cloud_coverage:          [3]f32,
	cloud_density:           [3]f32,
	cloud_altitude:          [3]f32,
	cloud_speed:             [3]f32,
	cloud_scale:             [3]f32,
	cloud_layer_time:        [3]f32,
	// Climate-conditioned state (weather_day_sample). Seed 0 or a climate with
	// weather disabled leaves precipitation and storm at zero and the
	// temperatures at the climate mean.
	ambient_temp_c:          f32,
	wind_temp_c:             f32,
	wind_chill_c:            f32,
	dew_point_c:             f32,
	// 0..1 progress through the day used for the diurnal temperature wave.
	diurnal_phase:           f32,
	snow_line_m:             f32,
	cloud_base_m:            f32,
	storm_intensity:         f32,
	precip_type:             Precip_Type,
	precip_intensity:        f32,
	// Phase-split precipitation drivers and the surface accumulation targets
	// consumed by Common/Weather.glsl and the renderer's cover state.
	rain_intensity:          f32,
	snow_intensity:          f32,
	hail_intensity:          f32,
	precip_accum_rate:       f32,
	wetness_rate:            f32,
	snow_cover_equilibrium:  f32,
	dust_intensity:          f32,
	aerosol_tint:            [3]f32,
	// True when seed 0 or disabled weather keeps the authored sliders exact.
	authored:                bool,
}

@(private = "file")
weather_hash64 :: proc(x_in: u64) -> u64 {
	x := x_in
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	return x ~ (x >> 31)
}

// weather_hash32 is the 32-bit integer hash mirrored in Common/Weather.glsl for
// seeded shader geometry (lightning bolt placement).
weather_hash32 :: proc(x_in: u32) -> u32 {
	x := x_in
	x ~= x >> 16
	x *= 0x7feb352d
	x ~= x >> 15
	x *= 0x846ca68b
	x ~= x >> 16
	return x
}

@(private = "file")
weather_unit32 :: proc(h: u32) -> f32 {
	return f32(h >> 8) * (1.0 / 16777216.0)
}

@(private = "file")
weather_unit :: proc(seed: u64, stream: u64) -> f32 {
	x := seed + (stream + 1) * 0x9E3779B97F4A7C15
	x = weather_hash64(x)
	return f32(x >> 40) * (1.0 / 16777216.0)
}

// Weather fronts span several days so adjacent days share the same air mass
// instead of re-rolling a completely new day at midnight.
WEATHER_FRONT_DAYS :: u64(5)

@(private = "file")
weather_roll :: proc(day: u64, day_frac: f32, stream: u64, salt: u64) -> f32 {
	cell := day / WEATHER_FRONT_DAYS
	t := (f32(day % WEATHER_FRONT_DAYS) + day_frac) / f32(WEATHER_FRONT_DAYS)
	t = t * t * (3.0 - 2.0 * t)
	lo := weather_unit(cell, stream ~ salt)
	hi := weather_unit(cell + 1, stream ~ salt)
	return lo + (hi - lo) * t
}

// Synodic lunar month in days; moon phase advances one full cycle per month.
ATMOSPHERE_MOON_SYNODIC_DAYS :: f64(29.530588)

// weather_moon_phase_at maps a day index and sub-day fraction to the 0..1 moon
// phase so consecutive days advance the phase continuously instead of re-rolling
// it from the day seed.
weather_moon_phase_at :: proc(day: u64, day_frac: f32) -> f32 {
	d := f64(day) + f64(day_frac)
	p := 0.5 + d / ATMOSPHERE_MOON_SYNODIC_DAYS
	return f32(p - math.floor_f64(p))
}

// One in-game day per ATMOSPHERE_DAY_CYCLE_SECONDS real seconds (1 real minute
// per in-game hour at the default).
ATMOSPHERE_DAY_CYCLE_SECONDS :: f32(24.0 * 60.0)
// Days per season for the continuous day-night/season clock.
CLIMATE_SEASON_DAYS :: f32(30.0)

// climate_advance_days moves the season forward by a number of days, wrapping
// into the next season as the phase passes 1.
climate_advance_days :: proc(climate: ^Climate_Settings, days: f32) -> bool {
	if climate == nil || !(days > 0.0) do return false
	total := clamp(climate.season_phase, 0.0, 1.0) + days / CLIMATE_SEASON_DAYS
	season := int(climate.season)
	if season < 0 || season >= CLIMATE_SEASON_COUNT do season = int(Climate_Season.Summer)
	for total >= 1.0 {
		total -= 1.0
		season = (season + 1) % CLIMATE_SEASON_COUNT
	}
	climate.season = Climate_Season(season)
	climate.season_phase = clamp(total, 0.0, 1.0)
	return true
}

// atmosphere_advance_clock advances the solar clock and rolls the day seed and
// season when it crosses midnight. day_rolled reports a day boundary crossing.
atmosphere_advance_clock :: proc(
	atmo: ^Atmosphere_Settings,
	climate: ^Climate_Settings,
	dt: f32,
	day_cycle_seconds: f32 = ATMOSPHERE_DAY_CYCLE_SECONDS,
) -> (day_rolled: bool) {
	if atmo == nil || !(dt > 0.0) || !(day_cycle_seconds > 0.0) do return false
	atmo.time_of_day += dt * (24.0 / day_cycle_seconds)
	for atmo.time_of_day >= 24.0 {
		atmo.time_of_day -= 24.0
		atmo.day_seed = weather_next_day_seed(atmo.day_seed)
		day_rolled = true
		if climate != nil do climate_advance_days(climate, 1.0)
	}
	return day_rolled
}

@(private = "file")
weather_smoothstep :: proc(edge0, edge1, x: f32) -> f32 {
	t := clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
}

// Climate model. The authored Climate_Settings become day-independent normals;
// the seeded day sample then draws inside those bounds so the seed can only
// choose a day the climate allows (no snow in a hot desert, dust only in arid
// windy weather). Weather rolls evolve over WEATHER_FRONT_DAYS so consecutive
// days share an air mass instead of re-rolling overnight.

CLIMATE_TEMPERATURE_LAPSE_C_PER_M :: f32(0.0065)
// Reference cloud base of the neutral Temperate profile; cloud-layer altitude
// offsets and fog height scale around it so the default climate stays neutral.
CLIMATE_CLOUD_BASE_REFERENCE_M :: f32(1100.0)

@(private = "file")
WEATHER_STREAM_PRECIP :: u64(10)
@(private = "file")
WEATHER_STREAM_PRECIP_INTENSITY :: u64(11)
@(private = "file")
WEATHER_STREAM_STORM :: u64(12)
@(private = "file")
WEATHER_STREAM_DUST :: u64(13)
@(private = "file")
WEATHER_STREAM_DUST_INTENSITY :: u64(14)
@(private = "file")
WEATHER_STREAM_TEMP_A :: u64(15)
@(private = "file")
WEATHER_STREAM_TEMP_B :: u64(16)
@(private = "file")
WEATHER_STREAM_TEMP_C :: u64(17)
@(private = "file")
WEATHER_STREAM_WIND_FRONT :: u64(18)
@(private = "file")
WEATHER_STREAM_HAIL :: u64(19)

@(private = "file")
Climate_Biome_Profile :: struct {
	temp_mean_c:       f32, // annual mean at 45 deg latitude, sea level, mid-season
	temp_season_amp_c: f32, // +/- swing at the solstices
	temp_sigma_c:      f32, // day-to-day temperature spread
	precip_prob:       f32, // chance of any precipitation on a given day
	storm_prob:        f32, // convective storm propensity
	dust_prob:         f32, // dust / sandstorm propensity
	humidity:          f32, // 0..1 humidity roll mean (0.5 = full span)
	cloud_cover:       f32, // 0..1 overcast roll mean (0.5 = full span)
	fog_mean:          f32, // 0..1 fog roll mean (0.5 = full span)
	haze_mean:         f32, // 0..1 haze roll mean (0.5 = full span)
	wind_mean:         f32, // 0..1 wind gust roll mean (0.5 = full span)
	wind_scale:        f32, // multiplier on the authored wind speed
	wind_temp_swing_c: f32, // how far the advected air mass can stray from ambient
	cloud_base_m:      f32, // typical cloud-base altitude above sea level
}

@(private = "file")
CLIMATE_BIOME_PROFILES := [CLIMATE_BIOME_COUNT]Climate_Biome_Profile{
	// Temperate
	{12.0, 10.0, 6.0, 0.35, 0.15, 0.00, 0.50, 0.50, 0.50, 0.50, 0.50, 1.00, 8.0, 1100.0},
	// Boreal
	{1.0, 16.0, 7.0, 0.32, 0.10, 0.00, 0.55, 0.56, 0.60, 0.50, 0.52, 1.00, 12.0, 900.0},
	// Tundra
	{-9.0, 15.0, 7.0, 0.22, 0.04, 0.00, 0.50, 0.56, 0.65, 0.55, 0.58, 1.20, 14.0, 800.0},
	// Hot_Desert
	{28.0, 8.0, 6.0, 0.03, 0.01, 0.18, 0.15, 0.12, 0.05, 0.32, 0.55, 1.10, 10.0, 3200.0},
	// Cold_Desert
	{10.0, 14.0, 7.0, 0.06, 0.02, 0.15, 0.16, 0.16, 0.06, 0.30, 0.58, 1.20, 12.0, 2800.0},
	// Steppe
	{11.0, 13.0, 6.0, 0.16, 0.07, 0.08, 0.35, 0.36, 0.20, 0.42, 0.58, 1.20, 10.0, 2200.0},
	// Mediterranean
	{17.0, 8.0, 4.0, 0.22, 0.08, 0.02, 0.50, 0.40, 0.30, 0.45, 0.45, 0.90, 7.0, 1500.0},
	// Tropical
	{27.0, 2.0, 3.0, 0.55, 0.30, 0.00, 0.85, 0.66, 0.45, 0.50, 0.40, 0.80, 4.0, 1000.0},
	// Savanna
	{26.0, 4.0, 4.0, 0.27, 0.20, 0.06, 0.55, 0.45, 0.30, 0.48, 0.45, 0.90, 6.0, 1800.0},
	// Coastal
	{15.0, 7.0, 4.0, 0.36, 0.10, 0.00, 0.76, 0.55, 0.72, 0.55, 0.52, 1.10, 5.0, 700.0},
	// Alpine
	{2.0, 14.0, 7.0, 0.35, 0.12, 0.00, 0.60, 0.52, 0.62, 0.50, 0.60, 1.30, 10.0, 1400.0},
	// Wetland
	{15.0, 10.0, 5.0, 0.42, 0.12, 0.00, 0.85, 0.55, 0.80, 0.55, 0.42, 0.80, 8.0, 700.0},
}

// Climate_Normals is the day-independent envelope a map's climate allows.
Climate_Normals :: struct {
	temp_mean_c:       f32,
	temp_sigma_c:      f32,
	precip_prob:       f32,
	storm_prob:        f32,
	dust_prob:         f32,
	humidity:          f32,
	cloud_cover:       f32,
	fog_mean:          f32,
	haze_mean:         f32,
	wind_mean:         f32,
	wind_scale:        f32,
	wind_temp_swing_c: f32,
	snow_line_m:       f32,
	cloud_base_m:      f32,
	diurnal_range_c:   f32,
	aerosol_tint:      [3]f32,
}

@(private = "file")
CLIMATE_BIOME_AEROSOL_TINT := [CLIMATE_BIOME_COUNT][3]f32{
	{1.00, 1.00, 1.02}, // Temperate
	{1.00, 1.00, 1.03}, // Boreal
	{0.99, 1.00, 1.04}, // Tundra
	{0.82, 0.96, 1.34}, // Hot_Desert
	{0.84, 0.97, 1.30}, // Cold_Desert
	{0.88, 0.98, 1.22}, // Steppe
	{0.97, 0.99, 1.06}, // Mediterranean
	{0.98, 1.00, 1.02}, // Tropical
	{0.90, 0.98, 1.18}, // Savanna
	{0.97, 0.99, 1.06}, // Coastal
	{0.99, 1.00, 1.04}, // Alpine
	{0.98, 1.00, 1.02}, // Wetland
}

// Airborne dust carries its own ochre extinction so a dust day reads sandy even
// in biomes whose background aerosol tint is neutral. Blue is extinguished
// hardest, red warmest.
@(private = "file")
CLIMATE_DUST_AEROSOL_TINT := [3]f32{0.70, 0.93, 1.48}

// climate_season_factor maps the season axis to a temperature multiplier:
// Spring ramps 0..1, Summer 1..0, Autumn 0..-1, Winter -1..0 as phase advances.
@(private = "file")
climate_season_factor :: proc(season: Climate_Season, phase: f32) -> f32 {
	cur, next: f32
	switch season {
	case .Spring: cur, next = 0.0, 1.0
	case .Summer: cur, next = 1.0, 0.0
	case .Autumn: cur, next = 0.0, -1.0
	case .Winter: cur, next = -1.0, 0.0
	case: return 0.0
	}
	return cur + (next - cur) * clamp(phase, 0.0, 1.0)
}

// climate_normals resolves the per-map climate to the envelope the seeded day
// sample draws from. Latitude lowers the mean and widens the seasonal swing;
// elevation applies the 6.5 C per km lapse; overrides bias the defaults.
climate_normals :: proc(climate: Climate_Settings) -> Climate_Normals {
	biome := int(climate.biome)
	if biome < 0 || biome >= CLIMATE_BIOME_COUNT do biome = int(Climate_Biome.Temperate)
	profile := CLIMATE_BIOME_PROFILES[biome]

	lat_norm := clamp(abs(climate.latitude_deg) / 90.0, 0.0, 1.0)
	elevation := max(climate.elevation_m, 0.0)
	season_amp := profile.temp_season_amp_c * (0.30 + 1.40 * lat_norm)
	temp_mean := profile.temp_mean_c +
		season_amp * climate_season_factor(climate.season, climate.season_phase) +
		(0.5 - lat_norm) * 30.0 -
		elevation * CLIMATE_TEMPERATURE_LAPSE_C_PER_M +
		climate.temp_offset_c

	snow_line := climate.snow_line_m
	if snow_line <= 0.0 {
		// Altitude where the mean temperature reaches freezing.
		snow_line = max(elevation + temp_mean / CLIMATE_TEMPERATURE_LAPSE_C_PER_M, 0.0)
	}
	humidity := clamp(profile.humidity + climate.humidity_bias, 0.0, 1.0)
	// Humid air lowers the condensation level; terrain always sits below it.
	cloud_base := max(profile.cloud_base_m - 350.0 * (humidity - 0.5), elevation + 150.0)

	return Climate_Normals {
		temp_mean_c       = temp_mean,
		temp_sigma_c      = profile.temp_sigma_c,
		precip_prob       = clamp(profile.precip_prob + climate.precip_bias, 0.0, 1.0),
		storm_prob        = clamp(profile.storm_prob, 0.0, 1.0),
		dust_prob         = clamp(profile.dust_prob + climate.dust_bias, 0.0, 1.0),
		humidity          = humidity,
		cloud_cover       = clamp(profile.cloud_cover, 0.0, 1.0),
		fog_mean          = clamp(profile.fog_mean, 0.0, 1.0),
		haze_mean         = clamp(profile.haze_mean, 0.0, 1.0),
		wind_mean         = clamp(profile.wind_mean, 0.0, 1.0),
		wind_scale        = max(profile.wind_scale + climate.wind_bias, 0.0),
		wind_temp_swing_c = profile.wind_temp_swing_c,
		snow_line_m       = snow_line,
		cloud_base_m      = cloud_base,
		// Dry, clear biomes swing wider between night and afternoon.
		diurnal_range_c   = clamp(
			7.0 + 11.0 * (1.0 - humidity) - 3.0 * (profile.cloud_cover - 0.5), 3.0, 18.0,
		),
		aerosol_tint      = CLIMATE_BIOME_AEROSOL_TINT[biome],
	}
}

// climate_roll shifts a uniform draw so its mean lands on `mean`. The 0.5
// neutral mean leaves the draw untouched, which keeps the default profile
// identical to the original uniform weather rolls.
@(private = "file")
climate_roll :: proc(u, mean: f32) -> f32 {
	return clamp(u + (mean - 0.5), 0.0, 1.0)
}

// weather_dew_point_c is the Magnus dew-point approximation for an air
// temperature and relative humidity in 0..1.
weather_dew_point_c :: proc(temp_c, humidity: f32) -> f32 {
	rh := clamp(humidity, 0.01, 1.0)
	a := f32(17.62)
	b := f32(243.12)
	gamma := math.ln(rh) + (a * temp_c) / (b + temp_c)
	return (b * gamma) / (a - gamma)
}

// weather_wind_chill_c is the standard wind-chill apparent temperature (valid
// at or below 10 C and at or above 4.8 km/h); elsewhere it returns the air
// temperature unchanged.
weather_wind_chill_c :: proc(ambient_temp_c, wind_speed_ms: f32) -> f32 {
	kmh := max(wind_speed_ms, 0.0) * 3.6
	if ambient_temp_c > 10.0 || kmh < 4.8 do return ambient_temp_c
	v := math.pow(kmh, 0.16)
	return 13.12 + 0.6215 * ambient_temp_c - 11.37 * v + 0.3965 * ambient_temp_c * v
}

// weather_derive_optics recomputes the atmosphere multipliers, visibility and
// aerosol tint from the Day_Weather drivers and the climate envelope. Split out
// of weather_day_sample so live tuning overrides (forced dust or precipitation)
// can refresh the derived fields without re-rolling the day.
weather_derive_optics :: proc(climate: Climate_Settings, out: ^Day_Weather) {
	if out.authored do return
	normals := climate_normals(climate)
	murky := clamp(0.50 * out.haze + 0.30 * out.overcast + 0.20 * out.ground_fog, 0.0, 1.0)
	visibility := clamp(1.0 - 0.85 * murky, 0.10, 1.0)
	out.visibility = clamp(visibility * (1.0 - 0.30 * out.storm_intensity), 0.08, 1.0)
	out.height_fog_blend_scale = 1.0 - 0.60 * out.froxel_fog

	// Haze and dust blend the biome's aerosol hue into the spectral extinction;
	// airborne dust also carries its own ochre tint so a sandstorm reads as sand
	// even where the biome's background aerosol is neutral.
	aerosol_strength := clamp(0.55 * out.haze + 0.90 * out.dust_intensity, 0.0, 1.0)
	dust_strength := clamp(out.dust_intensity, 0.0, 1.0)
	for c in 0 ..< 3 {
		biome_tint := 1.0 + (normals.aerosol_tint[c] - 1.0) * aerosol_strength
		dust_tint := 1.0 + (CLIMATE_DUST_AEROSOL_TINT[c] - 1.0) * dust_strength
		out.aerosol_tint[c] = biome_tint + (dust_tint - biome_tint) * (0.60 * dust_strength)
	}

	out.rayleigh_scale = 0.92 + 0.16 * (1.0 - murky)
	out.mie_scale = 0.80 + 1.30 * murky + 0.60 * out.dust_intensity
	out.ozone_scale = 0.85 + 0.30 * (1.0 - murky)
	out.haze_add = clamp(0.80 * out.haze + 0.20 * murky + 1.10 * out.dust_intensity, 0.0, 4.0)
	out.sun_scale = clamp(
		0.80 + 0.22 * (1.0 - out.overcast) + 0.10 * (1.0 - murky) - 0.30 * out.dust_intensity,
		0.55, 1.20,
	)
	out.fog_density_scale = 0.40 + 0.75 * out.overcast + 1.00 * out.ground_fog + 0.25 * out.haze +
		0.35 * out.storm_intensity
	// Additive floor so maps with negligible authored fog still get visible
	// ground mist / froxel fog on seeded foggy days. Per-metre extinction: keep
	// storm totals in the ~100-250 m visibility range so surface detail, AO and
	// shadows stay readable through heavy rain instead of becoming a grey wall.
	out.fog_density_add = 0.012 * out.ground_fog + 0.004 * out.froxel_fog +
		0.008 * out.storm_intensity
	// Fog height follows the condensation level: a low cloud base means a tall,
	// saturated layer while a high arid base keeps ground fog shallow.
	cloud_base := out.cloud_base_m > 0.0 ? out.cloud_base_m : normals.cloud_base_m
	cloud_height := max(cloud_base - max(climate.elevation_m, 0.0), 150.0)
	cloud_fog_scale := clamp(cloud_height / CLIMATE_CLOUD_BASE_REFERENCE_M, 0.55, 2.4)
	out.fog_falloff_scale = (1.0 + 1.8 * out.ground_fog) * cloud_fog_scale
	out.fog_base_height_add = 5.0 * out.ground_fog
	out.froxel_density_scale = 0.45 + 0.85 * out.froxel_fog + 0.35 * out.ground_fog + 0.20 * out.overcast +
		0.25 * out.storm_intensity
	// Damp, humid, foggy and overcast days scatter the key light more strongly
	// and more forward toward the viewer (stronger Tyndall halo / shafts).
	out.fog_sun_scatter_scale = clamp(
		0.75 + 0.65 * out.humidity + 0.45 * out.ground_fog + 0.25 * out.haze +
		0.20 * out.overcast + 0.25 * out.dust_intensity,
		0.60, 2.20,
	)
	out.fog_anisotropy_add = clamp(
		0.08 * out.humidity + 0.13 * out.ground_fog + 0.05 * out.haze + 0.04 * out.dust_intensity,
		0.0, 0.30,
	)
}

// Weather_Overrides applies explicit field overrides on top of a seeded day
// sample. has_* flags let callers layer previews and env smoke knobs without
// touching fields they did not set. Refresh derived optics afterwards.
Weather_Overrides :: struct {
	has_overcast:         bool,
	overcast:             f32,
	has_storm:            bool,
	storm:                f32,
	has_wind_speed:       bool,
	wind_speed:           f32,
	has_wind_direction:   bool,
	wind_direction:       f32,
	has_humidity:         bool,
	humidity:             f32,
	has_dust:             bool,
	dust:                 f32,
	has_precip_type:      bool,
	precip_type:          Precip_Type,
	has_precip_intensity: bool,
	precip_intensity:     f32,
	has_temperature:      bool,
	temperature_c:        f32,
}

// weather_apply_overrides forces the drivers in ov onto weather and rebuilds
// the precipitation phase split, accumulation and wetness targets. Shared by
// the renderer's live smoke knobs (BF_GPU_WEATHER_*) and the editor preview.
weather_apply_overrides :: proc(weather: ^Day_Weather, ov: Weather_Overrides) {
	if ov.has_overcast || ov.has_storm || ov.has_wind_speed || ov.has_wind_direction ||
	   ov.has_humidity || ov.has_dust || ov.has_precip_type || ov.has_precip_intensity {
		weather.authored = false
	}
	if ov.has_overcast do weather.overcast = clamp(ov.overcast, 0.0, 1.0)
	if ov.has_storm do weather.storm_intensity = clamp(ov.storm, 0.0, 1.0)
	if ov.has_wind_speed {
		weather.wind_speed = max(ov.wind_speed, 0.0)
		weather.wind_chill_c = weather_wind_chill_c(weather.ambient_temp_c, weather.wind_speed)
	}
	if ov.has_wind_direction do weather.wind_direction = ov.wind_direction
	if ov.has_humidity {
		weather.humidity = clamp(ov.humidity, 0.0, 1.0)
		weather.dew_point_c = weather_dew_point_c(weather.ambient_temp_c, weather.humidity)
	}

	if ov.has_temperature {
		weather.ambient_temp_c = clamp(ov.temperature_c, WEATHER_THERMAL_MIN_C, WEATHER_THERMAL_MAX_C)
		weather.wind_temp_c = weather.ambient_temp_c
		weather.dew_point_c = weather_dew_point_c(weather.ambient_temp_c, weather.humidity)
		weather.wind_chill_c = weather_wind_chill_c(weather.ambient_temp_c, weather.wind_speed)
	}

	dust_override := clamp(ov.dust, 0.0, 1.0)
	phase_override := false
	if ov.has_dust {
		// An explicit dust amount drives the dust layer independently of the
		// forced precipitation phase. Only pick Dust as the dominant phase when no
		// explicit non-None phase was requested.
		if dust_override > 0.0 && (!ov.has_precip_type || ov.precip_type == .None) {
			weather.precip_type = .Dust
			phase_override = true
		} else if dust_override <= 0.0 && weather.precip_type == .Dust && !ov.has_precip_type {
			weather.precip_type = .None
			phase_override = true
		}
	}

	intensity_forced := ov.has_precip_intensity
	forced_intensity := weather.precip_intensity
	if ov.has_precip_intensity {
		forced_intensity = clamp(ov.precip_intensity, 0.0, 1.0)
		weather.precip_intensity = forced_intensity
	}
	type_forced := ov.has_precip_type
	if ov.has_precip_type && u8(ov.precip_type) <= u8(Precip_Type.Hail) {
		weather.precip_type = ov.precip_type
	}
	if type_forced || intensity_forced || phase_override {
		// An intensity-only override needs a phase when the seeded day is dry;
		// pick rain or snow from the current temperature so raising the slider
		// always produces precipitation.
		if intensity_forced && !type_forced && !phase_override &&
		   (weather.precip_type == .None || weather.precip_type == .Dust) {
			weather.precip_type = weather.ambient_temp_c <= 0.0 ? .Snow : .Rain
		}
		weather.rain_intensity = 0
		weather.snow_intensity = 0
		weather.hail_intensity = 0
		switch weather.precip_type {
		case .Rain:
			weather.rain_intensity = forced_intensity
			weather.dust_intensity = ov.has_dust ? dust_override : 0
			weather.precip_intensity = forced_intensity
		case .Snow:
			weather.snow_intensity = forced_intensity
			weather.dust_intensity = ov.has_dust ? dust_override : 0
			weather.precip_intensity = forced_intensity
		case .Sleet:
			weather.rain_intensity = forced_intensity * 0.5
			weather.snow_intensity = forced_intensity * 0.5
			weather.dust_intensity = ov.has_dust ? dust_override : 0
			weather.precip_intensity = forced_intensity
		case .Hail:
			weather.hail_intensity = forced_intensity
			weather.dust_intensity = ov.has_dust ? dust_override : 0
			weather.precip_intensity = forced_intensity
		case .Dust:
			// Never inherit a stale rain/snow intensity as the dust floor.
			dust_value := weather.dust_intensity
			if ov.has_dust {
				dust_value = dust_override
			} else if intensity_forced {
				dust_value = forced_intensity
			}
			if intensity_forced {
				dust_value = max(dust_value, forced_intensity)
			}
			if dust_value <= 0.0 do dust_value = 1.0
			weather.dust_intensity = clamp(dust_value, 0.0, 1.0)
			if intensity_forced {
				weather.precip_intensity = max(weather.dust_intensity, forced_intensity)
			} else {
				weather.precip_intensity = weather.dust_intensity
			}
		case .None:
			weather.dust_intensity = ov.has_dust ? dust_override : 0
			weather.precip_intensity = 0
		}
		weather.rain_intensity = clamp(weather.rain_intensity, 0.0, 1.0)
		weather.snow_intensity = clamp(weather.snow_intensity, 0.0, 1.0)
		weather.hail_intensity = clamp(weather.hail_intensity, 0.0, 1.0)
		weather.precip_accum_rate = clamp(
			0.65 * weather.rain_intensity + 0.35 * weather.snow_intensity +
			0.45 * weather.hail_intensity,
			0.0, 1.0,
		)
		weather.wetness_rate = WEATHER_WETNESS_RISE_RATE * weather.precip_accum_rate
		if type_forced || phase_override {
			weather.snow_cover_equilibrium =
				weather.precip_type == .Snow || weather.precip_type == .Sleet ? 1.0 : 0.0
		}
	}
	if ov.has_dust && !(type_forced || intensity_forced || phase_override) {
		weather.dust_intensity = dust_override
	}
}

// Weather_Preview_Settings is transient editor/harness state pushed through
// the renderer service to scrub the weather clock and force a day or surface
// cover without editing the map. Never serialized.
Weather_Preview_Settings :: struct {
	day_override:     bool,
	overcast:         f32,
	storm:            f32,
	wind_speed:       f32,
	wind_direction:   f32,
	humidity:         f32,
	dust:             f32,
	precip_type:      Precip_Type,
	precip_intensity: f32,
	// Independent driver overrides applied on top of the seeded day (party
	// Options panel). Unlike day_override these only replace their own driver;
	// the wind/precip values reuse wind_speed and precip_intensity.
	has_temperature_override: bool,
	temperature_c:            f32,
	has_wind_override:        bool,
	has_precip_override:      bool,
	lightning:        f32,
	lightning_seed:   u32,
	cover_override:   bool,
	wetness:          f32,
	snow_cover:       f32,
	dust_cover:       f32,
	puddles:          f32,
	time_override:    bool,
	weather_time_s:   f32,
}

weather_preview_default :: proc() -> Weather_Preview_Settings {
	return {}
}

weather_preview_overrides :: proc(preview: Weather_Preview_Settings) -> (ov: Weather_Overrides, ok: bool) {
	if preview.day_override {
		ov = Weather_Overrides{
			has_overcast = true,
			overcast = preview.overcast,
			has_storm = true,
			storm = preview.storm,
			has_wind_speed = true,
			wind_speed = preview.wind_speed,
			has_wind_direction = true,
			wind_direction = preview.wind_direction,
			has_humidity = true,
			humidity = preview.humidity,
			has_dust = true,
			dust = preview.dust,
			has_precip_type = true,
			precip_type = preview.precip_type,
			has_precip_intensity = true,
			precip_intensity = preview.precip_intensity,
		}
	} else {
		if preview.has_wind_override {
			ov.has_wind_speed = true
			ov.wind_speed = preview.wind_speed
		}
		if preview.has_precip_override {
			ov.has_precip_intensity = true
			ov.precip_intensity = preview.precip_intensity
		}
	}
	if preview.has_temperature_override {
		ov.has_temperature = true
		ov.temperature_c = preview.temperature_c
	}
	ok = preview.day_override || preview.has_temperature_override ||
		preview.has_wind_override || preview.has_precip_override
	if !ok do return Weather_Overrides{}, false
	return ov, true
}

// weather_preview_apply returns the day sample the viewport shows for the
// authored climate and preview state, with optics refreshed.
weather_preview_apply :: proc(
	climate: Climate_Settings,
	weather: Day_Weather,
	preview: Weather_Preview_Settings,
) -> Day_Weather {
	out := weather
	if ov, ok := weather_preview_overrides(preview); ok {
		weather_apply_overrides(&out, ov)
	}
	weather_derive_optics(climate, &out)
	return out
}

// weather_preview_time keeps scrubbed times non-negative and falls back to the
// live wall clock when the scrub is off.
weather_preview_time :: proc(preview: Weather_Preview_Settings, fallback: f32) -> f32 {
	if !preview.time_override do return fallback
	if !(preview.weather_time_s >= 0.0) do return 0.0
	return preview.weather_time_s
}

// weather_next_day_seed advances the authored day selector, skipping 0 which
// means "authored look, no generated day".
weather_next_day_seed :: proc(seed: u64) -> u64 {
	if seed == 0 || seed == ~u64(0) do return 1
	return seed + 1
}

// weather_day_sample derives a reproducible day's weather from the map's
// atmosphere seed inside the authored climate envelope. Seed 0 or a climate
// with weather disabled keeps the authored look exact and only reports the
// climate mean temperature and snow line. Generated days blend smoothly across
// midnight and take their moon phase from weather_moon_phase_at, so the
// contiguous day clock advances the lunar phase one step per day.
weather_day_sample :: proc(settings: Atmosphere_Settings, climate: Climate_Settings) -> Day_Weather {
	normals := climate_normals(climate)
	diurnal_phase := settings.time_of_day / 24.0
	diurnal_phase = diurnal_phase - math.floor(diurnal_phase)
	out := Day_Weather {
		visibility             = 1.0,
		sun_scale              = 1.0,
		rayleigh_scale         = 1.0,
		mie_scale              = 1.0,
		ozone_scale            = 1.0,
		fog_density_scale      = 1.0,
		fog_falloff_scale      = 1.0,
		froxel_density_scale   = 1.0,
		fog_sun_scatter_scale  = 1.0,
		fog_anisotropy_add     = 0.0,
		height_fog_blend_scale = 1.0,
		wind_direction         = settings.wind_direction,
		wind_speed             = settings.wind_speed,
		moon_intensity         = 1.0,
		moon_phase             = 0.5,
		ambient_temp_c         = normals.temp_mean_c,
		wind_temp_c            = normals.temp_mean_c,
		wind_chill_c           = normals.temp_mean_c,
		dew_point_c            = weather_dew_point_c(normals.temp_mean_c, 0.5),
		diurnal_phase          = diurnal_phase,
		snow_line_m            = normals.snow_line_m,
		cloud_base_m           = normals.cloud_base_m,
		aerosol_tint           = AEROSOL_TINT_NEUTRAL,
	}
	for i in 0 ..< 3 {
		layer := settings.cloud_layers[i]
		out.cloud_coverage[i] = layer.coverage
		out.cloud_density[i] = layer.density
		out.cloud_altitude[i] = layer.altitude
		out.cloud_speed[i] = layer.speed
		out.cloud_scale[i] = layer.scale
	}
	if settings.day_seed == 0 || !climate.weather_enabled {
		out.authored = true
		moon_phase := weather_moon_phase_at(settings.day_seed, diurnal_phase)
		moon_lit := 0.5 - 0.5 * math.cos(moon_phase * 2.0 * f32(math.PI))
		out.moon_phase = moon_phase
		out.moon_intensity = clamp(0.20 + 0.95 * moon_lit, 0.05, 1.35)
		return out
	}

	day := settings.day_seed
	salt: u64
	if climate.world_seed != 0 {
		salt = weather_hash64(climate.world_seed + 0x434C494D41544500)
	}
	overcast := weather_smoothstep(0.15, 0.92, climate_roll(weather_roll(day, diurnal_phase, 1, salt), normals.cloud_cover))
	humidity := clamp(
		0.55 * climate_roll(weather_roll(day, diurnal_phase, 2, salt), normals.humidity) + 0.45 * overcast, 0.0, 1.0,
	)
	fog_roll := weather_smoothstep(0.30, 0.85, climate_roll(weather_roll(day, diurnal_phase, 3, salt), normals.fog_mean))
	ground_fog := clamp((humidity - 0.30) / 0.55, 0.0, 1.0) * fog_roll
	froxel_fog := clamp(
		0.45 * weather_roll(day, diurnal_phase, 4, salt) + 0.40 * overcast + 0.30 * humidity - 0.10,
		0.0, 1.0,
	)
	haze := clamp(
		0.35 * humidity + 0.55 * climate_roll(weather_roll(day, diurnal_phase, 5, salt), normals.haze_mean), 0.0, 1.0,
	)
	murky := clamp(0.50 * haze + 0.30 * overcast + 0.20 * ground_fog, 0.0, 1.0)

	// Humid air lowers the condensation level below the climate mean.
	out.cloud_base_m = max(
		normals.cloud_base_m - 350.0 * (humidity - normals.humidity),
		max(climate.elevation_m, 0.0) + 150.0,
	)
	out.overcast = overcast
	out.humidity = humidity
	out.haze = haze
	out.ground_fog = ground_fog
	out.froxel_fog = froxel_fog

	wind_angle := settings.wind_direction + (weather_roll(day, diurnal_phase, 6, salt) - 0.5) * 1.6
	wind_gust := weather_smoothstep(0.10, 0.92, climate_roll(weather_roll(day, diurnal_phase, 7, salt), normals.wind_mean))
	// Gusty rolls stay the driver, with overcast lifting the baseline so heavy
	// cloud days tend to be windier without every cloudy day becoming a gale.
	wind_factor := (0.25 + 1.35 * wind_gust + (0.25 + 0.35 * wind_gust) * overcast) * normals.wind_scale
	out.wind_direction = wind_angle
	out.wind_speed = clamp(settings.wind_speed * wind_factor, 0.0, 120.0)

	// Temperature: a three-uniform sum approximates a normal draw so most days
	// sit near the climate mean with occasional warm/cold extremes.
	temperature_z := weather_roll(day, diurnal_phase, WEATHER_STREAM_TEMP_A, salt) +
		weather_roll(day, diurnal_phase, WEATHER_STREAM_TEMP_B, salt) +
		weather_roll(day, diurnal_phase, WEATHER_STREAM_TEMP_C, salt) - 1.5
	// Diurnal wave: minimum near 03:00, maximum near 15:00, scaled by the
	// climate's dry/clear diurnal range.
	diurnal_wave := math.sin((diurnal_phase - 0.375) * 2.0 * math.PI)
	ambient_temp_c := normals.temp_mean_c + normals.temp_sigma_c * temperature_z * 2.0 +
		0.5 * normals.diurnal_range_c * diurnal_wave
	out.ambient_temp_c = ambient_temp_c
	out.dew_point_c = weather_dew_point_c(ambient_temp_c, humidity)
	front_swing := (weather_roll(day, diurnal_phase, WEATHER_STREAM_WIND_FRONT, salt) - 0.5) * 2.0 * normals.wind_temp_swing_c
	wind_influence := clamp(out.wind_speed / 18.0, 0.10, 1.0)
	out.wind_temp_c = ambient_temp_c + front_swing * wind_influence
	out.wind_chill_c = weather_wind_chill_c(ambient_temp_c, out.wind_speed)

	storm_roll := weather_roll(day, diurnal_phase, WEATHER_STREAM_STORM, salt)
	// Storms need a thick cloud deck and a humid air mass, then the independent
	// storm roll decides whether that overcast actually turns convective.
	out.storm_intensity = clamp(
		weather_smoothstep(0.50, 0.95, overcast) * normals.storm_prob * 3.0 *
		(0.25 + 0.75 * storm_roll) * (0.60 + 0.40 * humidity),
		0.0, 1.0,
	)
	// Storms ramp gusts and close visibility beyond the calm-day rolls.
	out.wind_speed = clamp(out.wind_speed * (1.0 + 0.45 * out.storm_intensity), 0.0, 120.0)
	out.wind_chill_c = weather_wind_chill_c(out.ambient_temp_c, out.wind_speed)

	precip := Precip_Type.None
	precip_intensity := f32(0)
	cloud_temp_c := ambient_temp_c - CLIMATE_TEMPERATURE_LAPSE_C_PER_M *
		max(out.cloud_base_m - max(climate.elevation_m, 0.0), 0.0)
	// Rain is likelier under a thick deck and in convective storms, but the
	// independent precip roll still leaves some overcast days dry.
	precip_chance := clamp(
		normals.precip_prob * (0.35 + 0.85 * overcast) + 0.55 * out.storm_intensity,
		0.0, 1.0,
	)
	if weather_roll(day, diurnal_phase, WEATHER_STREAM_PRECIP, salt) < precip_chance {
		// Full-strength scaling from the seed: light drizzle through downpour.
		// Overcast and storm severity lift how heavy a seeded rain can get.
		severity := clamp(0.20 + 0.55 * overcast + 0.45 * out.storm_intensity, 0.0, 1.0)
		precip_intensity = clamp(
			0.05 + 0.95 * weather_smoothstep(
				0.15, 0.78, weather_roll(day, diurnal_phase, WEATHER_STREAM_PRECIP_INTENSITY, salt),
			) * severity + 0.25 * out.storm_intensity,
			0.0, 1.0,
		)
		// Phase by surface and cloud-base temperature: snow aloft can still melt
		// into sleet before reaching a warm surface, but a hot day never snows.
		if ambient_temp_c <= -1.0 {
			precip = .Snow
		} else if cloud_temp_c <= -1.0 && ambient_temp_c <= 1.5 {
			precip = .Snow
		} else if cloud_temp_c <= -1.0 {
			precip = .Sleet
		} else if ambient_temp_c >= 1.5 {
			precip = .Rain
		} else {
			precip = .Sleet
		}
		// Hail forms in strong convective storms when the cloud layer is well
		// below freezing but the surface is warm enough for liquid rain.
		if (precip == .Rain || precip == .Sleet) && out.storm_intensity >= 0.15 &&
		   cloud_temp_c <= -1.0 {
			hail_chance := (out.storm_intensity - 0.15) * 1.5
			if weather_roll(day, diurnal_phase, WEATHER_STREAM_HAIL, salt) < hail_chance {
				precip = .Hail
			}
		}
	}
	if precip == .None && weather_roll(day, diurnal_phase, WEATHER_STREAM_DUST, salt) < normals.dust_prob {
		dust_gate := weather_smoothstep(0.45, 0.85, wind_gust)
		if dust_gate > 0.0 {
			precip = .Dust
			precip_intensity = clamp(
				dust_gate * (0.4 + 0.6 * weather_roll(day, diurnal_phase, WEATHER_STREAM_DUST_INTENSITY, salt)),
				0.0, 1.0,
			)
		}
	}
	out.precip_type = precip
	out.precip_intensity = precip_intensity
	if precip == .Dust do out.dust_intensity = precip_intensity
	switch precip {
	case .Rain:
		out.rain_intensity = precip_intensity
	case .Snow:
		out.snow_intensity = precip_intensity
	case .Sleet:
		out.rain_intensity = 0.50 * precip_intensity
		out.snow_intensity = 0.50 * precip_intensity
	case .Hail:
		out.hail_intensity = precip_intensity
	case .None, .Dust:
	}
	out.precip_accum_rate = clamp(
		0.65 * out.rain_intensity + 0.35 * out.snow_intensity +
		0.45 * out.hail_intensity,
		0.0, 1.0,
	)
	out.wetness_rate = WEATHER_WETNESS_RISE_RATE * out.precip_accum_rate
	// Snow settles when the surface is near or below freezing and melts away
	// once the day warms past it.
	snow_settle := 1.0 - weather_smoothstep(-1.0, 3.0, ambient_temp_c)
	out.snow_cover_equilibrium = clamp(out.snow_intensity * 1.25 * snow_settle, 0.0, 1.0)

	weather_derive_optics(climate, &out)

	moon_phase := weather_moon_phase_at(day, diurnal_phase)
	moon_lit := 0.5 - 0.5 * math.cos(moon_phase * 2.0 * f32(math.PI))
	moon_clarity := weather_roll(day, diurnal_phase, 9, salt)
	out.moon_phase = moon_phase
	out.moon_intensity = clamp(
		(0.20 + 0.95 * moon_lit) * (0.55 + 0.65 * moon_clarity) *
		(1.0 - 0.35 * overcast) * (1.0 - 0.25 * murky),
		0.05, 1.35,
	)

	layer_weights := [3]f32{1.0, 0.55, 0.35}
	cloud_offset := out.cloud_base_m - CLIMATE_CLOUD_BASE_REFERENCE_M
	for i in 0 ..< 3 {
		base := settings.cloud_layers[i]
		offset := u64(20 + i * 8)
		r_cov := weather_roll(day, diurnal_phase, offset + 0, salt)
		r_dens := weather_roll(day, diurnal_phase, offset + 1, salt)
		r_scale := weather_roll(day, diurnal_phase, offset + 2, salt)
		r_speed := weather_roll(day, diurnal_phase, offset + 3, salt)
		r_alt := weather_roll(day, diurnal_phase, offset + 4, salt)
		r_time := weather_roll(day, diurnal_phase, offset + 5, salt)
		coverage := base.coverage * (0.78 + 0.44 * r_cov) +
			overcast * (1.0 - base.coverage) * layer_weights[i] * (0.65 + 0.60 * r_cov)
		out.cloud_coverage[i] = clamp(coverage, 0.0, 1.0)
		out.cloud_density[i] = clamp(
			base.density * (0.70 + 0.65 * r_dens + 0.55 * overcast), 0.0, 4.0,
		)
		out.cloud_scale[i] = clamp(base.scale * (0.85 + 0.30 * r_scale), 0.05, 8.0)
		out.cloud_speed[i] = clamp(base.speed * (0.80 + 0.45 * r_speed), 0.0, 16.0)
		altitude := base.altitude * (0.92 + 0.16 * r_alt) + cloud_offset
		out.cloud_altitude[i] = clamp(altitude, max(out.cloud_base_m, 10.0), 60000.0)
		out.cloud_layer_time[i] = (r_time - 0.5) * 900.0
	}
	return out
}

// Phase 5 ground drift / storm medium. Mirrors Common/Weather.glsl.
WEATHER_DRIFT_WIND_MIN :: f32(4.0)
WEATHER_DRIFT_WIND_FULL :: f32(16.0)
WEATHER_DRIFT_SNOW_HEIGHT_MIN :: f32(0.3)
WEATHER_DRIFT_SNOW_HEIGHT_MAX :: f32(3.0)
WEATHER_DRIFT_DUST_HEIGHT_MIN :: f32(10.0)
WEATHER_DRIFT_DUST_HEIGHT_MAX :: f32(30.0)
WEATHER_DRIFT_FALLOFF_RATIO :: f32(2.5)
WEATHER_DRIFT_DUST_DENSITY :: f32(0.050)
WEATHER_DRIFT_SNOW_DENSITY :: f32(0.060)
WEATHER_SQUALL_DENSITY :: f32(0.050)
WEATHER_RAIN_SPRAY_DENSITY :: f32(0.055)
WEATHER_SQUALL_HEIGHT :: f32(90.0)

// Curl noise added to the advected drift flow. Bounded sideways speed on top
// of the mean drift advection.
WEATHER_CURL_SPEED :: f32(1.5)
WEATHER_CURL_FEATURE_M :: f32(48.0)
WEATHER_CURL_SEED :: i32(131)

Weather_Drift_Kind :: enum u8 {
	None,
	Snow,
	Dust,
}

// Weather_Drift is the per-frame near-ground weather medium: blowing snow or
// a sandstorm layer plus the amount of moving squall front. The renderer
// derives it from the day sample and the accumulated snow cover, then uploads
// the scalars to Gpu_Frame_Global_Context.
Weather_Drift :: struct {
	kind:      Weather_Drift_Kind,
	intensity: f32,
	height:    f32,
	falloff:   f32,
	squall:    f32,
}

@(private = "file")
weather_wind_vec2 :: proc(weather: Day_Weather) -> [2]f32 {
	speed := max(weather.wind_speed, 0.0)
	return {math.cos(weather.wind_direction) * speed, math.sin(weather.wind_direction) * speed}
}

// weather_drift_at derives the drift layer and squall intensity from the day
// weather and the live surface snow cover. Blowing snow needs cover (or fresh
// snow) plus wind above WEATHER_DRIFT_WIND_MIN; dust needs a dust day, dry air
// and the same wind gate. Snow and dust cannot co-occur in one sample, so the
// stronger driver wins.
weather_drift_at :: proc(weather: Day_Weather, snow_cover: f32) -> Weather_Drift {
	out: Weather_Drift
	wind_energy := clamp(
		(weather.wind_speed - WEATHER_DRIFT_WIND_MIN) /
		(max(WEATHER_DRIFT_WIND_FULL - WEATHER_DRIFT_WIND_MIN, 0.01)),
		0.0, 1.0,
	)

	if wind_energy > 0.0 {
		cover := clamp(snow_cover, 0.0, 1.0)
		snow_source := max(
			cover,
			clamp(0.65 * weather.snow_intensity + 0.45 * weather.snow_cover_equilibrium, 0.0, 1.0),
		)
		snow_intensity := snow_source * (0.20 + 0.80 * wind_energy)
		dust_intensity := clamp(
			weather.dust_intensity * (0.25 + 0.75 * wind_energy) *
			clamp(1.15 - 0.60 * weather.humidity, 0.25, 1.0),
			0.0, 1.0,
		)
		if dust_intensity >= snow_intensity && dust_intensity > 0.001 {
			out.kind = .Dust
			out.intensity = dust_intensity
			out.height = WEATHER_DRIFT_DUST_HEIGHT_MIN +
				(WEATHER_DRIFT_DUST_HEIGHT_MAX - WEATHER_DRIFT_DUST_HEIGHT_MIN) *
				clamp(0.55 * dust_intensity + 0.45 * weather.dust_intensity, 0.0, 1.0)
		} else if snow_intensity > 0.001 {
			out.kind = .Snow
			out.intensity = snow_intensity
			out.height = WEATHER_DRIFT_SNOW_HEIGHT_MIN +
				(WEATHER_DRIFT_SNOW_HEIGHT_MAX - WEATHER_DRIFT_SNOW_HEIGHT_MIN) *
				clamp(0.55 * snow_intensity + 0.45 * weather.snow_intensity, 0.0, 1.0)
		}
		if out.kind != .None {
			out.falloff = clamp(WEATHER_DRIFT_FALLOFF_RATIO / max(out.height, 0.1), 0.02, 12.0)
		}
	}

	wind_scale := clamp(weather.wind_speed / 14.0, 0.0, 1.0)
	out.squall = clamp(
		(0.65 * weather.storm_intensity + 0.35 * weather.rain_intensity +
		 0.25 * weather.snow_intensity) * wind_scale,
		0.0, 1.0,
	)
	return out
}

// weather_drift_visibility scales visibility down as the drift medium thickens.
weather_drift_visibility :: proc(drift: Weather_Drift) -> f32 {
	return clamp(1.0 - 0.50 * drift.intensity - 0.20 * drift.squall, 0.20, 1.0)
}

// weather_effective_visibility folds the live drift into the day visibility.
weather_effective_visibility :: proc(weather: Day_Weather, snow_cover: f32) -> f32 {
	drift := weather_drift_at(weather, snow_cover)
	return clamp(weather.visibility * weather_drift_visibility(drift), 0.05, 1.0)
}

// Stateless sub-day noise shared with Common/Weather.glsl. All of these are pure
// functions of wind, position and deterministic time.
@(private = "file")
weather_hash2 :: proc(px, py, seed: i32) -> f32 {
	x := u32(px) * 1597334677
	x ~= u32(py) * 3812015801
	x ~= u32(seed) * 2798796415
	x ~= x >> 16
	x *= 0x7feb352d
	x ~= x >> 15
	x *= 0x846ca68b
	x ~= x >> 16
	return f32(x & 0xFFFF) / 65535.0
}

@(private = "file")
weather_value_noise2 :: proc(x, y: f32, seed: i32) -> f32 {
	flx := math.floor(x)
	fly := math.floor(y)
	fx := x - flx
	fy := y - fly
	ux := fx * fx * fx * (fx * (fx * 6.0 - 15.0) + 10.0)
	uy := fy * fy * fy * (fy * (fy * 6.0 - 15.0) + 10.0)
	ix := i32(flx)
	iy := i32(fly)
	a := weather_hash2(ix, iy, seed)
	b := weather_hash2(ix + 1, iy, seed)
	c := weather_hash2(ix, iy + 1, seed)
	d := weather_hash2(ix + 1, iy + 1, seed)
	top := a + (b - a) * ux
	bottom := c + (d - c) * ux
	return top + (bottom - top) * uy
}

@(private = "file")
weather_front_from_wind :: proc(wind: [2]f32, x, z, time: f32) -> f32 {
	speed := math.sqrt(wind[0] * wind[0] + wind[1] * wind[1])
	dirx, dirz := f32(1.0), f32(0.0)
	if speed > 1e-4 {
		dirx = wind[0] / speed
		dirz = wind[1] / speed
	}
	along := x * dirx + z * dirz
	across := -x * dirz + z * dirx
	front_speed := max(speed * 0.65, 1.5)
	adv := along - time * front_speed
	slow := weather_value_noise2(adv / 260.0, across / 520.0, 17)
	fast := weather_value_noise2(adv / 90.0 + time * 0.03, across / 160.0, 43)
	return clamp(0.65 * slow + 0.35 * fast, 0.0, 1.0)
}

@(private = "file")
weather_storm_cell_from_wind :: proc(wind: [2]f32, x, z, time: f32) -> f32 {
	px := (x - wind[0] * time * 0.45) / 512.0
	pz := (z - wind[1] * time * 0.45) / 512.0
	cx := i32(math.floor(px))
	cz := i32(math.floor(pz))
	h := weather_hash2(cx, cz, 91)
	return weather_smoothstep(0.55, 0.85, h)
}

// weather_front_at is the 0..1 advecting front envelope at a world position.
// Mirrors bf_weather_front in Common/Weather.glsl.
weather_front_at :: proc(weather: Day_Weather, position: [3]f32, time: f32) -> f32 {
	return weather_front_from_wind(weather_wind_vec2(weather), position[0], position[2], time)
}

// weather_storm_cell_at is the 0..1 storm-cell mask drifting with the wind.
weather_storm_cell_at :: proc(weather: Day_Weather, position: [3]f32, time: f32) -> f32 {
	return weather_storm_cell_from_wind(weather_wind_vec2(weather), position[0], position[2], time)
}

// weather_precip_modulation gently scales precipitation intensity for passing
// fronts and storm cells. Mirrors bf_weather_precip_modulation.
weather_precip_modulation :: proc(weather: Day_Weather, position: [3]f32, time: f32) -> f32 {
	wind := weather_wind_vec2(weather)
	front := weather_front_from_wind(wind, position[0], position[2], time)
	cell := weather_storm_cell_from_wind(wind, position[0], position[2], time)
	return clamp(
		0.80 + 0.20 * front + 0.30 * cell * clamp(weather.storm_intensity, 0.0, 1.0),
		0.72, 1.32,
	)
}

// weather_drift_noise_at is the advected drift density noise. Mirrors
// bf_weather_drift_noise.
weather_drift_noise_at :: proc(
	weather: Day_Weather,
	position: [3]f32,
	time: f32,
	height: f32,
) -> f32 {
	wind := weather_wind_vec2(weather)
	speed := math.sqrt(wind[0] * wind[0] + wind[1] * wind[1])
	dirx, dirz := f32(1.0), f32(0.0)
	if speed > 1e-4 {
		dirx = wind[0] / speed
		dirz = wind[1] / speed
	}
	adv_speed := max(speed * 0.55, 0.8)
	px := position[0] - dirx * time * adv_speed
	pz := position[2] - dirz * time * adv_speed
	f1 := 1.0 / max(height * 1.5, 2.0)
	f2 := 1.0 / max(height * 0.55, 0.8)
	n1 := weather_value_noise2(px * f1 + 7.3, pz * f1 + 1.7, 101)
	n2 := weather_value_noise2(px * f2 + 19.1, pz * f2 + 5.3, 211)
	return clamp(0.35 + 1.05 * (0.62 * n1 + 0.38 * n2), 0.0, 1.8)
}

// weather_flow_at is the advected drift velocity (mean drift plus curl noise)
// at a world position. Mirrors bf_weather_flow in Common/Weather.glsl.
weather_flow_at :: proc(weather: Day_Weather, position: [3]f32, time: f32) -> [2]f32 {
	wind := weather_wind_vec2(weather)
	speed := math.sqrt(wind[0] * wind[0] + wind[1] * wind[1])
	dirx, dirz := f32(1.0), f32(0.0)
	if speed > 1e-4 {
		dirx = wind[0] / speed
		dirz = wind[1] / speed
	}
	adv_speed := max(speed * 0.55, 0.8)
	px := position[0] - dirx * time * adv_speed
	pz := position[2] - dirz * time * adv_speed
	f := 1.0 / WEATHER_CURL_FEATURE_M
	d := f32(0.02)
	qx := px * f
	qz := pz * f
	dndx := weather_value_noise2(qx + d, qz, WEATHER_CURL_SEED) -
		weather_value_noise2(qx - d, qz, WEATHER_CURL_SEED)
	dndz := weather_value_noise2(qx, qz + d, WEATHER_CURL_SEED) -
		weather_value_noise2(qx, qz - d, WEATHER_CURL_SEED)
	inv := WEATHER_CURL_SPEED / (2.0 * d)
	return {dirx * adv_speed + dndz * inv, dirz * adv_speed - dndx * inv}
}

// Lightning schedule: time-sliced hashes gated by storm intensity and the
// drifting storm-cell mask. A strike fires at the start of an 1/8 s slice and
// decays exponentially, so audio/scripts and the GPU flash read the same
// deterministic schedule.
WEATHER_LIGHTNING_SLICE_S :: f32(0.125)
WEATHER_LIGHTNING_DECAY_S :: f32(0.16)
WEATHER_LIGHTNING_SLICE_RATE :: f32(0.30)
WEATHER_LIGHTNING_CELL_M :: f32(256.0)
// Thunder travels at the speed of sound; audio schedules the rumble from the
// strike distance so flash and thunder stay in sync.
WEATHER_THUNDER_SPEED_M_S :: f32(343.0)

Weather_Lightning :: struct {
	intensity: f32,
	seed:      u32,
}

// Weather_Lightning_Strike is one scheduled strike in the forward lightning
// schedule: slice start time, peak flash intensity and the seed shared with the
// bolt geometry.
Weather_Lightning_Strike :: struct {
	time:      f32,
	intensity: f32,
	seed:      u32,
}

// Weather_Lightning_Bolt is the seeded bolt path derived from a strike seed. The
// sky shader mirrors this exact layout (bf_weather_lightning_bolt).
Weather_Lightning_Bolt :: struct {
	azimuth_rad: f32,
	distance_m:  f32,
	lean:        f32,
}

weather_lightning_bolt :: proc(seed: u32) -> Weather_Lightning_Bolt {
	h0 := weather_hash32(seed ~ 0x9E3779B9)
	h1 := weather_hash32(h0 + 0x7F4A7C15)
	h2 := weather_hash32(h1 + 0x7F4A7C15)
	return {
		azimuth_rad = weather_unit32(h0) * 2.0 * math.PI,
		distance_m  = 320.0 + 800.0 * weather_unit32(h1),
		lean        = weather_unit32(h2) * 2.0 - 1.0,
	}
}

// weather_lightning_slice_chance is the per-slice strike probability at a world
// position and time. Gated by storm intensity, rain and the drifting storm-cell
// mask; zero when the weather cannot produce lightning.
@(private = "file")
weather_lightning_slice_chance :: proc(weather: Day_Weather, position: [3]f32, time: f32) -> f32 {
	storm := clamp(weather.storm_intensity, 0.0, 1.0)
	if !(storm > 0.01) do return 0.0
	// Lightning stays a convective rain/hail feature: snow, sleet and dust storms stay dark.
	if weather.precip_type != .Rain && weather.precip_type != .Hail do return 0.0
	rain_intensity := max(weather.rain_intensity, weather.hail_intensity)
	if !(rain_intensity > 0.001) do return 0.0
	cell := weather_storm_cell_from_wind(weather_wind_vec2(weather), position[0], position[2], time)
	// Heavy rain drives strikes; drizzle under a weak storm stays mostly quiet.
	heavy := clamp(rain_intensity * 1.4, 0.0, 1.0)
	gate := storm * heavy * (0.20 + 0.80 * cell)
	if !(gate > 0.001) do return 0.0
	return gate * WEATHER_LIGHTNING_SLICE_RATE
}

@(private = "file")
weather_lightning_slice_seed :: proc(px, pz, slice: i32) -> u32 {
	return u32(weather_hash2(px + 3, pz + 5, slice) * 16777215.0) ~ (u32(slice) << 8)
}

weather_lightning_at :: proc(
	weather: Day_Weather,
	position: [3]f32,
	time: f32,
) -> Weather_Lightning {
	out: Weather_Lightning
	chance := weather_lightning_slice_chance(weather, position, time)
	if !(chance > 0.0) do return out

	slice_float := math.floor(time / WEATHER_LIGHTNING_SLICE_S)
	slice := i32(slice_float)
	tau := time - f32(slice) * WEATHER_LIGHTNING_SLICE_S
	px := i32(math.floor(position[0] / WEATHER_LIGHTNING_CELL_M))
	pz := i32(math.floor(position[2] / WEATHER_LIGHTNING_CELL_M))

	// The previous slice still contributes through the decay tail so a single
	// strike stays visible across slice boundaries.
	for k in 0 ..< 2 {
		s := slice - i32(k)
		tau_k := tau + f32(k) * WEATHER_LIGHTNING_SLICE_S
		decay := math.exp(-tau_k / WEATHER_LIGHTNING_DECAY_S)
		if decay < 0.01 do continue
		roll := weather_hash2(px, pz, s)
		if roll >= chance do continue
		bright := 0.35 + 0.65 * weather_hash2(px + 17, pz - 31, s)
		intensity := clamp(bright * decay, 0.0, 1.0)
		if intensity > out.intensity {
			out.intensity = intensity
			out.seed = weather_lightning_slice_seed(px, pz, s)
		}
	}
	return out
}

// weather_lightning_next_strike scans the deterministic lightning schedule
// forward from `time` up to `horizon_s` and returns the next scheduled strike.
// Audio and scripts can schedule thunder ahead of the flash from the same
// slice hashes the GPU flash reads.
weather_lightning_next_strike :: proc(
	weather: Day_Weather,
	position: [3]f32,
	time: f32,
	horizon_s: f32 = 8.0,
) -> (strike: Weather_Lightning_Strike, ok: bool) {
	horizon := clamp(horizon_s, 0.0, 60.0)
	if !(horizon > 0.0) do return
	// Weather-level gates do not change over time; bail before scanning.
	storm := clamp(weather.storm_intensity, 0.0, 1.0)
	if !(storm > 0.01) do return
	if weather.precip_type != .Rain && weather.precip_type != .Hail do return
	if !(max(weather.rain_intensity, weather.precip_intensity) > 0.001) do return

	px := i32(math.floor(position[0] / WEATHER_LIGHTNING_CELL_M))
	pz := i32(math.floor(position[2] / WEATHER_LIGHTNING_CELL_M))
	end_time := time + horizon
	s := i32(math.floor(time / WEATHER_LIGHTNING_SLICE_S)) + 1
	for {
		slice_time := f32(s) * WEATHER_LIGHTNING_SLICE_S
		if slice_time > end_time do break
		chance := weather_lightning_slice_chance(weather, position, slice_time)
		if chance > 0.0 {
			roll := weather_hash2(px, pz, s)
			if roll < chance {
				bright := 0.35 + 0.65 * weather_hash2(px + 17, pz - 31, s)
				return Weather_Lightning_Strike {
					time      = slice_time,
					intensity = bright,
					seed      = weather_lightning_slice_seed(px, pz, s),
				}, true
			}
		}
		s += 1
	}
	return
}

// weather_thunder_delay_s is the flight time of thunder over `distance_m`.
weather_thunder_delay_s :: proc(distance_m: f32) -> f32 {
	return max(distance_m, 0.0) / WEATHER_THUNDER_SPEED_M_S
}

// weather_lightning_thunder_delay derives the delay from the strike seed's bolt
// distance so audio can schedule the rumble from the same seed the sky uses.
weather_lightning_thunder_delay :: proc(seed: u32) -> f32 {
	return weather_thunder_delay_s(weather_lightning_bolt(seed).distance_m)
}

// Weather_Surface_State is the accumulated wetness, puddle, snow and dust cover
// on exposed surfaces. The renderer steps it each frame; the fields are uploaded
// to the frame context for material, terrain and thermal response.
Weather_Surface_State :: struct {
	wetness:    f32,
	puddles:    f32,
	snow_cover: f32,
	dust_cover: f32,
}

// weather_surface_step advances the cover state toward the day's precipitation
// targets and dries/melts it under warmth and solar exposure. Pure and
// deterministic for a given state, weather sample, dt and sun factor.
weather_surface_step :: proc(
	state: Weather_Surface_State,
	weather: Day_Weather,
	dt: f32,
	sun_factor: f32,
) -> Weather_Surface_State {
	out := state
	out.wetness = clamp(out.wetness, 0.0, WEATHER_WETNESS_MAX)
	out.puddles = clamp(out.puddles, 0.0, WEATHER_PUDDLE_MAX)
	out.snow_cover = clamp(out.snow_cover, 0.0, WEATHER_SNOW_COVER_MAX)
	out.dust_cover = clamp(out.dust_cover, 0.0, WEATHER_DUST_COVER_MAX)
	delta := clamp(dt, 0.0, 1.0)
	if delta <= 0.0 do return out

	warm := clamp((weather.ambient_temp_c + 5.0) / 35.0, 0.0, 1.0)
	sun := clamp(sun_factor, 0.0, 1.0)
	wet_target := clamp(
		weather.rain_intensity + 0.35 * weather.snow_intensity, 0.0, WEATHER_WETNESS_MAX)
	if wet_target > out.wetness {
		gain := max(weather.wetness_rate, WEATHER_WETNESS_RISE_RATE * 0.15 * wet_target)
		out.wetness = min(wet_target, out.wetness + gain * delta)
	} else if wet_target < out.wetness {
		dry := WEATHER_WETNESS_DRY_RATE * (0.35 + 0.65 * warm + 0.90 * sun)
		out.wetness = max(wet_target, out.wetness - dry * delta)
	}

	// Standing water fills slowly from rain/sleet and drains faster when warm
	// and sunlit. The shader pools it into local height depressions.
	puddle_target := clamp(weather.rain_intensity, 0.0, 1.0) * WEATHER_PUDDLE_MAX
	if puddle_target > out.puddles {
		gain := WEATHER_PUDDLE_RISE_RATE *
			(0.35 + 0.65 * clamp(weather.rain_intensity, 0.0, 1.0))
		out.puddles = min(puddle_target, out.puddles + gain * delta)
	} else if puddle_target < out.puddles {
		drain := WEATHER_PUDDLE_DRAIN_RATE * (0.35 + 0.65 * warm + 0.90 * sun)
		out.puddles = max(puddle_target, out.puddles - drain * delta)
	}

	snow_target := clamp(weather.snow_cover_equilibrium, 0.0, WEATHER_SNOW_COVER_MAX)
	if snow_target > out.snow_cover {
		gain := WEATHER_SNOW_ACCUM_RATE * (0.35 + 0.65 * snow_target)
		out.snow_cover = min(snow_target, out.snow_cover + gain * delta)
	} else if snow_target < out.snow_cover {
		melt := WEATHER_SNOW_MELT_RATE * (0.35 + 0.65 * warm + 0.90 * sun)
		out.snow_cover = max(snow_target, out.snow_cover - melt * delta)
	}

	// Dust settles only when the wind can lift it and precipitation washes it out.
	wind_gate := clamp(
		(weather.wind_speed - WEATHER_DRIFT_WIND_MIN) /
		max(WEATHER_DRIFT_WIND_FULL - WEATHER_DRIFT_WIND_MIN, 0.01),
		0.0, 1.0,
	)
	wash := clamp(weather.rain_intensity + 0.8 * weather.snow_intensity + 0.7 * weather.hail_intensity, 0.0, 1.0)
	dust_target := clamp(
		weather.dust_intensity * wind_gate * (1.0 - wash), 0.0, WEATHER_DUST_COVER_MAX)
	if dust_target > out.dust_cover {
		gain := WEATHER_DUST_ACCUM_RATE * (0.35 + 0.65 * dust_target)
		out.dust_cover = min(dust_target, out.dust_cover + gain * delta)
	} else if dust_target < out.dust_cover {
		clear := WEATHER_DUST_CLEAR_RATE * (0.25 + 0.75 * wash)
		out.dust_cover = max(dust_target, out.dust_cover - clear * delta)
	}
	return out
}

// Weather_Runtime_State is the per-frame weather snapshot audio, gameplay and
// scripts read through the renderer service. It bundles the day sample with
// the live surface cover, drift, lightning flash, weather clock and resolved
// sun so consumers never recompute renderer state.
Weather_Runtime_State :: struct {
	weather:      Day_Weather,
	surface:      Weather_Surface_State,
	drift:        Weather_Drift,
	lightning:    Weather_Lightning,
	time:         f32,
	sun_direction: [3]f32,
	sun_radiance: [3]f32,
}

// Weather_Local_State is the sub-day weather at one world position.
Weather_Local_State :: struct {
	precip_intensity: f32,
	rain_intensity:   f32,
	snow_intensity:   f32,
	hail_intensity:   f32,
	dust_intensity:   f32,
	front:            f32,
	storm_cell:       f32,
	lightning:        Weather_Lightning,
	visibility:       f32,
}

// weather_runtime_lightning_at evaluates the deterministic lightning schedule
// at a world position for the snapshot's weather and clock.
weather_runtime_lightning_at :: proc(
	state: ^Weather_Runtime_State,
	position: [3]f32,
) -> Weather_Lightning {
	if state == nil do return {}
	return weather_lightning_at(state.weather, position, state.time)
}

// weather_runtime_next_lightning scans the snapshot's weather clock for the
// next scheduled strike at a world position.
weather_runtime_next_lightning :: proc(
	state: ^Weather_Runtime_State,
	position: [3]f32,
	horizon_s: f32 = 8.0,
) -> (strike: Weather_Lightning_Strike, ok: bool) {
	if state == nil do return
	return weather_lightning_next_strike(state.weather, position, state.time, horizon_s)
}

// weather_local_state_at evaluates the pure sub-day front/storm/precipitation
// fields at a world position for audio, scripts and gameplay.
weather_local_state_at :: proc(
	state: ^Weather_Runtime_State,
	position: [3]f32,
) -> Weather_Local_State {
	out: Weather_Local_State
	if state == nil do return out
	w := state.weather
	mod := weather_precip_modulation(w, position, state.time)
	out.precip_intensity = clamp(w.precip_intensity * mod, 0.0, 1.0)
	out.rain_intensity = clamp(w.rain_intensity * mod, 0.0, 1.0)
	out.snow_intensity = clamp(w.snow_intensity * mod, 0.0, 1.0)
	out.hail_intensity = clamp(w.hail_intensity * mod, 0.0, 1.0)
	out.dust_intensity = clamp(w.dust_intensity * mod, 0.0, 1.0)
	out.front = weather_front_at(w, position, state.time)
	out.storm_cell = weather_storm_cell_at(w, position, state.time)
	out.lightning = weather_lightning_at(w, position, state.time)
	out.visibility = weather_effective_visibility(w, state.surface.snow_cover)
	return out
}

// atmosphere_day_weather is the default-climate day sample used when no
// authored climate is supplied (and the legacy weather entry point).
atmosphere_day_weather :: proc(settings: Atmosphere_Settings) -> Day_Weather {
	return weather_day_sample(settings, climate_settings_default())
}

// atmosphere_apply_weather maps a weather sample back onto the authored
// atmosphere so the CPU lighting and GPU sky evaluate the same day.
atmosphere_apply_weather :: proc(
	settings: Atmosphere_Settings,
	weather: Day_Weather,
) -> Atmosphere_Settings {
	if settings.day_seed == 0 || weather.authored do return settings
	out := settings
	out.rayleigh = clamp(settings.rayleigh * weather.rayleigh_scale, 0.0, 4.0)
	out.mie = clamp(settings.mie * weather.mie_scale, 0.0, 4.0)
	out.ozone = clamp(settings.ozone * weather.ozone_scale, 0.0, 4.0)
	out.haze = clamp(settings.haze + weather.haze_add, 0.0, 4.0)
	// Damp days darken the ground (wet soil/sand) and dry days lift it slightly.
	out.ground_albedo = clamp(
		settings.ground_albedo * (1.06 - 0.18 * weather.humidity - 0.10 * weather.ground_fog),
		0.0, 1.0,
	)
	out.sun_intensity = clamp(settings.sun_intensity * weather.sun_scale, 0.0, 32.0)
	out.wind_direction = weather.wind_direction
	out.wind_speed = weather.wind_speed
	for i in 0 ..< 3 {
		out.cloud_layers[i].coverage = weather.cloud_coverage[i]
		out.cloud_layers[i].density = weather.cloud_density[i]
		out.cloud_layers[i].altitude = weather.cloud_altitude[i]
		out.cloud_layers[i].speed = weather.cloud_speed[i]
		out.cloud_layers[i].scale = weather.cloud_scale[i]
	}
	return out
}

atmosphere_effective_settings :: proc(settings: Atmosphere_Settings) -> Atmosphere_Settings {
	return atmosphere_apply_weather(settings, atmosphere_day_weather(settings))
}

// atmosphere_night_factor mirrors the sky shader's 0..1 night ramp.
atmosphere_night_factor :: proc(sun_dir: [3]f32) -> f32 {
	return 1.0 - weather_smoothstep(-0.10, 0.12, sun_dir[1])
}

// atmosphere_moon_direction places the moon on its own lunar arc for the map's
// latitude, season, time_of_day and moon phase. Phase 0 is the new moon
// (coincident with the sun), 0.5 the full moon (opposite the sun) and the
// intermediate phases shift the diurnal hour angle, so the moon rises and sets
// through the geometric horizon like the sun instead of hovering above it.
// Returns a unit world-space direction toward the moon (y < 0 below the
// horizon).
atmosphere_moon_direction :: proc(
	settings: Atmosphere_Settings,
	climate: Climate_Settings,
	moon_phase: f32,
) -> [3]f32 {
	tod := settings.time_of_day
	for tod < 0 do tod += 24.0
	for tod >= 24 do tod -= 24.0

	phase := moon_phase - math.floor(moon_phase)
	phase_angle := phase * 2.0 * f32(math.PI)
	lat := clamp(climate.latitude_deg, -90.0, 90.0) * (f32(math.PI) / 180.0)
	// At full moon the moon sits opposite the sun on the ecliptic: negated
	// declination and an hour angle half a turn away, which reduces to
	// -sun_direction. At new moon it coincides with the sun.
	decl := climate_solar_declination(climate) * math.cos(phase_angle)
	hour_angle := (tod - 12.0) * (f32(math.PI) / 12.0) - phase_angle

	sin_lat := math.sin(lat)
	cos_lat := math.cos(lat)
	sin_dec := math.sin(decl)
	cos_dec := math.cos(decl)
	cos_h := math.cos(hour_angle)

	up := sin_lat * sin_dec + cos_lat * cos_dec * cos_h
	east := -cos_dec * math.sin(hour_angle)
	north := sin_dec * cos_lat - cos_dec * sin_lat * cos_h

	cs := math.cos(settings.sun_azimuth)
	sn := math.sin(settings.sun_azimuth)
	dir := [3]f32{east * cs - north * sn, up, east * sn + north * cs}
	l := math.sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2])
	if l > 1e-5 do return {dir[0] / l, dir[1] / l, dir[2] / l}
	return {0, 1, 0}
}

ATMOSPHERE_MOON_AMBIENT_COLOR :: [3]f32{0.28, 0.36, 0.58}
ATMOSPHERE_MOON_AMBIENT_SCALE :: f32(0.75)
// Mirrors BF_ATMO_MOON_CURVE / BF_ATMO_MOON_FLOOR in Atmosphere.glsl: the
// compressed moon factor keeps cloud-veiled and gibbous nights readable under
// a fixed gameplay exposure and keeps CPU ambient, GPU moon key, night sky,
// fog and precipitation on one illumination curve.
ATMOSPHERE_MOON_CURVE :: f32(0.65)
// New-moon / heavily overcast nights still need a low moonlit sky fill so
// geometry does not collapse to black while precipitation stays visible.
ATMOSPHERE_MOON_AMBIENT_MIN :: f32(0.17)
// Dense cloud cover blocks the moon from lighting the ground; mirrors
// BF_ATMO_MOON_OVERCAST_FLOOR in Atmosphere.glsl.
ATMOSPHERE_MOON_OVERCAST_FLOOR :: f32(0.30)

// atmosphere_moon_illum is the shared moon illumination factor used by the
// GPU moon key/ambient/sky/fog/precip paths. `overcast` is the effective 0..1
// cloud cover and dims the moon beyond the seeded moon_intensity.
atmosphere_moon_illum :: proc(weather: Day_Weather, overcast: f32) -> f32 {
	m := max(weather.moon_intensity, 0.0)
	illum := max(math.pow(m, ATMOSPHERE_MOON_CURVE), ATMOSPHERE_MOON_AMBIENT_MIN)
	dim := 1.0 - (1.0 - ATMOSPHERE_MOON_OVERCAST_FLOOR) * clamp(overcast, 0.0, 1.0)
	return illum * dim
}

// atmosphere_moon_ambient is the cool night fill that keeps procedural moons
// able to light terrain/props without flattening the night look. Calibrated
// against bf_atmo_moon_radiance and bf_atmo_night_sky in Atmosphere.glsl so
// direct moon, sky ambient, fog and precipitation share one night exposure.
atmosphere_moon_ambient :: proc(weather: Day_Weather) -> [3]f32 {
	return atmosphere_moon_ambient_with_overcast(weather, weather.overcast)
}

// atmosphere_moon_ambient_with_overcast is the shared ambient path including
// the effective overcast (weather driver or closed authored cloud deck).
atmosphere_moon_ambient_with_overcast :: proc(weather: Day_Weather, overcast: f32) -> [3]f32 {
	k := ATMOSPHERE_MOON_AMBIENT_SCALE * atmosphere_moon_illum(weather, overcast)
	return {
		ATMOSPHERE_MOON_AMBIENT_COLOR[0] * k,
		ATMOSPHERE_MOON_AMBIENT_COLOR[1] * k,
		ATMOSPHERE_MOON_AMBIENT_COLOR[2] * k,
	}
}
