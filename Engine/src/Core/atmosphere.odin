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
ATMO_OZONE_CENTER :: f32(25000.0)
@(private = "file")
ATMO_OZONE_WIDTH :: f32(15000.0)

@(private = "file")
ATMO_BETA_RAYLEIGH :: [3]f32{5.8e-6, 13.5e-6, 33.1e-6}
@(private = "file")
ATMO_BETA_MIE :: [3]f32{21.0e-6, 21.0e-6, 21.0e-6}
@(private = "file")
ATMO_BETA_OZONE :: [3]f32{0.650e-6, 1.881e-6, 0.085e-6}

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
	x := (alt - ATMO_OZONE_CENTER) / ATMO_OZONE_WIDTH
	density_ozo := max(1.0 - x * x, 0.0)
	ray := settings.rayleigh * density_ray
	mie := (settings.mie + settings.haze) * density_mie * 1.11
	ozo := settings.ozone * density_ozo
	return {
		ATMO_BETA_RAYLEIGH[0] * ray + ATMO_BETA_MIE[0] * mie + ATMO_BETA_OZONE[0] * ozo,
		ATMO_BETA_RAYLEIGH[1] * ray + ATMO_BETA_MIE[1] * mie + ATMO_BETA_OZONE[1] * ozo,
		ATMO_BETA_RAYLEIGH[2] * ray + ATMO_BETA_MIE[2] * mie + ATMO_BETA_OZONE[2] * ozo,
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
	k := ATMOSPHERE_SUN_KEY_LUMINANCE * 0.24 * max(settings.sun_intensity, 0.0) * day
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
