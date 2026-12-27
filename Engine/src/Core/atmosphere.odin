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

// atmosphere_sun_direction places the sun on a tilted arc from the map's
// time_of_day (hours [0,24]; horizon at 06:00 / 18:00, noon at 12:00) with
// sun_azimuth rotating the whole arc around +Y. Returns a direction toward the
// sun (world space, unit length; y < 0 at night).
atmosphere_sun_direction :: proc(settings: Atmosphere_Settings) -> [3]f32 {
	tod := settings.time_of_day
	for tod < 0 do tod += 24.0
	for tod >= 24 do tod -= 24.0
	phase := (tod - 6.0) / 12.0 * f32(math.PI)
	elevation := math.sin(phase) * 1.05
	azimuth := settings.sun_azimuth + (tod - 12.0) / 12.0 * f32(math.PI)
	ce := math.cos(elevation)
	return {
		ce * math.cos(azimuth),
		math.sin(elevation),
		ce * math.sin(azimuth),
	}
}

@(private = "file")
atmo_extinction :: proc(altitude: f32, settings: Atmosphere_Settings) -> [3]f32 {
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
	return {
		ATMO_BETA_RAYLEIGH[0] * ray + ATMO_BETA_MIE[0] * mie + ATMO_BETA_HAZE[0] * haze + ATMO_BETA_OZONE[0] * ozo,
		ATMO_BETA_RAYLEIGH[1] * ray + ATMO_BETA_MIE[1] * mie + ATMO_BETA_HAZE[1] * haze + ATMO_BETA_OZONE[1] * ozo,
		ATMO_BETA_RAYLEIGH[2] * ray + ATMO_BETA_MIE[2] * mie + ATMO_BETA_HAZE[2] * haze + ATMO_BETA_OZONE[2] * ozo,
	}
}

// atmosphere_sun_transmittance integrates extinction from sea level along the
// sun direction to the top of the atmosphere. Returns the RGB transmittance
// (1 = full white sun above the atmosphere). Zero when the sun is below the
// horizon (the planet occludes it).
atmosphere_sun_transmittance :: proc(dir: [3]f32, settings: Atmosphere_Settings) -> [3]f32 {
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
		ext := atmo_extinction(radius - ATMO_PLANET_RADIUS, settings)
		od[0] += ext[0] * dt
		od[1] += ext[1] * dt
		od[2] += ext[2] * dt
	}
	return {math.exp(-od[0]), math.exp(-od[1]), math.exp(-od[2])}
}

// atmosphere_resolve_sun returns the frame's key light for the active sky mode.
// Procedural mode derives direction and transmittance-tinted radiance from the
// map's time_of_day; HDRI/Hybrid keep the baked environment sun. `ambient` is
// applied to the radiance like the existing renderer convention.
atmosphere_resolve_sun :: proc(
	settings: Atmosphere_Settings,
	sky_mode: Atmosphere_Mode,
	env_dir, env_radiance: [3]f32,
	ambient: f32,
) -> (dir: [3]f32, radiance: [3]f32) {
	dir = env_dir
	radiance = env_radiance
	if sky_mode == .Procedural {
		dir = atmosphere_sun_direction(settings)
		tr := atmosphere_sun_transmittance(dir, settings)
		scale := ATMOSPHERE_SUN_KEY_LUMINANCE * max(settings.sun_intensity, 0.0)
		radiance = {tr[0] * scale, tr[1] * scale, tr[2] * scale}
	}
	radiance = {radiance[0] * ambient, radiance[1] * ambient, radiance[2] * ambient}
	return
}

// atmosphere_sky_ambient approximates the sky's diffuse irradiance for the
// procedural sky so terrain and props do not read the (often night) HDRI cube
// as their only ambient. Fades through twilight and tints warm near the horizon.
atmosphere_sky_ambient :: proc(sun_dir: [3]f32, settings: Atmosphere_Settings) -> [3]f32 {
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
	k := ATMOSPHERE_SUN_KEY_LUMINANCE * 0.24 * max(settings.sun_intensity, 0.0) * day *
		(1.0 + 0.25 * veil)
	return {col[0] * k, col[1] * k, col[2] * k}
}

// atmosphere_cloud_attenuation is the fraction of direct sunlight and sky
// ambient that survives the procedural cloud deck. Clear skies stay near 1;
// dense overcast coverage reduces both so the ground stops reading as sunlit.
atmosphere_cloud_attenuation :: proc(settings: Atmosphere_Settings) -> f32 {
	total := f32(0)
	for i in 0 ..< 3 {
		layer := settings.cloud_layers[i]
		total += clamp(layer.coverage, 0.0, 1.0) * clamp(layer.density, 0.0, 2.0) * (1.0 - 0.18 * f32(i))
	}
	t := clamp((total - 0.25) / 0.75, 0.0, 1.0)
	overcast := t * t * (3.0 - 2.0 * t)
	return 1.0 - 0.65 * overcast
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

// Day_Weather is the deterministic daily weather sample derived from
// Atmosphere_Settings.day_seed. The scalar fields are normalised [0,1] weather
// drivers; the scale fields are multipliers applied to the authored look.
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
}

@(private = "file")
weather_hash64 :: proc(x_in: u64) -> u64 {
	x := x_in
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	return x ~ (x >> 31)
}

@(private = "file")
weather_unit :: proc(seed: u64, stream: u64) -> f32 {
	x := seed + (stream + 1) * 0x9E3779B97F4A7C15
	x = weather_hash64(x)
	return f32(x >> 40) * (1.0 / 16777216.0)
}

@(private = "file")
weather_smoothstep :: proc(edge0, edge1, x: f32) -> f32 {
	t := clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
}

// atmosphere_day_weather derives a reproducible day's weather from the seed.
// Seed 0 is neutral: every derived value equals the authored settings so maps
// created before the seed existed render unchanged.
atmosphere_day_weather :: proc(settings: Atmosphere_Settings) -> Day_Weather {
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
	}
	for i in 0 ..< 3 {
		layer := settings.cloud_layers[i]
		out.cloud_coverage[i] = layer.coverage
		out.cloud_density[i] = layer.density
		out.cloud_altitude[i] = layer.altitude
		out.cloud_speed[i] = layer.speed
		out.cloud_scale[i] = layer.scale
	}
	if settings.day_seed == 0 do return out

	seed := settings.day_seed
	overcast := weather_smoothstep(0.15, 0.92, weather_unit(seed, 1))
	humidity := clamp(
		0.55 * weather_unit(seed, 2) + 0.45 * overcast, 0.0, 1.0,
	)
	fog_roll := weather_smoothstep(0.30, 0.85, weather_unit(seed, 3))
	ground_fog := clamp((humidity - 0.30) / 0.55, 0.0, 1.0) * fog_roll
	froxel_fog := clamp(
		0.45 * weather_unit(seed, 4) + 0.40 * overcast + 0.30 * humidity - 0.10,
		0.0, 1.0,
	)
	haze := clamp(
		0.35 * humidity + 0.55 * weather_unit(seed, 5), 0.0, 1.0,
	)
	murky := clamp(0.50 * haze + 0.30 * overcast + 0.20 * ground_fog, 0.0, 1.0)
	visibility := clamp(1.0 - 0.85 * murky, 0.10, 1.0)

	out.overcast = overcast
	out.humidity = humidity
	out.haze = haze
	out.visibility = visibility
	out.ground_fog = ground_fog
	out.froxel_fog = froxel_fog
	out.rayleigh_scale = 0.92 + 0.16 * (1.0 - murky)
	out.mie_scale = 0.80 + 1.30 * murky
	out.ozone_scale = 0.85 + 0.30 * (1.0 - murky)
	out.haze_add = 0.80 * haze + 0.20 * murky
	out.sun_scale = clamp(0.80 + 0.22 * (1.0 - overcast) + 0.10 * (1.0 - murky), 0.75, 1.20)
	out.fog_density_scale = 0.40 + 0.75 * overcast + 1.00 * ground_fog + 0.25 * haze
	// Additive floor so maps with negligible authored fog still get visible
	// ground mist / froxel fog on seeded foggy days.
	out.fog_density_add = 0.040 * ground_fog + 0.012 * froxel_fog
	out.fog_falloff_scale = 1.0 + 1.8 * ground_fog
	out.fog_base_height_add = 5.0 * ground_fog
	out.froxel_density_scale = 0.45 + 0.85 * froxel_fog + 0.35 * ground_fog
	// Damp, humid and foggy days scatter the key light more strongly and more
	// forward toward the viewer (stronger Tyndall halo / shafts).
	out.fog_sun_scatter_scale = clamp(0.75 + 0.65 * humidity + 0.45 * ground_fog + 0.25 * haze, 0.60, 2.20)
	out.fog_anisotropy_add = clamp(0.08 * humidity + 0.13 * ground_fog + 0.05 * haze, 0.0, 0.30)
	out.height_fog_blend_scale = 1.0 - 0.60 * froxel_fog

	wind_angle := settings.wind_direction + (weather_unit(seed, 6) - 0.5) * 1.6
	wind_gust := weather_smoothstep(0.10, 0.92, weather_unit(seed, 7))
	wind_factor := 0.25 + 1.35 * wind_gust + 0.30 * overcast
	out.wind_direction = wind_angle
	out.wind_speed = clamp(settings.wind_speed * wind_factor, 0.0, 120.0)

	moon_phase := weather_unit(seed, 8)
	moon_lit := 0.5 - 0.5 * math.cos(moon_phase * 2.0 * f32(math.PI))
	moon_clarity := weather_unit(seed, 9)
	out.moon_phase = moon_phase
	out.moon_intensity = clamp(
		(0.20 + 0.95 * moon_lit) * (0.55 + 0.65 * moon_clarity) *
		(1.0 - 0.35 * overcast) * (1.0 - 0.25 * murky),
		0.05, 1.35,
	)

	layer_weights := [3]f32{1.0, 0.55, 0.35}
	for i in 0 ..< 3 {
		base := settings.cloud_layers[i]
		offset := u64(20 + i * 8)
		r_cov := weather_unit(seed, offset + 0)
		r_dens := weather_unit(seed, offset + 1)
		r_scale := weather_unit(seed, offset + 2)
		r_speed := weather_unit(seed, offset + 3)
		r_alt := weather_unit(seed, offset + 4)
		r_time := weather_unit(seed, offset + 5)
		coverage := base.coverage * (0.78 + 0.44 * r_cov) +
			overcast * (1.0 - base.coverage) * layer_weights[i] * (0.65 + 0.60 * r_cov)
		out.cloud_coverage[i] = clamp(coverage, 0.0, 1.0)
		out.cloud_density[i] = clamp(
			base.density * (0.70 + 0.65 * r_dens + 0.55 * overcast), 0.0, 4.0,
		)
		out.cloud_scale[i] = clamp(base.scale * (0.85 + 0.30 * r_scale), 0.05, 8.0)
		out.cloud_speed[i] = clamp(base.speed * (0.80 + 0.45 * r_speed), 0.0, 16.0)
		out.cloud_altitude[i] = clamp(base.altitude * (0.92 + 0.16 * r_alt), 10.0, 60000.0)
		out.cloud_layer_time[i] = (r_time - 0.5) * 900.0
	}
	return out
}

// atmosphere_apply_weather maps a weather sample back onto the authored
// atmosphere so the CPU lighting and GPU sky evaluate the same day.
atmosphere_apply_weather :: proc(
	settings: Atmosphere_Settings,
	weather: Day_Weather,
) -> Atmosphere_Settings {
	if settings.day_seed == 0 do return settings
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

// atmosphere_moon_direction is the moon disc direction used by the sky and fog.
atmosphere_moon_direction :: proc(sun_dir: [3]f32) -> [3]f32 {
	m := [3]f32{-sun_dir[0], abs(sun_dir[1]) + 0.16, -sun_dir[2]}
	l := math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2])
	if !(l > 1e-5) do return {0, 1, 0}
	return {m[0] / l, m[1] / l, m[2] / l}
}

ATMOSPHERE_MOON_AMBIENT_COLOR :: [3]f32{0.24, 0.34, 0.60}
ATMOSPHERE_MOON_AMBIENT_SCALE :: f32(0.20)

// atmosphere_moon_ambient is the cool night fill that keeps procedural moons
// able to light terrain/props without flattening the night look.
atmosphere_moon_ambient :: proc(weather: Day_Weather) -> [3]f32 {
	k := ATMOSPHERE_MOON_AMBIENT_SCALE * max(weather.moon_intensity, 0.0)
	return {
		ATMOSPHERE_MOON_AMBIENT_COLOR[0] * k,
		ATMOSPHERE_MOON_AMBIENT_COLOR[1] * k,
		ATMOSPHERE_MOON_AMBIENT_COLOR[2] * k,
	}
}
