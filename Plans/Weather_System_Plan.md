# Weather, Atmosphere, Fog & Thermal Plan

Status: phases 1-13 implemented (see sections 4, 7, 8, 9, 10, 11, 12, 15, 19, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35)
Scope: `BF_GPU` sky/fog/particles, `Core.atmosphere`, `BF_GPU_Optics`, `BF_Editor_Level`, `BF_MapDB`.

## 1. Goals

- Full overcast that reads and lights like overcast, not like "cumulus with coverage 1".
- God / light rays: canopy and terrain shafts, and cloud-gap (crepuscular) rays through broken/multi-layer decks.
- Visible Tyndall effect: forward scattering in fog, silver lining / forward scatter through cloud edges, spectrally tinted haze and dust.
- Precipitation and storms: rain, snow, sleet, light through heavy, squalls, lightning, driven from weather state, not authored emitters.
- Wind simulation that feeds all of it consistently (foliage, clouds, precipitation, froxel drift).
- Ambient temperature and wind air-mass temperature (can be warmer or colder than ambient), feeding the `BF_GPU_Optics` thermal pass.
- Ground drifting snow / sand squalls and sandstorms rendered through the froxel fog plus matching sky/aerial-perspective tint.
- Procedural weather seeded from editor-authored geography (biome, season, latitude, elevation) so the seed only chooses a day inside that climate's envelope. No snow in hot deserts, no sandstorms in rainforests.
- Backwards compatibility is explicitly **not** a constraint. Existing maps may be re-authored; the climate block may be required instead of optional.

Non-goals (for this plan): full 3D volumetric cloud raymarch (a bounded stretch goal is noted), gameplay effects of temperature (health/damage) beyond exposing the values, audio implementation beyond a contract.

---

## 2. Current state

| Area | Files | Behaviour today |
|---|---|---|
| Weather seed | `Engine/src/Core/atmosphere.odin` (`Day_Weather`, `atmosphere_day_weather`, `weather_unit`) | `day_seed == 0` = authored look. Non-zero = independent uniform rolls for overcast, humidity, fog, haze, wind, moon and cloud layers. Uniform, geography-blind. |
| Sky / clouds | `Modules/BF_GPU/Shaders/Passes/Post/Sky.frag`, `Includes/Common/Atmosphere.glsl` (`bf_atmo_clouds`, `bf_cloud_layer`) | Hillaire LUTs + 3 flat-plane FBM layers, sun disc/halo, stars, moon. No overcast dome, no cloud edge forward scatter, no volumetrics. |
| Cloud shadows | `Passes/Atmosphere/CloudShadow.comp` | 512² ground-projected transmittance, **dominant layer only**, baked per frame into an 8 km window, sampled by `Common/CloudShadow.glsl` and fallback `bf_atmo_cloud_shadow_visibility`. |
| Fog | `Passes/Post/Froxel.comp`, `FroxelFilter.comp`, `FroxelIntegrate.comp`, `Composite.frag` | 128×72×64 froxel grid, spatial-only. Exponential height fog + ≤64 authored `fog_volume` AABBs (`BF_GPU/Fog.odin`, schema `fog_volume`) + Forward+ point/spot in-scatter. Single HG lobe. Shadow-cascade 4-tap PCF already yields canopy shafts. No temporal history, no wind/noise drift, no precipitation medium. |
| Wind | `Core.atmosphere_wind_at`, `BF_GPU/Wind_Field.odin`, `Includes/Common/FoliageWind.glsl` | 64×64 grid of 128 m cells, static per 12 h macro wind. Temporal gust lives only inside the foliage shader. Clouds use `wind * time`; froxel ignores wind. |
| Thermal optics | `Extensions/BF_GPU_Optics/Shaders/Passes/Shading/Traditional/Thermal.frag`, `Terrain/TerrainThermal.frag` | Normalised 0..1 temperature from material mask + solar loading. No ambient air temperature or wind chill input. |
| Particles | `Includes/Common/Particle.glsl`, `Passes/Particle/Simulate.comp`, `BF_GPU/Extraction.odin::extract_particles` | Authored world-space `particle_emitter` entities with fixed positions. Not usable for camera-following precipitation. |
| Serialization | `Core/sdk_renderer.odin` (`Atmosphere_Settings` 120 B, `Volumetric_Fog_Settings` 20 B), `BF_Editor_Level/File.odin` (sections 33, 34) | Per-map atmosphere + volumetric fog records. |
| Editor | `BF_Editor_Level/UI.odin` (`LEVEL_SECTION`, `level_build_atmosphere`), `Persistence.odin`, `Document.odin`, `BF_MapDB` | Atmosphere sliders, cloud layers, day seed field, live weather readout. No climate settings. |
| Renderer | `Modules/BF_GPU/Renderer.odin` (`renderer_weather_sync`, `render_upload_frame_step`), `Gpu_Types.odin` (`Gpu_Frame_Global_Context`, 1880 B with offset asserts) | Per-frame `weather` + `effective_atmosphere` computed on CPU, uploaded into the frame context. |

Structural gaps that drive the work:

1. Weather is not climate-conditioned; a seed rolls uniform values.
2. There is no single per-frame weather state shared by sky, fog, particles, thermal, audio.
3. Wind is not a shared time-varying field; gust only exists in foliage shading.

---

## 3. Architecture

```
Climate_Settings (authored per map: biome, season, latitude, elevation, overrides, world_seed)
        │ climate_normals()
        ▼
Climate_Normals (temperature dist, precip probabilities by phase, humidity, wind, dust, cloud base, storm)
        │ weather_day_sample(normals, day_seed)
        ▼
Weather_State (day sample + derived drivers)
        │ weather_state_at(weather, world_pos, time)   [stateless sub-day fronts/gusts/storms]
        ▼
weather_upload() → Gpu_Frame_Global_Context / Bf_Atmosphere / thermal + audio + scripts
```

Rules:

- All three model layers are pure CPU functions in `Core` (extend `atmosphere.odin` or add `weather.odin` next to it) so the editor, renderer, optics and tests share one implementation.
- Shader mirrors live in `Includes/Common/Atmosphere.glsl` and the frame context GLSL include; keep field names and constants in sync.
- `Weather_State` is the only thing the renderer, optics, audio and gameplay read.
- Sub-day dynamics are stateless functions of `(seed, world position, deterministic time)`, matching the existing "no per-frame simulation state" pattern used by `Wind_Field.odin` and `FoliageWind.glsl`.

---

## 4. Core data model

### 4.1 `Climate_Settings` (per map, new section)

```odin
Biome :: enum u8 {
    Temperate, Boreal, Tundra, Hot_Desert, Cold_Desert, Steppe,
    Mediterranean, Tropical, Savanna, Coastal, Alpine, Wetland,
}

Climate_Settings :: struct {
    biome:            Biome,
    season:           Season,       // Spring/Summer/Autumn/Winter, shared with BF_Foliage
    season_phase:     f32,          // 0..1 progress through the season
    latitude_deg:     f32,          // -90..90 (+ = north)
    elevation_m:      f32,          // base map elevation, drives lapse rate / snow line
    world_seed:       u64,          // stable climate stream for this map
    // Optional artistic overrides (0 = no bias):
    temp_offset_c:    f32,
    precip_bias:      f32,          // -1..+1
    humidity_bias:    f32,
    wind_bias:        f32,
    dust_bias:        f32,
    snow_line_m:      f32,          // 0 = derive from climate
    weather_enabled:  bool,         // false = authored look only
}
```

`Atmosphere_Settings.day_seed` remains the day selector. Effective sample key = `weather_hash(world_seed, day_seed, climate key)`. `weather_enabled == false` or `day_seed == 0` keeps the authored sliders exact (no weather derivation), but climate still exists for editor readouts and the solar arc.

### 4.2 `Climate_Normals` (derived, not serialized)

- `temp_mean_c`, `temp_sigma_c`, `diurnal_range_c`
- `precip_prob` (chance of any precipitation today), `precip_intensity_mean`
- `snow_prob`, `rain_prob`, `sleet_prob` — derived from `precip_prob` and temperature at surface/cloud base
- `storm_prob`, `fog_prob`, `dust_prob`, `squall_prob`
- `humidity_mean`, `cloud_cover_bias`, `cloud_base_m`
- `wind_mean_ms`, `wind_sigma_ms`, `prevailing_dir`
- `haze_mean`, `aerosol_tint` (derived from biome: dust ochre, salt, pollen, smoke)
- `snow_line_m` (optional override)

A biome table in `Core` provides per-biome base values; latitude/season adjust temperature and daylight; elevation applies a ~6.5 °C/km lapse and lowers the snow line.

### 4.3 `Weather_State`

Extend `Day_Weather` (or replace it with `Weather_State` and keep a `Day_Weather` alias if useful) with physical and driver fields:

- Drivers: `overcast`, `humidity`, `visibility`, `haze`, `ground_fog`, `froxel_fog`, `storm_intensity`, `dust_intensity`, `squall_intensity`, `cloud_base_m`, `instability`.
- Temperature: `ambient_temp_c`, `wind_temp_c`, `wind_chill_c`, `dew_point_c`, `diurnal_phase`.
- Precipitation: `precip_type` (`None`, `Rain`, `Snow`, `Sleet`, `Hail`, `Dust`, `Sand`), `precip_intensity` 0..1, `precip_accum_rate`, `rain_intensity`, `snow_intensity`, `snow_cover_equilibrium`, `wetness_rate`.
- Wind: `wind_dir`, `wind_speed_ms`, `gust_strength`, `turbulence`.
- Optical multipliers already handled by day weather (rayleigh/mie/ozone/sun/fog scales) stay, now derived from climate-conditioned values.
- `weather_time` / `day_phase` for sub-day variation.

Keep the existing scale/offset fields (`fog_density_scale`, `fog_density_add`, `fog_sun_scatter_scale`, `fog_anisotropy_add`, `height_fog_blend_scale`, `cloud_*`) so the shaders can continue to consume the same vocabulary.

### 4.4 Determinism contract

- All sampling uses the existing strength-reduced 64-bit hash (`weather_hash64`) and named streams; no `rand`.
- Same `(climate, world_seed, day_seed, time, world_pos)` => identical output across CPU/GPU/editor/runtime.
- Stream ids are enumerated in one place in `Core` so adding a stream never changes existing outputs.
- Sub-day noise is a pure function of time and position; no accumulated state. Lightning uses time-sliced hashing.

### 4.5 Phase 1 implementation notes

What landed in `Core` (and the exact contract Phase 2 consumes):

- `Core/sdk_renderer.odin`: `Climate_Biome` (12), `Climate_Season` (4), `Climate_Settings`, `climate_settings_default`, and the 48-byte `climate_settings_encode/decode` record (`CLIMATE_SETTINGS_SERIALIZED_SIZE :: 48`). Unknown enum values decode to Temperate/Summer.
- `Core/atmosphere.odin`: `Precip_Type` (`None`, `Rain`, `Snow`, `Sleet`, `Dust`); `Day_Weather` gained `ambient_temp_c`, `wind_temp_c`, `wind_chill_c`, `snow_line_m`, `storm_intensity`, `precip_type`, `precip_intensity`; `Climate_Normals`; `climate_normals`; `weather_wind_chill_c`; `weather_day_sample`. `atmosphere_day_weather` is now `weather_day_sample(settings, climate_settings_default())`.
- Default climate: Temperate, Summer, 45 degrees north, sea level, `weather_enabled = true`. The Temperate profile uses neutral roll means (0.5) for cloud, humidity, fog, haze and wind, so streams 1..9 reproduce the original uniform distribution exactly and existing maps/readouts do not shift.
- New streams: 10 precip occurrence, 11 precip intensity, 12 storm, 13 dust occurrence, 14 dust intensity, 15..17 temperature z (three-uniform normal approximation), 18 wind-front air-mass swing. Cloud layers keep streams 20 + i*8.
- Snow safety: the day temperature is drawn first; precipitation phase is decided from it (Rain >= 1.5 C, Snow <= -1.0 C, Sleet in between), so a hot desert cannot roll snow. Dust requires an arid biome `dust_prob` and a windy day. `snow_line_m` is derived as `elevation + temp_mean / 0.0065` (or the authored override) and is the altitude where the mean temperature reaches freezing.
- `tests_climate.odin` covers determinism, the hot-desert/tropical/boreal envelopes, latitude/season/elevation shifts, neutral seed/disabled weather and the serialization round trip.
- `Core/sdk_mapdb.odin` + `BF_MapDB`: `climate_settings` / `set_climate_settings` on the MapDB vtable, `engine_mapdb_climate_settings` / `engine_mapdb_set_climate_settings`, document fields `climate`/`has_climate`, `.bmap` section `BMAP_SECTION_CLIMATE :: u32(22)`, reset and round-trip coverage.
- `BF_Editor_Level`: `.blevel` section `LEVEL_FILE_SECTION_CLIMATE :: u32(35)`; `LEVEL_DOC` climate fields; `Persistence.odin::level_climate_sync_on_load`; new `Climate_UI.odin` with the `Climate_Weather` section (biome/season combos, season phase, latitude, elevation, overrides, snow line, world seed, enable check, reset, normals + today's sample readouts). The editor preview calls `weather_day_sample(LEVEL.live_atmosphere, LEVEL.live_climate)`.
- Deliberately not wired to the renderer yet: `Climate_Settings` is not pushed into `BF_GPU` and `renderer_weather_sync` still derives the runtime day from the default climate. That plumbing (`Renderer_Service_ABI.climate_settings`, `renderer_service_set_climate_settings`, MapDB `apply_climate_for_document`) belongs to Phase 2 so the runtime starts using the authored climate.
- Because the plan is not a compatibility constraint: `snow_line_m` is absolute elevation, so raising map elevation leaves the isotherm altitude unchanged while lowering the map temperature; the editor exposes it as an override.

---

## 5. Climate model details

- **Biome table** (CPU data, mirrored only for constants that cross to GPU): base temperature range, precipitation probability, humidity, wind, dust/storm propensity, typical cloud base, aerosol tint, snow-line offset.
- **Season**: `Spring/Summer/Autumn/Winter` + `season_phase` shifts temperature mean, precip probability, storm probability, foliage season (we can drive `BF_Foliage` season from map season later if desired), and solar declination.
- **Latitude and season drive the sun arc**: replace `atmosphere_sun_direction`'s fixed tilted arc with proper solar geometry (declination from season/day, hour angle from `time_of_day`, elevation from latitude). This changes day length, sun elevation and lighting colour per map — intentionally, since the old arc is part of why seasons cannot be felt. `sun_azimuth` remains a diurnal offset.
- **Elevation**: lapse rate on temperature; moves the snow line; affects cloud base relative to terrain.
- **Precipitation phase**: compute cloud-base and surface temperature; rain when surface/cloud-base > ~1.5 °C, snow when < ~−1 °C, sleet in between; dust/sand only when the climate is arid, humidity low, wind high, and temperature above freezing.
- **Sampling**: for each field, sample from its climate distribution with the day seed, then apply hard constraints (e.g. desert summer: `snow_prob = 0`; biome-independent clamp `precip_type = snow ⇒ precip_intensity = 0` unless temperature threshold). This is what guarantees "no snow in Saudi Arabia".
- **Cloud base**: from humidity + climate; feeds cloud layer altitude adjustments, fog height, and precipitation phase.
- **Storms**: storm probability from climate instability (season + biome + humidity); storm intensity drives wind gust ramp, heavy precip, lightning rate, overcast forcing.

---

## 6. Sub-day dynamics

Add a pure function `weather_state_at(weather, world_pos, time)` (CPU) and a matching shader helper for GPU consumers:

- **Fronts / gust envelope**: multioctave value noise sampled at `(time * front_speed, world_pos · wind_dir)` advected along the mean wind, shaping wind speed, gust amplitude, precipitation intensity and visibility. Slow (minutes) plus a faster gust layer.
- **Storm cells**: spatial cells (e.g. 512 m) with hashed offsets; inside a cell the storm/precip intensity is boosted above the day average. Cells drift with the wind, so squalls can pass over the player.
- **Lightning**: time-sliced hash (e.g. 1/8 s slices) gated by `storm_intensity` and cell mask; outputs a strike flag/intensity and a seed for bolt direction/brightness. A short exponential decay gives the flash; audio/scripts can consume the same schedule.
- **Precipitation intensity**: base day intensity × front modulation × cell mask; keeps total intensity bounded and deterministic.

`weather_time` should be the deterministic simulation clock (reuse `terrain_time`, 60 Hz) so precipitation, gusts and lightning agree across systems.

---

## 7. Sky and overcast

In `Atmosphere.glsl` and `Sky.frag`:

1. Add `overcast` to `Bf_Atmosphere` (derived driver, not just cloud coverage). At `overcast → 1`:
   - Blend the sky-view LUT result toward an analytic overcast dome: dark-ish grey base toward zenith, brighter toward horizon, slight blackbody-ish warm/cool tint from sun elevation, neutral vs the blue LUT.
   - Remove the blue horizon band: suppress the cloud layer's `horizon` fade and `t = (altitude - eye.y)/dir.y` gap for the low deck in solid overcast; make the low layer a continuous ceiling with a base slab.
   - Eliminate sun disc and tighten/attenuate the aureole.
2. Fix sun/sky attenuation range: `atmosphere_cloud_attenuation` currently caps at `1 − 0.65·overcast`. Extend to reach down to ~0.05–0.25 direct light at full overcast, and **boost** diffuse sky ambient as overcast rises so the ground stays lit by a grey dome instead of going dark. Apply in both `atmosphere.odin` and the GLSL mirror.
3. Cloud-deck lighting:
   - Add base darkening from optical depth in the sun direction vs view direction (thicker base = darker ceiling).
   - Add a diffuse dome term for solid overcast (multiple-scattering approximation) so it reads as a bright flat ceiling.
   - Cirrus (`kind == 2`) should not contribute to overcast opacity the same way; weight layers correctly.
4. Couple overcast into fog: higher froxel density, lower visibility, desaturated/greyer fog colour, slightly flatter anisotropy, higher `fog_sun_scatter_scale`.
5. Feed `overcast` to the thermal pass (attenuate solar loading) and to ambient sky irradiance (`SkyIrradiance.comp` / SH probe) so terrain/props pick up a flat overcast ambient.
6. Verify auto-exposure (`ExposureHistogram.comp` / `ExposureAdapt.comp`) handles a fully overcast noon without crushing the ground.

---

## 8. Volumetric light, god rays and Tyndall

### 8.1 Canopy / terrain shafts

- Keep the froxel path (`Froxel.comp::froxel_shadow`) as the primary shaft source.
- Add **temporal reprojection** to `FroxelFilter` (previous-frame froxel grid, depth/velocity reprojection, neighbourhood clamp) so more slices/taps are affordable and the grid stops banding. This unlocks denser grids and cheaper multi-tap cloud marching.
- Make the shaft shadow term sharper than the PCF used for self-shadowing (tighter tap radius or re-use a dedicated tight sample).
- Add an **aerosol shaft medium**, scaled by `weather.haze` and forward phase, so shafts appear in hazy sun without globally raising fog density. Mirror the term in `Composite.frag::bf_height_fog` for the low-tier/analytic path.
- Replace the single HG lobe with a **two-lobe phase** in `Froxel.comp` and `Composite.frag` (broad low-g + strong forward g): separate the forward halo/shaft from overall in-scatter brightness. Use the same formulation in the cloud edge forward scatter below.

### 8.2 Cloud-gap / crepuscular rays

- Extend `CloudShadow.comp` to **composite transmittance across all cloud layers** instead of picking the dominant layer, so real multi-deck gaps are represented. Consider a dual-window bake (near ~2 km at 256² + far ~8 km at 512²) because 15.6 m texels at 8 km cannot resolve gap detail. `Froxel.comp` already samples `bf_cloud_shadow_visibility`, so better gaps + temporal froxel produce actual shafts without a second raymarch.
- Add a **half-res screen-space god-ray pass** (depth-aware radial blur toward the sun) as the cheap/complementary path and for the sky pass where no froxel medium exists:
  - Needs a per-pixel sun-visibility mask: write cloud transmittance (already an `out float transmittance` from `bf_atmo_clouds`) plus sun-disc/sky mask into a small target (or the unused alpha of the sky/HDR target), then blur along the screen vector to the sun from that mask.
  - Gate by depth: sky pixels full strength, geometry fades by distance; mask hidden when the sun is off-screen or below the horizon.
  - Tunable intensity/anisotropy; disabled on low tier.
- Let the screen-space pass modulate the analytic aureole in `Sky.frag` (it already multiplies by per-pixel `cloudTrans`; add the streak blur where the sun is near the screen edge).

### 8.3 Tyndall / forward scatter through clouds

- In `bf_cloud_layer` add a view-dependent **edge forward-scatter / silver-lining term**: HG lobe between view direction and sun, strongest at thin edges (low `edge`, low optical depth) and for cirrus ice; brightens cloud rims facing the sun and gives the "sun behind cloud" glow. Combine with the multi-layer transmittance so gap light is consistent.
- Spectral extinction for aerosols: add an `aerosol` term to `atmo_extinction` / the sky LUT and to fog in-scatter. Dust gets stronger blue extinction (yellow-orange sun, brown horizon), snow/haze stay neutral-to-blue. Drive the tint from `Weather_State.aerosol_tint` and `dust_intensity` instead of a fixed RGB.
- Optional stretch (not required for this plan): coarse half-res volumetric cloud raymarch (2–4 steps through the layer slab) for the sky/froxel light path. Ship edge forward scatter + shafts first; evaluate after.

---

## 9. Wind system unification

Create `Includes/Common/Wind.glsl` + CPU `Core.weather_wind_at` providing:

- **Mean**: `Wind_Field` grid sample (keep 64×64 × 128 m) + macro dir/speed.
- **Gust/turbulence**: move the temporal gust from `FoliageWind.glsl` into the shared function (multi-octave value noise in time, spatial phase from position), add a slow advecting gust-front envelope for squalls. `FoliageWind` calls the shared function and keeps its per-plant phase/behaviour.
- **Vertical component + ground shear** for particle advection and drift.
- **Fallback**: one consistent path when the wind field is unavailable.

Update all consumers to the shared function:

- `FoliageWind.glsl` (behaviour preserved),
- `Atmosphere.glsl` cloud advection (replace uniform `wind * time` with gust-modulated advection),
- precipitation particles,
- `Froxel.comp` ground drift noise,
- CPU rigs/chunk wind (already via `wind_field`).

Keep the 128 m grid for spatial variation; fine-scale time variation is shader-side.

---

## 10. Temperature and thermal optics

### 10.1 Model

- `ambient_temp_c`: climate mean + day sample + diurnal cycle (elevation lapse applied).
- `wind_temp_c`: temperature of the advected air mass — `mix(ambient_temp_c, front_air_temp_c, wind_factor)`, where `front_air_temp_c` is a seeded anomaly that can be warmer (foehn/chinook) or colder (arctic outbreak), linked to wind direction, season and climate.
- `wind_chill_c` / `feels_like_c`: function of ambient, wind temperature, wind speed, humidity.
- Expose all values in `Weather_State` and upload to the GPU.

### 10.2 Thermal pass coupling

`Thermal.frag` and `TerrainThermal.frag` read the frame context, so appending weather fields makes them available without changing the optics ABI.

Surface temperature model (normalised 0..1 domain):

- ambient baseline from `ambient_temp_c` mapped with a shared `temperature_c_to_norm` (Core + GLSL constants),
- existing solar loading attenuated by overcast/cloud and snow albedo (`snow_cover`),
- convective pull toward `wind_temp_c` scaled by wind speed and surface exposure (windward/up-facing feel wind chill more; sheltered/leeward less),
- evaporative cooling when `wetness` is high,
- snow cover cools upward-facing surfaces,
- keep material Temperature channel as the local override.

Calibration: pick the neutral climate mapping so the default map reads similarly to today (existing material calibration around 0.26 baseline); not a hard compatibility requirement, but sensible for existing materials.

---

## 11. Precipitation system

Authored `particle_emitter` entities are not usable (fixed position, low default counts). Use a dedicated camera-following system:

- **Representation**: stateless instanced quads generated around the camera in a wrapping volume (e.g. ~24×16×24 m for rain, ~32×20×32 m for snow). Position = hash(instance, weather seed, time) advected by wind + terminal velocity + turbulence, wrapped modulo the box relative to the camera so density stays constant in view. Either a compute seed pass reusing the particle pipeline or a vertex-shader-only procedural path; no persistent buffers, deterministic.
- **Rain**: velocity-stretched billboards (streak length ∝ fall speed × shutter), alpha/additive bucket, depth-aware soft fade against the depth texture. Heavy rain adds a **screen-space streak post pass** (short anisotropic streaks along camera-relative velocity) and optional splashes.
- **Snow**: soft round sprites, turbulence, lower terminal velocity, opacity/scale by temperature (dry vs wet flakes), wind drift; gentle elongation/smear near the camera in strong wind for squalls.
- **Sleet/hail**: same system with mixed parameters.
- **Driver**: `precip_type`, `precip_intensity` (0..1), `precip_accum_rate` from `Weather_State`; intensity is modulated by the sub-day front/cell mask so light–heavy variation and passing squalls happen naturally.
- **Splashes/ripples**: optional cheap depth-based splash quads or screen-space ripple; treat as follow-up after core rain/snow.

---

## 12. Wetness and snow cover

Add global scalars to the frame context:

- `wetness` 0..1: rises with rain at a rate from `precip_intensity`, dries with a fixed time constant and higher temps/sun.
- `snow_cover` 0..1: rises with snow accumulation, melts with sun/temperature; directional from `snow_cover_equilibrium`.
- `dust_cover` (optional) for sandstorms leaving dust.

Consume in `Traditional.frag`, `Common/TerrainLighting.glsl`, foliage/materials (darken albedo, lower roughness, add specular sheen; snow capitalises upward-facing surfaces), and the thermal pass. These are CPU-side (or trivial shader-side from weather params) and make precipitation affect the world, not just the screen.

---

## 13. Ground drifting snow, fog, rain mist, and sand (froxel)

Add a second density term in `Froxel.comp` per cell:

- `drift_density = drift_scale * weather_drift_intensity * exp(-drift_falloff * max(worldPos.y - drift_base, 0)) * noise(worldPos.xz * freq − wind * time * drift_speed, gust)`.
- Variants:
  - **Blowing snow**: height cap ~0.3–3 m, white-blue colour, low anisotropy, gated by snow cover + wind above a threshold.
  - **Sandstorm**: height cap ~10–30 m, ochre colour, strong spectral extinction, gated by arid climate + wind + dryness.
  - **Squall wall**: moving fog-volume-like slab aligned with the wind front (can be a weather-driven additive froxel term or a script/editor-placed `fog_volume` driven by wind).
- Ground reference: sample the terrain height buffer if it is reachable in the froxel descriptor set (`TerrainThermal` uses it; if BF_GPU exposes it as a buffer reference, use it), otherwise `fog_base_height` / climate `elevation_m`. Document the fallback.
- Mirror in `Composite.frag::bf_height_fog` for low-tier / analytic fallback.
- Couple dust/snow medium into the sky and fog colour: push `haze`/`mie` and tint in-scatter during dust events; raise fog density/colour during heavy snow.
- Existing authored `fog_volume` AABB path (≤64 volumes) remains; optionally add per-volume anisotropy and a wind-advected noise flag so placed volumes can join the same system.

---

## 14. Storms and lightning

- `storm_intensity` derived from climate instability + humidity + seeded roll; a storm raises overcast to near 1, wind gust amplitude, precipitation intensity (heavy), fog density, and lowers visibility.
- Sub-day fronts/storm cells (section 6) move with the wind.
- **Lightning**: deterministic time-sliced hash gated by storm intensity and cell mask; outputs a strike flag/intensity + seed. Shader path: brief sky/ambient flash and a very short sun-radiance spike (keep it subtle so auto-exposure doesn't pump). CPU: expose `lightning_intensity` and a strike schedule in `Weather_State` for audio and scripts.
- Thunder audio is out of scope here; the schedule contract is enough.

---

## 15. GPU contract

Append weather fields at the end of `Gpu_Frame_Global_Context` (`Modules/BF_GPU/Gpu_Types.odin`, currently 1880 B) after the wind-field block, update the `#assert(size_of ...)` and offset asserts, and mirror exactly in `Includes/Common/FrameGlobalContext.glsl`.

Suggested fields (names TBD; derive colours from existing fog/atmosphere fields where possible to keep it compact):

- `weather_time` f32
- `weather_ambient_temp_c` f32, `weather_wind_temp_c` f32, `weather_wind_chill_c` f32
- `weather_wetness` f32, `weather_snow_cover` f32
- `weather_precip_type` u32, `weather_precip_intensity` f32
- `weather_drift_intensity` f32, `weather_drift_base` f32, `weather_drift_height` f32, `weather_drift_falloff` f32
- `weather_storm` f32, `weather_lightning` f32, `weather_lightning_seed` u32
- `weather_flags` u32: precip active, dust active, overcast, storm, squall, low-tier variants
- `weather_cloud_base` f32, `weather_visibility` f32 (if not already covered by `sky_visibility`)

Extend `Bf_Atmosphere` in `Atmosphere.glsl` with `overcast` and any aerosol/dust driver the sky needs; keep the CPU mirror in `atmosphere.odin`/`weather.odin`.

Other GPU work:

- `FroxelFilter` temporal reprojection state/buffers in `Post_Chain.odin` (grid history, camera matrices).
- Screen-space god-ray pass and rain-streak pass wiring in the post chain (`Post_Chain.odin`, `Render_Passes.odin`), with a low-tier switch.
- Precip instanced draw + descriptor set/vertex layout in `Render_Passes.odin` / `Vk_Traditional.odin`.

---

## 16. Serialization and MapDB

- Add a new fixed-size per-map section for `Climate_Settings`: `.blevel` `LEVEL_FILE_SECTION_CLIMATE :: u32(35)` in `BF_Editor_Level/File.odin` and `.bmap` `BMAP_SECTION_CLIMATE :: u32(22)` in `BF_MapDB/Types.odin` + `BMAP.odin`, with explicit encode/decode helpers next to `atmosphere_settings_*` in `Core/sdk_renderer.odin` and size constants (`CLIMATE_SETTINGS_SERIALIZED_SIZE :: 48`).
- `LEVEL_DOC_VALUE` add `climate` + `has_climate`; handle reset, load, encode/decode, `Persistence.odin` sync-on-load mirroring the atmosphere reconcilers.
- MapDB: add `engine_mapdb_climate_settings` / `engine_mapdb_set_climate_settings` (mirror atmosphere) and include in the mapdoc round-trip tests.
- Because compatibility is not a constraint, the Atmosphere record may also be extended in place if it simplifies the data model (e.g. move overcast/weather drivers), but keeping climate as its own section keeps the editor and serialization work clean.

---

## 17. Editor UI

New `LEVEL_SECTION.Climate_Weather` after `.Atmosphere` (implemented in `BF_Editor_Level/Climate_UI.odin`, with the enum/title/tip/build-panel/step hooks in `UI.odin`).

Controls:

- Biome combo, Season combo + season phase, Latitude slider (−90..90), Elevation (m).
- Overrides: temperature offset, precipitation bias, humidity bias, wind bias, dust bias, snow line, weather enabled.
- World seed field (day seed stays in Atmosphere; or move the seed fields together into Climate & Weather).
- Readout panel extending the current `weather := Core.atmosphere_day_weather(...)` readout: climate normals + today's sample — ambient temp °C, wind temp °C, wind-chill °C, precip type/intensity, cloud base, storm/dust/squall probability, overcast, visibility, wind m/s.
- Preview controls (landed in Phase 10): a weather-time scrub (sub-day, to preview fronts/storms) and a "next day" button that advances the day selector; debug override fields to force conditions (e.g. force rain/snow/dust) and surface cover for visual iteration.

Editor persistence follows the same pattern as the atmosphere block (`level_push_climate`, `level_sync_climate`, `level_climate_reset_pressed`).

---

## 18. Performance and low tier

- Foliage wind and wind field remain cheap; shared gust function adds a few noise octaves per vertex — measure on the foliage and shadow passes.
- Froxel temporal reprojection adds one history buffer copy and reprojection math; keep fallback to spatial-only when history is invalid (resolution change, camera cut).
- God rays: half-res blur, low tier off. Heavy-rain streak post: low tier off. Precip: reduce instance counts by intensity tier.
- Drift medium: add a cheap 2D/3D noise (no fbm per cell beyond a couple of octaves) and skip when intensity is 0.
- Keep all new weather terms able to early-out when their flags are zero so neutral/clear days cost nothing.

---

## 19. Implementation phases

1. **Data model and editor plumbing** (landed)
   - `Climate_Settings`, biome table, `climate_normals`, climate-conditioned `weather_day_sample`, extended `Day_Weather`/`Weather_State`; serialization section (`LEVEL_FILE_SECTION_CLIMATE :: 35`, `BMAP_SECTION_CLIMATE :: 22`); MapDB getters/setters; editor Climate & Weather section + readouts (`BF_Editor_Level/Climate_UI.odin`).
   - Deliverable met: editor shows derived climate and previewed weather; the renderer still derives its day from the default climate until Phase 2 pushes `Climate_Settings` through `Renderer_Service_ABI` + `mapdb_apply_climate_for_document` and switches `renderer_weather_sync` to `weather_day_sample(atmo, climate)`.
   - Tests: `Core/tests_climate.odin`, `BF_MapDB/tests_terrain_bmap.odin` round-trip, `BF_Editor_Level/tests_file.odin` round-trip.

2. **Solar geometry + wind/temperature** (landed)
   - Latitude/season sun arc; shared wind function (gust moved out of foliage); push `Climate_Settings` into the renderer service and MapDB apply path, switch `renderer_weather_sync` to `weather_day_sample`; upload `ambient_temp_c`/`wind_temp_c`/`wind_chill_c` (and precipitation/storm drivers) into the frame context; thermal pass coupling.
   - Deliverable: seasons/latitude visibly change light; thermal view responds to air and wind temperature. Landed details in section 23.

3. **Overcast + Tyndall** (landed)
   - Overcast dome, sun/ambient attenuation ranges, cloud base darkening, overcast coupling to fog/thermal/irradiance; two-lobe phase; spectral aerosol extinction; cloud edge forward scatter.
   - Deliverable: full overcast reads correctly; hazy/dusty days tint and glow; sun behind cloud edges glows. Landed details in section 24.

4. **Precipitation + wetness** (landed)
   - Camera-wrapped instanced rain/snow/sleet; heavy-rain screen streak; wetness/snow cover globals and material response; splashes optional.
   - Deliverable: rain/snow of varying intensity driven by `Weather_State`, surfaces respond. Landed details in section 25.

5. **Froxel drift, sand/snow storms, squalls** (landed)
   - Weather drift medium in `Froxel.comp` + analytic mirror; terrain height sampling; dust tint in sky/fog; storm coupling.
   - Deliverable: ground-hugging blowing snow and sandstorms, visibility drop, moving squall walls. Landed details in section 26.

6. **God rays + storms** (landed)
   - Froxel temporal reprojection; multi-layer cloud-shadow bake (+ dual-window); screen-space god-ray pass; storm/lightning schedule and flash.
   - Deliverable: canopy shafts and crepuscular rays; lightning during storms. Landed details in section 27.

7. **Weather follow-ups and low-tier parity** (landed)
   - Cloud-base temperature phase, surface dust residual accumulator and material/thermal response, precipitation ground-plane contact, and 3-segment analytic drift/squall integration when the froxel grid is off.
   - Deliverable: cold cloud bases produce sleet instead of rain; sandstorms leave a visible dust coat; precipitation stops at the ground; low-tier drift reads closer to the froxel path. Landed details in section 28.

8. **Weather follow-up polish** (landed)
   - Precipitation ground splashes, wind/curl-advected froxel reprojection, seeded lightning bolt geometry and cloud-gap modulation of the analytic sky aureole.
   - Deliverable: rain leaves brief ground ripples, drifting fog history follows the wind instead of smearing, strikes read as jagged bolts, and the visible sun halo breaks into gap shafts. Landed details in section 29.

9. **Terrain-height drift, smoothed analytic fog and live tuning/smoke** (landed)
   - Per-cell GPU terrain-height sampling for drift/squall/precipitation ground contact; temporally smoothed analytic height-fog pass; env tuning/smoke knobs with consistent derived optics; ochre sandstorm and gusty intermittent blowing dust/snow/rain-spray visuals.
   - Deliverable: drift hugs per-cell terrain instead of one frame ground plane; height fog on the analytic/low-tier path is temporally reprojected; live env knobs reproduce clear/overcast/rain/snow/sandstorm/squall days; dust reads as ochre gusty sand rather than white fog. Landed details in section 30.

10. **Editor weather preview and live overrides** (landed)
    - Shared transient preview/override model (`Weather_Overrides`/`Weather_Preview_Settings`), renderer service push, forced day/cover, clock scrub, Climate & Weather preview controls and next-day action.
    - Deliverable: the editor can force rain/snow/dust/cover and scrub fronts/storms on the live viewport without editing the map, and next-day advances the authored day seed. Landed details in section 32.

11. **Weather runtime access, tiled ground height and climate-season foliage** (landed)
    - `Weather_Runtime_State` + `weather_local_state_at` runtime snapshot through `Renderer_Service_ABI.weather_state`; tiled terrain weather height windows in `BF_GPU/Terrain_Height_Field.odin`; opt-in `BF_Foliage` species season following the active map climate.
    - Deliverable: audio/gameplay/scripts can read current weather and the deterministic lightning/local schedule, tiled maps feed per-cell ground heights to drift/precipitation/puddles, and foliage previews/bakes can follow the map climate season. Landed details in section 33.

12. **Weather-driven placed volumes, thunder schedule and mirror guard** (landed)
    - `fog_volume` gains per-volume `anisotropy` and `wind_noise` fields packed into `FogVolume.params`; `Froxel.comp` and the analytic `HeightFog.glsl` path weight per-volume anisotropy into the phase and advect noise with the shared weather wind/time.
    - Deterministic forward lightning schedule (`weather_lightning_next_strike` / `weather_runtime_next_lightning`) and speed-of-sound thunder delay (`weather_thunder_delay_s` / `weather_lightning_thunder_delay`) complete the audio/scripts contract.
    - Automated GLSL mirror guard (`BF_GPU/tests_frame_context.odin`) parses `FrameGlobalContext.glsl` and checks field count, order, names and std430 offsets against `Gpu_Frame_Global_Context`.
    - Deliverable: map-makers can make placed fog volumes billow with the wind and tune their scattering; audio/scripts can schedule thunder ahead of a strike; the frame GPU contract can no longer drift silently. Landed details in section 34.

13. **Remaining climate, wind and precipitation gaps** (landed)
    - Cloud base from day humidity drives cloud-deck altitude offsets and fog height; shared wind gains vertical turbulence and ground shear; precipitation uses the shared gusted wind; hail joins the precipitation types with storm/cloud-base gating and rendering.
    - Follow-up fixes: rain-spray mist peaks are rarer, puddles stay off slopes, and height fog no longer blows up below a raised base at map-edge valleys.
    - Deliverable: cloud-base weather reads through clouds and fog, wind feeds precipitation consistently, strong cold-aloft storms produce hail, and the reported fog/puddle/rain-mist artefacts are fixed. Landed details in section 35.

Dependencies: 1-13 done. Step 5 built on the shared wind, precipitation draw and cover state landed in phase 4; step 6 built on the shared weather contract, cloud deck and froxel grid from phases 2-5; step 7 closes follow-ups from phases 2, 4 and 5; step 8 closes shader follow-ups from phases 4, 5, 6 and 7; step 9 closes the terrain-height, analytic-fog-smoothing and live-tuning follow-ups deferred by phases 5-8; step 10 builds on the day/optics contract and renderer service plumbing from phases 1-9; step 11 closes the deferred tiled-height and climate-season follow-ups and exposes the runtime weather contract; step 12 closes the remaining section 13 placed-volume and section 14 thunder-contract follow-ups and adds the section 20 GLSL mirror guard; step 13 closes the remaining section 5 cloud-base, section 8.1 shaft, section 9 vertical-wind and section 11 hail items plus the reported fog/puddle/rain-mist fixes.

---

## 20. Testing

Pure CPU tests (no device) in `Core` / `BF_Editor_Level`:

- Determinism: same `(climate, world_seed, day_seed, time, pos)` produces identical `Weather_State` and sub-day samples.
- Climate envelopes: hot desert never yields `precip_type = Snow` across a large seed sweep; boreal winter yields snow with high probability; tropical yields high precip and no snow; dust only in arid + high wind; storm probability rises with humidity/instability.
- Season/latitude/elevation monotonicity: temperature mean decreases with latitude and elevation; snow line moves with temperature; day length follows the solar arc.
- Wind/temperature: `wind_temp_c` can be above or below ambient depending on seeded front; `wind_chill_c` decreases with wind speed.
- Serialization round-trip for the climate section and the extended atmosphere; editor sync-on-load mirrors.
- GPU contract: keep the `#assert` offsets/size tests passing; add an assert that the GLSL mirror's field count/order matches the Odin struct (existing pattern in `Gpu_Types.odin`).

Visual/validation:

- Editor preview: scrub weather time, cycle biomes/seasons/latitudes, verify readouts match what the sky/fog/thermal show.
- Low-tier path: toggle low tier and verify froxel drift mirror, analytic fog, no god-ray/streak passes, reduced precip still look coherent.
- Smoke maps: clear day, overcast day, rain, heavy snow, desert sandstorm, winter night with snow.

---

## 21. Open questions / decisions

- Should climate be per-map (as planned) or also project-level defaults? Current pattern is per-map; per-map fits "a map is a place". Per map
- Do we expose `season` also to `BF_Foliage` species season automatically, or keep them independent? (Nice-to-have consistency.) Yes, expose. (Resolved opt-in in Phase 11 via `season_follow_climate`.)
- Exact thermal normalisation range (e.g. −40 °C..+55 °C → 0..1) and whether the material Temperature channel remains in the same normalised domain or moves to physical units. i dont know
- Whether volumetric cloud raymarch (section 8.3 stretch) is in scope after the first pass ships.
- Whether precipitation should be entirely stateless vertex-shader geometry or reuse the particle compute pipeline (buffer budget). Stateless is simpler and deterministic; compute reuses existing infra. Stateless
- Ground reference for drift: terrain height buffer availability in the froxel descriptor set vs `fog_base_height`. 

## 22. Phase 1 open follow-ups (resolved)

These were closed by Phase 2; the landed contract is in section 23.

- Phase 2 must add `climate_settings` / `set_climate_settings` to `Renderer_Service_ABI`, implement them in `BF_GPU/Renderer_Service.odin`, store `Module_State.climate`, add `mapdb_apply_climate_for_document` and call it from the MapDB load/new/release paths, then switch `renderer_weather_sync` to `weather_day_sample(atmo, s.climate)`.
- The editor currently previews the climate-conditioned day in the Climate & Weather readouts while the runtime still uses the default climate until that plumbing lands. The editor section write path already stores the climate through `engine_mapdb_set_climate_settings`.
- `Climate_Normals` intentionally carries only the fields the Phase 1 sampler uses; cloud base, aerosol tint, `snow_cover_equilibrium`, `wetness_rate` and precipitation accumulation stay for later phases.
- The default Temperate profile is the neutral reference: changing its roll means changes the legacy weather distribution. Tune new biomes instead of shifting Temperate neutral values.
- `snow_line_m` is derived from the mean temperature isotherm; if future phases use a colder cloud-base phase for snow, keep the ground-phase threshold consistent with the derived line.

## 23. Phase 2 implementation notes

- `Core/atmosphere.odin`: `atmosphere_sun_direction(settings, climate)` now uses solar geometry: declination from the season axis (`season`, `season_phase`), hour angle from `time_of_day` with 12:00 as solar noon, elevation from `latitude_deg`, and `sun_azimuth` as an azimuth rotation around +Y. `atmosphere_resolve_sun` takes the climate so the procedural key light follows the arc; HDRI/Hybrid keep the baked environment sun. `weather_wind_at` is the CPU mirror of the shared stateless gust train on the 128 m cell mean wind. `WEATHER_THERMAL_MIN_C`/`WEATHER_THERMAL_MAX_C` (-40..+55 C), `weather_temperature_c_to_norm` and `WEATHER_FLAG_*` are the shared thermal/GPU constants.
- Shared wind: `Modules/BF_GPU/Shaders/Includes/Common/Wind.glsl` owns `bf_wind_field_sample`, `bf_wind_gust`, `bf_wind_sample_at` and `bf_wind_advect`. `FoliageWind.glsl` keeps its per-plant phase/pivot/branch behaviour but calls `bf_wind_gust`; cloud advection in `Atmosphere.glsl` (sky layers and cloud-shadow bake) uses `bf_wind_advect` so clouds gust in step. `Wind_Field.odin` still bakes the 12-hour mean grid. Vertical wind/ground shear and particle/froxel consumers stay in phases 4/5.
- Renderer plumbing: `Renderer_Service_ABI.climate_settings` / `set_climate_settings` (appended after the volumetric fog entries), `engine_renderer_climate_settings` / `engine_renderer_set_climate_settings`, `Module_State.climate` initialised to the default climate, and `renderer_weather_sync` now samples `weather_day_sample(atmo, s.climate)`. `BF_MapDB` adds `mapdb_apply_climate_for_document` and calls it on load/new/release/travel and from `mapdb_set_climate_settings`, so editor slider edits update the runtime sun and weather live. The Atmosphere panel's weather readout uses the live climate.
- GPU contract: appended `weather_time`, `weather_ambient_temp_c`, `weather_wind_temp_c`, `weather_wind_chill_c`, `weather_overcast`, `weather_precip_intensity`, `weather_storm`, `weather_precip_type`, `weather_flags` and pad after the wind-field block (`Gpu_Frame_Global_Context` 1880 -> 1920 bytes, asserts updated) and mirrored them in `FrameGlobalContext.glsl`. `render_upload_frame_step` fills `weather_time` from the 60 Hz `terrain_time` clock and the current day sample.
- Thermal coupling: `Common/Weather.glsl` provides `bf_weather_temp_norm` and `bf_weather_thermal_surface` (ambient baseline, convective pull toward the advected air mass and wind chill scaled by wind speed and surface exposure, direct solar attenuated by overcast). `Thermal.frag`, the prototype `TerrainThermal.frag` (reading the frame context through the terrain root header) and the generated terrain thermal fragment (when no authored Temperature channel exists) use it; the authored material Temperature channel remains the local override. The non-lighting Shader Graph terrain prologue now includes `Weather.glsl`, which also defines `FrameContextBuffer` for the generated thermal fragment.
- Deliberately deferred: cloud-base temperature for precipitation phase, wetness/snow-cover thermal terms, `weather_cloud_base`/wetness/drift/lightning GPU fields and their consumers, and the low-tier analytic thermal fallback. Thermal domain chosen from the open question: -40 C..+55 C -> 0..1 in both Core and GLSL.
- Tests: `Core/tests_climate.odin` adds solar geometry (season/latitude/day length/equator 12 h/polar day/azimuth rotation), wind air-mass swing and wind chill, thermal domain mapping and `weather_wind_at` gust determinism; `BF_GPU/tests_post.odin` updates the sun-arc assertions for latitude/season. Validated with `odin test` on Core (38), BF_GPU (232), BF_MapDB (58), Shader_Graph (22), BF_Editor_Level (401), and `glslc` compilation of the modified/including shaders.

## 24. Phase 3 implementation notes

- `Core/atmosphere.odin`: `AEROSOL_TINT_NEUTRAL`; biome aerosol tint table (`Climate_Normals.aerosol_tint`, dust ochre through neutral-to-blue haze); `Day_Weather.dust_intensity` and `aerosol_tint` (seed 0 / disabled weather keep both neutral); `atmosphere_cloud_overcast` weights cirrus 0.15 and altocumulus 0.85; `atmosphere_cloud_attenuation` is now `1 - 0.82 * overcast` (0.18 at full overcast); `atmosphere_cloud_diffuse_scale` is `1 + 0.15 * overcast`. `atmosphere_sun_transmittance`, `atmosphere_resolve_sun` and `atmosphere_sky_ambient` take the aerosol tint; dust extinguishes blue most (warm sun) and shifts ambient warm. Dust raises `haze_add`/`mie_scale` and fog scatter; overcast raises fog density/scatter and `froxel_density_scale`.
- GPU contract: appended `weather_dust_intensity` and `weather_aerosol_r/g/b` after `weather_flags` (`Gpu_Frame_Global_Context` 1920 -> 1936 B, asserts updated), mirrored in `FrameGlobalContext.glsl`. `Bf_Atmosphere` gains `overcast`, `aerosolTint` and `dust`; `BF_GPU/Atmosphere.odin` rebakes the LUTs when the tint changes and the SH probe when overcast changes.
- Sky: `bf_atmo_cloud_overcast`, `bf_atmo_overcast`, `bf_atmo_cloud_diffuse_scale`, `bf_atmo_sky_sun_scale`/`bf_atmo_solar_radiance` recover unattenuated sky illumination while direct sun stays attenuated. `Sky.frag` blends the sky-view LUT toward `bf_atmo_overcast_dome_transfer` (procedural and hybrid), hides the sun disc/aureole and tightens the halo; `SkyIrradiance.comp` bakes the dome into the SH probe and `bf_sky_irradiance` scales it by the recovered solar illumination so terrain picks up flat grey ambient. Cloud layers blend toward a flat multiple-scattered ceiling, close macro gaps into a continuous base slab and extend/harden the horizon under overcast (cirrus weighted down); cloud bases darken with optical depth and thin sun-facing edges/cirrus get a view-dependent two-lobe forward-scatter rim.
- Tyndall/fog: `bf_atmo_medium` and CPU `atmo_extinction` apply spectral aerosol extinction/scatter tint; `bf_cloud_layer` uses HG forward scatter for silver linings; `bf_atmo_two_lobe_phase` (CPU mirror `BF_GPU.fog_phase_two_lobe`) replaces the single fog HG lobe in `Froxel.comp` and `Composite.frag`; both fog paths add a haze-scaled aerosol shaft medium (`BF_ATMO_AEROSOL_SHAFT_DENSITY`/`FALLOFF`), desaturate fog colour under overcast (`bf_atmo_overcast_fog_colour`) and tint sun in-scatter by aerosol (`bf_atmo_aerosol_scatter_tint`). The froxel grid now also activates when `sky_haze > 0.01`, and overcast flattens `fog_anisotropy` in the renderer upload.
- Tests/validation: `Core/tests_climate.odin` adds dust/tint tracking, spectral extinction and overcast attenuation/grey ambient tests; `BF_GPU/tests_post.odin` covers `fog_phase_two_lobe` and the new weather bounds. Ran `odin test Engine/src/Core` (41 pass), `odin test Engine/src/Modules/BF_GPU` (232 pass), `odin check` on BF_GPU and BF_Editor_Level, and `glslc --target-env=vulkan1.3` on all modified/including atmosphere, sky, fog and thermal shaders (all compile). Live renderer smoke (overcast noon exposure, dust tint) was not run in this headless session.

## 25. Phase 4 implementation notes

- `Core/atmosphere.odin`: `Day_Weather` gained `rain_intensity`, `snow_intensity`, `precip_accum_rate`, `wetness_rate` and `snow_cover_equilibrium`. Phase-split intensities come from `precip_type` (Sleet splits 50/50); `precip_accum_rate` weights rain 0.65 and snow 0.35; `wetness_rate` is `WEATHER_WETNESS_RISE_RATE * precip_accum_rate`; snow equilibrium settles below freezing via `weather_smoothstep(-1, 3, ambient_temp_c)`. `Weather_Surface_State` + `weather_surface_step(state, weather, dt, sun_factor)` accumulate wetness/snow cover and dry/melt them under warmth and sun (`WEATHER_WETNESS_*` / `WEATHER_SNOW_*` constants); seed 0 and disabled weather leave all new fields zero.
- Renderer: `Module_State.weather_surface` steps once per frame in `render_upload_frame_step` after the key light resolves, resets to dry when the `Day_Weather` sample changes, and uploads `weather_wetness` / `weather_snow_cover` into the frame context. The day sample is still static per frame; sub-day fronts and cell-driven intensity variation remain for phase 5/6.
- GPU contract: appended `weather_wetness` and `weather_snow_cover` after the existing weather pad (`Gpu_Frame_Global_Context` 1936 -> 1952 bytes, asserts updated) and mirrored them in `FrameGlobalContext.glsl`. `Common/Weather.glsl` adds `BF_PRECIP_*` constants and `bf_weather_surface_response` (wet darkening/roughness reduction, upward-facing snow albedo/roughness/metallic blend); `bf_weather_thermal_surface` now adds evaporative/snow cooling, snow albedo, and snow solar reflection attenuation.
- Material response: `Traditional.frag`, `Terrain.frag` (static prototype), and the generated Shader_Graph terrain fragment (`emit.odin`) call `bf_weather_surface_response`; `TerrainLighting.glsl` now includes `Weather.glsl` so generated lighting fragments see it. Thermal G-buffer shaders read the same frame context fields through the existing helper.
- Precipitation: `Passes/Particle/Precip.vert/.frag` is a stateless instanced draw (`gl_InstanceIndex`, 6 vertices per billboard) wrapped in a camera-centred 24x16x24 m (rain) / 32x20x32 m (snow) / 26x18x26 m (sleet) volume. Spawn points hash per instance, advect with the shared `Wind.glsl` field plus terminal fall speed and snow turbulence, and wrap modulo the volume. Rain/sleet use velocity-stretched billboards, snow uses soft round sprites with wind smear; the fragment shader applies a soft depth fade against the post static set's scene depth (binding 3) and premultiplied alpha. `Post_Chain.odin` owns the `BF_GPU.Post.Precipitation` pipeline and records it into HDR after geometry/AO and before bloom; `weather_precip_instance_count` scales 6144 high-tier / 2048 low-tier instances by intensity (snow 2/3 budget; 0 for None/Dust; minimum 32).
- Heavy-rain screen streak: `Composite.frag` adds a display-linear three-layer anisotropic hash streak overlay after exposure when the precip type is Rain, intensity > 0.45, and the sky flags do not report low tier; direction follows the camera-space wind slant and scrolls with `weather_time`.
- Deferred: splashes/ripples, sub-day precipitation fronts/cell mask modulation, dust/sand precipitation rendering (dust stays the phase 5 drift driver), ground-height collision for precip sprites (depth fade hides them behind terrain), and low-tier analytic precip/drift fallback.
- Tests/validation: `Core/tests_climate.odin` adds phase-split driver bounds and cover wet/accumulate/dry/melt step tests; `BF_GPU/tests_post.odin` adds instance-count scaling. Ran `odin test Engine/src/Core` (43 pass), `odin test Engine/src/Modules/BF_GPU` (233 pass), `odin test Engine/src/Shared/Shader_Graph` (22 pass), `odin check` on BF_GPU, BF_Editor_Level and BF_MapDB, and `glslc --target-env=vulkan1.3` on `Precip.vert`, `Precip.frag`, `Composite.frag`, `Traditional.frag`, `Terrain.frag`, `Thermal.frag` and `TerrainThermal.frag` (all compile). Live renderer precipitation/streak/wetness smoke was not run in this headless session.

## 26. Phase 5 implementation notes

- `Core/atmosphere.odin`: `Weather_Drift_Kind` (`None`, `Snow`, `Dust`), `Weather_Drift` (`kind`, `intensity`, `height`, `falloff`, `squall`), `weather_drift_at(weather, snow_cover)`, `weather_drift_visibility`, `weather_effective_visibility`. Blowing snow gates on live cover / fresh snow plus wind (4 m/s threshold, full at 16 m/s); sand gates on `dust_intensity`, dryness and the same wind ramp; heights are 0.3-3 m (snow) and 10-30 m (dust) with `falloff = 2.5 / height`; squalls gate on storm/rain/snow intensity and wind. `WEATHER_FLAG_DRIFT_ACTIVE`/`SNOW_DRIFT`/`SANDSTORM`/`SQUALL` appended. Storm coupling in `weather_day_sample`: storms ramp wind, re-run wind chill, close visibility and add fog/froxel density. Sub-day helpers `weather_front_at`, `weather_storm_cell_at`, `weather_precip_modulation` and `weather_drift_noise_at` mirror `Common/Weather.glsl` (2D value-noise hash, advected front, 512 m drifting cells).
- GPU contract: replaced the trailing weather pads with `weather_drift_intensity`, `weather_drift_base`, `weather_drift_height`, `weather_drift_falloff`, `weather_squall` (`Gpu_Frame_Global_Context` 1952 -> 1968 B, asserts updated) and mirrored them in `FrameGlobalContext.glsl`; `sky_visibility` already carries day/drift visibility, so no `weather_visibility` field was added. `Common/Weather.glsl` owns the shared drift density/colour constants, flags and `bf_weather_front`, `bf_weather_storm_cell`, `bf_weather_drift_noise`, `bf_weather_precip_modulation` and `bf_weather_squall_wall` helpers.
- Renderer: `Module_State.weather_drift` is derived each frame from the day sample and live snow cover; `renderer_ground_height_under_active_camera` (runtime terrain height under the active camera) anchors the drift base, falling back to scene floor / authored fog base / climate elevation because the froxel descriptor set has no terrain-height binding. `render_upload_frame_step` uploads the drift fields, sets drift flags and `sky_visibility = weather_effective_visibility(...)`; the froxel grid also activates when drift or squall is active. Low tier keeps the no-froxel analytic path.
- Shaders: `Froxel.comp` adds per-cell drift and squall medium (advected noise, exponential height profile, snow/dust colours, near-isotropic snow phase, spectral aerosol scattering) and blends its colour like local volumes. `Composite.frag::bf_height_fog` mirrors the medium analytically at mid-distance and gates it off while the froxel grid is active so it never double-counts. `Precip.vert` modulates local precipitation intensity with `bf_weather_precip_modulation` so fronts/squalls pass over the player without changing the instance budget.
- Deliberately deferred: lightning/flash schedule and thunder contract, froxel temporal reprojection, multi-layer/dual-window cloud-shadow bake, screen-space god-ray pass (phase 6); per-cell GPU terrain-height sampling for drift, precipitation splashes/ripples and a GPU dust-cover residual remain open follow-ups.
- Tests/validation: `Core/tests_climate.odin` adds drift gating (snow cover/wind/dry dust), squall and visibility drops, and front/cell/drift-noise/precip-modulation determinism. Ran `odin test Engine/src/Core` (46 pass), `odin test Engine/src/Modules/BF_GPU` (233 pass), `odin test Engine/src/Shared/Shader_Graph` (22 pass), `odin check ... -no-entry-point` on BF_GPU, BF_Editor_Level and BF_MapDB, and `glslc --target-env=vulkan1.3` on `Froxel.comp`, `Composite.frag`, `Precip.vert`, `Traditional.frag`, `Terrain.frag`, `Thermal.frag` and `TerrainThermal.frag` (all compile). Live renderer drift/sandstorm/squall smoke was not run in this headless session.

## 27. Phase 6 implementation notes

- `Core/atmosphere.odin`: `WEATHER_FLAG_LIGHTNING` and `Weather_Lightning`/`weather_lightning_at(weather, position, time)` hash 1/8 s slices per 256 m cell, gated by `storm_intensity` and the drifting storm cell, and fold the previous slice's 0.16 s exponential decay tail into an `intensity` plus a seeded direction/brightness. `Core/tests_climate.odin` covers calm-storm zero output, determinism, bounded strikes, seeded output and intra-slice decay.
- GPU contract: appended the near cloud-shadow window (`cloud_shadow_near_*`) and `weather_lightning`/`weather_lightning_seed` after `_weather_pad0` (`Gpu_Frame_Global_Context` 1968 -> 2008 B, asserts updated) and mirrored them in `FrameGlobalContext.glsl`. `Common/Weather.glsl` adds `WEATHER_FLAG_LIGHTNING` and `bf_weather_lightning_colour`/`bf_weather_lightning_flash`; the renderer derives the flash at the active camera each frame and sets the flag.
- Cloud shadows: `CloudShadow.comp` composites transmittance across all three cloud layers (replacing the dominant-layer pick) and bakes both the far 8 km 512^2 grid and a near 2 km 256^2 grid (`Cloud_Shadow.odin`, `ATMO_FLAG_CLOUD_SHADOW_NEAR`). `CloudShadow.glsl` samples near then far then the analytic fallback, with `bf_cloud_shadow_grid` for cheap grid-only consumers. Existing shading/froxel/composite call sites are unchanged.
- Froxel temporal reprojection: `FroxelFilter.comp` builds the 3x3x3 spatial bilateral result plus neighborhood min/max, reprojects the previous filtered grid through the stored previous camera view-projection (`prevClip.w` is the previous linear view depth), trilinearly samples it, clamps it to the current neighborhood and blends; history is skipped on the first frame, camera cuts, FOV/near-far changes and skipped fog passes. `Post_Chain.odin` adds ping-pong history buffers, previous-camera tracking and the 128-byte `PC_FroxelFilter` push constants.
- Screen-space god rays: `Passes/Post/GodRays.frag` builds a half-res sky-only sun-visibility mask (sun elevation, overcast, screen-radial falloff and cloud-gap transmittance from the baked cloud-shadow grids) and radially blurs it toward the sun. `Post_Chain.odin` adds half-res `godray_mask`/`godray` targets, the `BF_GPU.Post.GodRays` pipeline and post static bindings 15/16 (`POST_STATIC_BINDING_COUNT` 15 -> 17, mirrored in `Extension_Host.odin`), skips the pass on low tier, night or HDRI, and sets `POST_FLAG_GODRAYS_ACTIVE`; `Composite.frag` applies a depth-gated warm tint before exposure.
- Lightning flash: `Sky.frag` adds the seeded flash to the cloud key and final sky, `Froxel.comp` adds it to fog in-scatter and `Composite.frag` adds a subtle pre-exposure flash to the scene.
- Deliberately deferred: velocity/curl-noise based froxel reprojection (view-projection only), temporal smoothing of the analytic height-fog term, screen-space god-ray modulation of the analytic `Sky.frag` aureole, per-lightning bolt geometry, and live tuning/smoke of flash and god-ray intensities.
- Tests/validation: `odin test Engine/src/Core` ran 47 tests (46 pass; the unrelated pre-existing `camera_boom_orbit_zoom_and_spring` test fails; the new lightning test passes), `odin test Engine/src/Modules/BF_GPU` (233 pass), `odin check ... -no-entry-point` on BF_GPU, BF_Editor_Level and Shader_Graph, and `glslc --target-env=vulkan1.3` on all 47 shaders including the new `GodRays.frag` and modified atmosphere/fog/composite shaders (all compile). Live renderer god-ray/lightning smoke was not run in this headless session.

## 28. Phase 7 implementation notes

- `Core/atmosphere.odin`: `Climate_Biome_Profile.cloud_base_m` gives each biome a typical cloud-base altitude; `climate_normals` lowers it with humidity and clamps it above `elevation + 150 m`. `Climate_Normals` and `Day_Weather` carry `cloud_base_m`. Precipitation phase now uses both surface and cloud-base temperature (`ambient - lapse * (cloud_base - elevation)`): surface at or below -1 C snows, snow aloft at or below -1 C becomes snow when the surface is at or below 1.5 C and sleet above it, and snow-free cold surfaces in [-1, 1.5] C become sleet. `Weather_Surface_State.dust_cover` accumulates under wind-lifted `dust_intensity` (`WEATHER_DUST_ACCUM_RATE`) and clears slowly in dry air or quickly under rain/snow (`WEATHER_DUST_CLEAR_RATE`); seed 0 and disabled weather keep it zero.
- GPU contract: replaced the trailing `_weather_pad0` with `weather_dust_cover` at offset 1964 (`Gpu_Frame_Global_Context` stays 2008 bytes, assert updated) and mirrored `weatherDustCover` in `FrameGlobalContext.glsl`; `render_upload_frame_step` uploads the live dust cover.
- Surface response: `Common/Weather.glsl` `bf_weather_thermal_surface` mixes effective albedo toward dust (0.34) on upward faces so dusty ground absorbs more solar; `bf_weather_surface_response` blends upward surfaces toward ochre dust (darker when wet, matte, non-metal) before snow so dust coats soak and snow still covers it.
- Precipitation ground contact: `Precip.vert` raises the camera-wrapped spawn volume's base to the frame ground reference (`weatherDriftBase`) when the camera is near the ground and fades near-ground sprites at that plane, so precipitation stops at the surface on both tiers instead of falling through it.
- Low-tier drift parity: `Composite.frag::bf_height_fog` now integrates the analytic drift/squall medium over three ray segments (per-segment density sample and height optical depth) instead of one mid-point scalar sample. The froxel path is unchanged because the analytic medium is gated off while the froxel grid is active.
- Deliberately deferred: precipitation splashes/ripples, per-cell GPU terrain-height sampling for drift, temporal smoothing of the analytic height-fog term, velocity/curl-noise froxel reprojection, screen-space god-ray modulation of the analytic sky aureole, per-lightning bolt geometry, and live tuning/smoke.
- Tests/validation: `Core/tests_climate.odin` adds cloud-base sleet phase and dust accumulate/wash tests. Ran `odin test Engine/src/Core` (49 pass), `odin test Engine/src/Modules/BF_GPU` (233 pass), `odin check ... -no-entry-point` on BF_Editor_Level, BF_MapDB and Shader_Graph, and `glslc --target-env=vulkan1.3` on `Precip.vert`, `Composite.frag`, `Traditional.frag`, `Terrain.frag`, `Thermal.frag` and `TerrainThermal.frag` (all compile). Live renderer weather smoke was not run in this headless session.

## 29. Phase 8 implementation notes

- `Core/atmosphere.odin`: `weather_hash32`/`weather_unit32` give a 32-bit integer hash shared with GLSL; `weather_flow_at` adds curl noise (`WEATHER_CURL_SPEED`, `WEATHER_CURL_FEATURE_M`, `WEATHER_CURL_SEED`) to the advected drift velocity; `Weather_Lightning_Bolt` and `weather_lightning_bolt(seed)` derive seeded bolt azimuth, distance and lean. `Common/Weather.glsl` mirrors them as `bf_weather_hash32`, `bf_weather_flow` and `bf_weather_lightning_bolt`.
- Froxel reprojection: `FroxelFilter.comp` rewinds the reprojected world position by the advected drift flow (`bf_weather_flow`) scaled by the live drift/squall activity and the frame dt, so history follows the wind instead of smearing static fog. `PC_FroxelFilter` swaps its trailing pad for `advect_dt` (still 128 bytes); `Post_Chain.odin` fills it when history is valid.
- Precipitation splashes: `Precip.vert/.frag` gain a splash mode (`PC_Precip` mode 1) drawing short deterministic ripple quads on the drift ground plane around the camera, modulated by fronts/cells and using a tighter depth fade than falling sprites. `Post_Chain.odin` adds `PC_Precip` (16 bytes), `WEATHER_PRECIP_SPLASH_MAX_INSTANCES` and `weather_precip_splash_count` (rain/sleet only, none below 0.15 intensity, none on low tier); `post_chain_record_precipitation` records the splash draw in the same HDR scope.
- Sky: `Sky.frag` adds cloud-gap streak sampling along the screen vector to the sun (`bf_sky_cloud_gap_gain`, mirroring the god-ray mask's cloud-plane/ground-probe lookup) that scales the analytic aureole, and a seeded jagged bolt (`bf_sky_lightning_bolt`) projected from the cloud base into the sky pixels.
- GPU contract unchanged (`Gpu_Frame_Global_Context` remains 2008 bytes).
- Deliberately deferred: per-cell GPU terrain-height sampling for drift, temporal smoothing of the analytic height-fog term, and live renderer tuning/smoke of the new bolt, splash and aureole visuals.
- Tests/validation: `Core/tests_climate.odin` adds `weather_flow_and_bolt_geometry_are_deterministic` (flow bounds/advection/wind direction and seeded bolt bounds); `BF_GPU/tests_post.odin` adds `weather_precip_splash_count_gates_type_intensity_and_tier`. Ran `odin test Engine/src/Core` (50 pass), `odin test Engine/src/Modules/BF_GPU` (234 pass), `odin check ... -no-entry-point` on BF_GPU, BF_Editor_Level, BF_MapDB and Shader_Graph, and `glslc --target-env=vulkan1.3` on `FroxelFilter.comp`, `Precip.vert`, `Precip.frag`, `Sky.frag`, `Composite.frag`, `Froxel.comp`, `GodRays.frag`, `Traditional.frag`, `Terrain.frag`, `Thermal.frag` and `TerrainThermal.frag` (all compile). Live renderer splash/bolt/aureole smoke was not run in this headless session.

## 30. Phase 9 implementation notes

- Per-cell terrain heightfield: `Gpu_Frame_Global_Context` appends `terrain_height_buffer_addr`, `terrain_height_origin_x/z`, `terrain_height_cell_size`, `terrain_height_cells`, `terrain_height_valid` and a pad (2008 -> 2040 bytes, offset asserts updated), mirrored in `FrameGlobalContext.glsl` as `WeatherTerrainHeightBuffer`. New `BF_GPU/Terrain_Height_Field.odin` owns a mapped host-visible flat whole-world heightfield, re-uploads when the active terrain revision/window changes, publishes it in `render_upload_frame_step` after `cloud_shadow_sync` and shuts down from `Vk_Traditional.odin`. `Terrain.odin` adds `terrain_mesh_height_source_info` / `terrain_mesh_height_source_copy` under the terrain state mutex; tiled sources report invalid so the shader falls back to `weatherDriftBase`.
- Ground sampling: `Common/Weather.glsl::bf_weather_ground_height` bilinearly samples the heightfield. `Froxel.comp` drift/squall, `HeightFog.glsl` analytic drift/squall/spray and `Precip.vert` splash centre/ground fade use it per cell/ray sample instead of a single frame ground plane.
- Analytic fog temporal smoothing: `Common/HeightFog.glsl` now owns the shared height-fog helpers (`bf_fog_density_at`, `bf_fog_optical_depth`, `bf_fog_shadow_tap`, `bf_local_fog_volumes`, `bf_height_fog_term`). New `Passes/Post/AnalyticFog.frag` evaluates the analytic term at full resolution and temporally reprojects it using the previous view-projection written into a mapped per-frame `AnalyticFogPrevBuffer` (`fog_prev_view_proj_addr`), a relative neighbourhood clamp and a temporal weight. `Post_Chain.odin` adds the `R16G16B16A16_SFLOAT` pipeline, ping-pong `fog_a`/`fog_b` targets, per-frame prev-camera buffers, static bindings 17/18 (`POST_STATIC_BINDING_COUNT` 17 -> 19, mirrored in `Extension_Host.odin`), `POST_FLAG_ANALYTIC_FOG_ACTIVE`, and `post_chain_record_analytic_fog` (gates on pipeline/targets, blend > 0, active fog terms, valid camera and history; invalidates on camera move > 64 m or projection change). `PC_Post_Pass`/`PostPassPC.glsl` grow to 120 bytes (fields `fog_prev_view_proj_addr`, `history_valid`, `temporal_weight`, `analytic_fog_target`, pad; kept <= 128). `Composite.frag` applies the precomputed target when the flag is set and otherwise falls back to the inline `bf_height_fog_term` so extension-host views and pass failures still work.
- Live tuning: `Renderer.odin::renderer_weather_sync` applies `BF_GPU_BIOME`, `BF_GPU_SEASON`, `BF_GPU_TEMP_OFFSET`, `BF_GPU_PRECIP_BIAS`, `BF_GPU_HUMIDITY_BIAS`, `BF_GPU_WIND_BIAS`, `BF_GPU_DUST_BIAS` on a local climate copy; then `BF_GPU_WEATHER_OVERCAST`, `_STORM`, `_WIND`, `_DUST`, `_HUMIDITY`, `_PRECIP_INTENSITY`, `_PRECIP_TYPE` (0 None, 1 Rain, 2 Snow, 3 Sleet, 4 Dust), `BF_GPU_WEATHER_LIGHTNING` and `BF_GPU_WEATHER_LIGHTNING_SEED`. Forced dust sets `precip_type = Dust` and the phase split; `Core.weather_derive_optics(climate, &weather)` is now split out of `weather_day_sample` and runs after every override so aerosol tint, haze/mie scales, visibility and fog scales stay consistent. `CLIMATE_DUST_AEROSOL_TINT` gives airborne dust its own ochre extinction so forced dust reads sandy even in a neutral biome.
- Sandstorm/medium colour: `Common/Weather.glsl` adds `bf_weather_medium_lit` (procedural sky sets illumination but the medium keeps its scattering chroma instead of washing to blue-grey ambient), `bf_weather_sun_response` (dust dims and warms the sun glow, snow stays cool, squall dims to slate) and weather-weighted overcast desaturation so dust no longer turns white. Dust tints the ambient haze veil through the aerosol scatter tint. Snow drift density was raised (0.030 -> 0.110) so near-ground streamers read, dust density was lowered (0.085 -> 0.050) to keep foreground terrain visible, and a low gusty rain-spray medium (`BF_WEATHER_RAIN_SPRAY_DENSITY`, `BF_WEATHER_RAIN_SPRAY_COLOUR`) was added for wind-driven water.
- Gusty coverage: `bf_weather_gust_activity` multiplies drift/squall/spray density with a deterministic layered field: a large-scale gust-event envelope opening clear lulls, 3D wind-aligned sheet/lace/vane noise (height-coupled so grazing views do not stretch into columns) and the shared `bf_wind_gust` pulse. `bf_weather_drift_density_noise` concentrates sand billows and `bf_weather_drift_profile` gives sand a ragged top edge. Core constants mirror the shader values.
- Tests/validation: `Core/tests_climate.odin` adds `weather_derive_optics_refreshes_forced_dust_tint`. Ran `odin check` on Core and BF_GPU, `odin test Engine/src/Core` (51 pass), `odin test Engine/src/Modules/BF_GPU` (234 pass), `glslc --target-env=vulkan1.3` on Froxel, Composite, AnalyticFog, FroxelFilter, Sky, Precip, Traditional, Terrain, Thermal and TerrainThermal (all compile), and `rune.exe build DEBUG` in `Project` (BF_GPU.dll and the changed shaders rebuild; the final exe link still fails on the pre-existing `Core/atmosphere.odin` transmute error at line 286). Live smoke captures were run with the rebuilt DLL/shaders: clear day, forced overcast, forced rain/storm (rain streaks + gusty slate spray), forced snow (white ground drift with lulls), forced dust on the default biome and a Hot_Desert dust day with biases (ochre gusty sandstorm), plus `BF_GPU_LOW_TIER=1` dust/snow matching the froxel path through the temporally smoothed analytic fog pass. Capture PNGs were temporary and are not committed.
- Deferred/notes: tiled terrain maps keep the `weatherDriftBase` fallback for drift ground height; the rain-spray medium is derived in shaders from existing frame fields rather than a new CPU drift field; gust activity is stateless/deterministic and has no CPU mirror because only the GPU visual consumes it.

## 31. Phase 9 follow-up fixes

- Sky sections: on low-tier machines the analytic fog path integrated the near-ground drift/squall medium across sky pixels too (depth >= 1), painting large flat gust sheets over the sky. `Common/HeightFog.glsl::bf_height_fog_term` now gates the weather medium off unless the froxel path or real geometry (`depth < 1.0`) is present, matching the froxel path's sky skip in `Composite.frag`.
- Frame-rate-independent weather motion: `Renderer.odin` sets `fc.weather_time` from the accumulated wall-clock `s.frame_time` instead of the frame-index `terrain_time`, so rain fall, drift, fronts, gusts and lightning no longer speed up or slow down with frame rate. `terrain_time` stays frame-indexed for terrain.
- Analytic fog stability: `AnalyticFog.frag` skips history reprojection on sky pixels. `Post_Chain.odin` adds a reader-only `fog_history_sets` per slot (bindings 17/18 both point at the previous target, never the render target) plus `fog_prev_cam_entity`, invalidating history when the active camera changes so editor view switches and multi-pane views do not ghost.
- Sparse noisy snow: `Common/Weather.glsl` adds `bf_weather_snow_patch`, a wind-aligned two-octave noise mask (8.5 m x 3.2 m drifts plus 2.7 m x 1.4 m break-up) thresholded by cover, and applies it in `bf_weather_surface_response(worldPos, ...)` (albedo/roughness/metallic). At full cover only the noisy patches whiten (about a third of the ground is touched, under a fifth strongly snowed), with bare gaps between drifts. Callers pass world position: `Traditional.frag`, `Terrain.frag` and the Shader Graph terrain emitter in `Shared/Shader_Graph/emit.odin`. Snow drift density is back down to `WEATHER_DRIFT_SNOW_DENSITY` 0.060 and `bf_weather_drift_density_noise` starts snow at a higher noise threshold so near-ground snow wisps stay sparse.
- Sparse noisy dust, water and squall mist: `bf_weather_cover_noise` and `bf_weather_ground_patch` generalise the surface mask; `bf_weather_dust_patch` (11 m x 4.4 m drifts) and `bf_weather_water_patch` (5.6 m x 2.9 m puddles) drive the dust and wet responses in `bf_weather_surface_response`, so dust coats and damp/puddle patches break up with bare gaps instead of a uniform coat. For the ground media, `bf_weather_mist_density_noise` thresholds the drift noise for the squall wall and rain-spray layers in both `Froxel.comp` and analytic `HeightFog.glsl`, and the dust drift remap now starts at a higher noise floor so blowing dust forms broken billows. Surface patch coverage matches snow (at full cover 30-33% of the ground is touched, 17-19% strongly).
- Rain readability: `weather_precip_instance_count` now takes storm strength and scales the draw budget up to 12288 high-tier / 3072 low-tier with storm headroom, while `Precip.vert` enlarges the camera-wrapped boxes (rain 28x20x28, snow 36x24x36, sleet 30x22x30) and softens the wrap fade; rain alpha is slightly stronger. `bf_weather_precip_modulation` (mirrored in Core) was flattened to 0.72-1.32 with gentle front variation so large moving dry slabs no longer sweep past. `Composite.frag::bf_rain_streaks` uses four finer lane layers and density-driven strength instead of coarse gated cells, so screen streaks stay continuous instead of reading as moving walls.
- Indoor weather shelters: `fog_volume` gains a `block_weather` bool (default false). `Fog.odin::renderer_extract_fog_volumes` packs flagged volumes into a compact `Weather_Shelter_GPU` AABB buffer (entry 0 is combined bounds, up to 16 boxes), published through `weather_shelter_buffer_addr/count`. `Common/Weather.glsl::bf_weather_sheltered` gates `bf_weather_surface_response`, `Froxel.comp` and `HeightFog.glsl` weather media, and `Precip.vert` falling/splash instances; the combined-bounds test rejects most outdoor pixels in one comparison. The shelter buffer is released with the fog-volume buffer in `Vulkan.odin`. Manual `block_weather` is now an optional override over the automatic roof map.
- Automatic sheared roof map: `BF_GPU/Weather_Roof_Field.odin` rasterises live shadow-casting static `Render_Scene` instances into a 256x256, 1 m mapped storage buffer around the camera, storing maximum world Y per sheared cell `q = worldXZ + slope * (y - refY)`. `weather_roof_slope_for` derives the shear from macro wind direction/speed and the active precipitation fall speed (rain 9.5, snow 1.35, sleet 5.8, default 6.0), clamped to 0.85 (~40 degrees). Rebuilds only when static scene changes, store revision, shear or the camera window (64 m interior margin) change, so destructible additions/removals and static moves are picked up without map-maker tagging or per-frame work (dynamic updates are ignored to keep animated actors from rebuilding every frame). Frame context fields `weather_roof_buffer_addr/origin/cell/valid/slope/refY` extend `Gpu_Frame_Global_Context` 2056 -> 2096 bytes (asserts and GLSL mirror updated); the buffer is released in `Vulkan.odin`. `Common/Weather.glsl::bf_weather_sheltered` does one sheared cell read and falls back to the optional manual boxes; all four call sites share it unchanged (surface response, froxel, analytic fog, precip/splash).
- Screen precipitation direction: `Precip.vert` was using `bf_wind_field_sample(...).z` (gust) as world Z wind; it now uses `.xy`, so rain and snow billboards follow the full horizontal wind vector. `Composite.frag` replaces the x-only streak slope with view-space velocity (`skyWind * drag`, `-fallSpeed`) projected through the camera's Vulkan projection, so yaw/pitch and wind direction agree; the screen streak overlay now covers rain, snow and sleet with type-specific fall speed, drag, colour and softer density for snow.
- Slow accumulation and puddles: `Weather_Surface_State` gains `puddles` (uploaded in the old `_weather_pad` slot as `weatherPuddles`, size unchanged). Puddle, snow and dust accumulation was slowed to minute-scale rates and clamped to partial covers (`WEATHER_PUDDLE_MAX` 0.70, `WEATHER_SNOW_COVER_MAX` 0.85, `WEATHER_DUST_COVER_MAX` 0.55; wetness 0.92). `Common/Weather.glsl::bf_weather_puddle_lowspot` samples nearby terrain height so puddles pool in depressions, stay off raised props and fall back to patch noise when the heightfield is unavailable; `bf_weather_water_patch` threshold was nudged for puddle coverage. `BF_GPU_WEATHER_PUDDLES` overrides the state.
- Lightning is a rain feature: `weather_lightning_at` requires `precip_type == .Rain` with live rain/precip intensity, so snow, sleet and dust storms stay dark (the explicit `BF_GPU_WEATHER_LIGHTNING` smoke override still forces a flash).
- Higher, height-varying gusts: `Common/Weather.glsl` adds `bf_weather_gust_lift(amount, windSpeed)` and uses it in both `Froxel.comp` and `HeightFog.glsl` to raise gust amplitude, thicken/squall height, lower falloff and lift the noise layer as medium amount and wind grow. `bf_weather_drift_shape` adds height-varying ragged noise and a raised billow band whose centre climbs with lift, while `bf_weather_gust_activity` uses height above ground instead of absolute world Y and shares the lifted amplitude. Drift falloff is aligned through `bf_weather_drift_falloff` so froxel per-cell density and analytic optical depth stay consistent.
- Wind tuning: `BF_GPU_WEATHER_WIND_DIRECTION` overrides the day wind direction; wind direction and speed drive precipitation streak velocity/drag, screen streak direction, fronts, storm cells, cover patch orientation, shear of the roof map, drift advection, squall/spray motion and frost/fog advection.
- Live tuning: `BF_GPU_WEATHER_SNOW_COVER`, `BF_GPU_WEATHER_WETNESS`, `BF_GPU_WEATHER_DUST_COVER` and `BF_GPU_WEATHER_PUDDLES` override the accumulated surface state after `weather_surface_step`.
- Notes: maps that baked a Shader Graph terrain material into their `.bmap` keep that saved shader source until the graph is re-applied; only re-applied graph materials and the prototype terrain pick up the new weather response.
- Tests/validation: `Shader_Graph/tests.odin` asserts the emitted terrain fragment calls `bf_weather_surface_response` before `bf_terrain_direct`. `Core/tests_climate.odin` covers slow puddle/snow/dust accumulation and clamps, the flattened modulation range and rain-only lightning; `BF_GPU/tests_post.odin` covers the storm-scaled precip budget; `BF_GPU/tests_weather_roof.odin` covers shear clamping/wind direction, sheared box rasterisation (downwind shadow, upwind wall shelter, exposed roof, out-of-window) and static-vs-dynamic scene change gating; `Core/Schema/tests_schemas.odin` asserts the `fog_volume` `block_weather` field. Ran `odin check` on Core, BF_GPU and Shader_Graph, `odin test Engine/src/Core` (51 pass), `odin test Engine/src/Modules/BF_GPU` (237 pass), `odin test Engine/src/Shared/Shader_Graph` (22 pass), and `glslc --target-env=vulkan1.3` on Froxel, FroxelFilter, Composite, AnalyticFog, Sky, Precip, Traditional, Terrain, Thermal and TerrainThermal (all compile). Live smoke captures for the new roof map and precipitation direction were not run in this session.

## 32. Phase 10 implementation notes

- `Core/atmosphere.odin`: `Weather_Overrides` + `weather_apply_overrides` centralise forced driver layering (overcast, storm, wind speed/direction, humidity, dust, precip type/intensity, phase split, accumulation/wetness targets, snow-cover equilibrium and wind-chill refresh) so preview and env smoke knobs share one path. `Weather_Preview_Settings` + `weather_preview_default`/`weather_preview_overrides`/`weather_preview_apply`/`weather_preview_time`/`weather_next_day_seed` define transient preview state: forced day drivers, lightning flash, surface cover overrides (wetness/snow/dust/puddles), sub-day clock scrub and next-day seed advance. Never serialized.
- Renderer: `Module_State.weather_preview` is pushed through `Renderer_Service_ABI.weather_preview_settings`/`set_weather_preview_settings` (appended after climate, with `engine_renderer_weather_preview_settings`/`engine_renderer_set_weather_preview_settings` wrappers in Core). The setter sanitises ranges and enums. `renderer_weather_sync` applies preview overrides first, then the `BF_GPU_WEATHER_*` env knobs via the shared helper, keeping env knobs authoritative for smoke runs. `render_upload_frame_step` uses the scrubbed value for `fc.weather_time`, forces the preview lightning flash when set, and applies forced cover after the surface step (env cover knobs still override). GPU contract unchanged (`Gpu_Frame_Global_Context` remains 2096 bytes).
- Editor: `BF_Editor_Level/Climate_UI.odin` adds a "Live preview (not saved)" block to Climate & Weather: force preview day (precip type/intensity, overcast, storm, wind speed/direction, humidity, dust, lightning flash), force surface cover (wetness/snow/dust/puddles), weather clock scrub (0-600 s), Reset preview and Next day. Next day advances `Atmosphere_Settings.day_seed`, writes it to MapDB/renderer and keeps the Atmosphere panel field/readouts in sync. Fresh day/cover toggles seed controls from the current sampled day/cover targets; dependent controls disable while their toggle is off. Preview state resets only on document identity changes (not when the panel is hidden); readouts preview the overridden day and the status line reports sub-day front/storm-cell/precip modulation at the active camera position.
- Tests/validation: `Core/tests_climate.odin` adds `weather_overrides_force_phase_and_optics` and `weather_preview_apply_and_time_helpers` (override phase/optics/wind chill, preview clock/next-day helpers, dust tint). Ran `odin test Engine/src/Core` (53 tests; the pre-existing unrelated `camera_boom_orbit_zoom_and_spring` failure remains), `odin test Engine/src/Modules/BF_GPU` (237 pass), `odin test Engine/src/Extensions/BF_Editor_Level` (401 pass), and `odin check ... -no-entry-point` on BF_GPU, BF_Editor_Level and BF_MapDB. A full `odin test Engine/src/Modules/BF_MapDB` run hit two existing travel-test failures unrelated to this phase (`map_travel_swaps_staged_map`, `map_travel_in_flight_rejects_and_cancel_cleans_up`). Live editor/viewport preview smoke was not run in this headless session.
- Deferred/notes: preview state is editor/runtime-only and never serialized; `BF_Foliage` species seasons remain authored per species (map climate season is not yet pushed into cooked foliage); tiled terrain maps still fall back to `weatherDriftBase` for drift ground height; live smoke captures for the roof map and precipitation direction remain outstanding.

## 33. Phase 11 implementation notes

- Runtime weather access: `Core/atmosphere.odin` adds `Weather_Runtime_State` (day weather, surface cover, drift, lightning flash, weather clock, resolved sun direction/radiance), `Weather_Local_State` (sub-day modulated precipitation/rain/snow/dust intensities, front, storm cell, lightning and effective visibility) plus `weather_runtime_lightning_at`/`weather_local_state_at` helpers. `Renderer_Service_ABI` appends `weather_state`, implemented by `BF_GPU/Renderer_Service.odin::renderer_service_weather_state` from the live `Module_State`; Core exposes `engine_renderer_weather_state`. No GPU contract change (`Gpu_Frame_Global_Context` remains 2096 bytes).
- Tiled terrain weather ground height: `BF_GPU/Terrain.odin` adds a `source_lock` serialising tiled page-pool builds against frame-thread reads, `terrain_mesh_height_source_tiled_info`, `terrain_mesh_height_source_window_copy` and finest-mip bilinear sampling. `BF_GPU/Terrain_Height_Field.odin` keeps the whole-world upload for flat maps and uploads a 256-cell 1 m camera-centred window (64 m recenter margin) for tiled maps, publishing it through the existing `terrain_height_*` frame fields so `bf_weather_ground_height`/`bf_weather_puddle_lowspot`/drift/squall/precipitation sampling needed no shader change. Outside the window the existing `weatherDriftBase` fallback still applies.
- Climate-season foliage: `BF_Foliage` schema v16 adds `Foliage_Leaves.season_follow_climate` (default false, migrated false, serialized after `crown_bias`, persisted by the Inspector "Follow map climate" checkbox). `Season.odin` adds `foliage_season_from_climate`, `foliage_active_climate_season` and `foliage_effective_season` reading the active map climate through `engine_renderer_climate_settings`; `foliage_generate_filtered` resolves the effective season once on a species copy for preview and bake, and the provenance parameter hash mixes the effective season. Without an active map/renderer climate the authored season is the fallback.
- Tests/validation: `Core/tests_climate.odin` adds `weather_runtime_state_helpers_expose_local_weather`; `BF_GPU/tests_weather_terrain_height.odin` covers tiled height window metadata, bilinear sampling, edge clamping and short-buffer rejection; `BF_Foliage/tests_foliage.odin` covers the climate-season mapping/fallback hash and the schema-v16 round-trip/migration. Ran `odin test Engine/src/Core` (54 pass), `odin test Engine/src/Modules/BF_GPU` (238 pass), `odin test Engine/src/Extensions/BF_Foliage` (75 pass), and `odin check ... -no-entry-point` on Core, BF_GPU, BF_Foliage, BF_Editor_Level, BF_MapDB and Shared/Shader_Graph. No shader or GPU-contract change to compile; live editor/viewport smoke captures for the roof map and precipitation direction remain outstanding.
- Notes: tiled weather height is local (256 m window) rather than whole-world; `season_follow_climate` is opt-in because species assets are project-wide and may be shared between maps, so existing authored seasons stay unchanged unless a species opts in.

## 34. Phase 12 implementation notes

- Placed fog volumes: `Core` adds `FOG_ANISOTROPY_DEFAULT` (0.6, shared with `DEFAULT_RENDERER_SETTINGS.fog_anisotropy` and `BF_GPU/Post_Chain.odin`); the `fog_volume` schema gains `anisotropy` (f32, -0.95..0.95, default 0.6) and `wind_noise` (bool, default false). `BF_GPU/Fog.odin::fog_volume_pack_params` packs `FogVolume.params` as (enabled, anisotropy, wind_noise flag, 0). `Common/Weather.glsl::bf_weather_volume_noise` is an advected two-octave field driven by `skyWindX/Z` and `weatherTime`. `Froxel.comp` multiplies wind-noise volume density by that noise and blends each cell's phase toward the density-weighted volume anisotropy; `HeightFog.glsl::bf_local_fog_volumes` mirrors the noise in the analytic fallback and returns the anisotropy-weighted optical depth used for the fallback phase blend. Existing volumes default to the neutral anisotropy and no noise, so they read as before.
- Thunder/lightning contract: `Core/atmosphere.odin` adds `WEATHER_THUNDER_SPEED_M_S`, `Weather_Lightning_Strike`, `weather_lightning_next_strike` (scans future 1/8 s slices up to a horizon using the same roll/decay/seed math as `weather_lightning_at`), `weather_thunder_delay_s`, `weather_lightning_thunder_delay` (bolt distance from the strike seed) and `weather_runtime_next_lightning`. `weather_lightning_at` shares the slice-chance and seed helpers; output is unchanged. No GPU contract change (`Gpu_Frame_Global_Context` remains 2096 bytes).
- Mirror guard: `BF_GPU/tests_frame_context.odin` `#load`s `Shaders/Includes/Common/FrameGlobalContext.glsl`, parses the `FrameGlobalContext` struct, computes its std430 field offsets and compares field count, normalised names and byte offsets against `reflect.struct_fields_zipped(Gpu_Frame_Global_Context)` (with aliases for the pre-existing short host names and the `sky_ambient` R/G/B split).
- Tests/validation: `Core/tests_climate.odin` adds `weather_lightning_next_strike_schedule_and_thunder_delay` and `weather_runtime_next_lightning_tracks_state`; `Core/Schema/tests_schemas.odin` asserts the new `fog_volume` fields; `BF_GPU/tests_fog.odin` covers parameter packing/clamping; `BF_GPU/tests_frame_context.odin` covers the GLSL mirror. Ran `odin test Engine/src/Core` (56 tests; the pre-existing unrelated `camera_boom_orbit_zoom_and_spring` failure remains), `odin test Engine/src/Core/Schema` (2 pass), `odin test Engine/src/Modules/BF_GPU` (240 pass), `odin check ... -no-entry-point` on Core, BF_GPU, BF_Editor_Level and BF_MapDB, and `glslc --target-env=vulkan1.3` on Froxel, Composite, AnalyticFog, Sky, Precip, FroxelFilter, Traditional, Terrain, Thermal and TerrainThermal (all compile).
- Notes: `fog_volume` anisotropy is per-volume rather than an offset from the global fog anisotropy, so volumes keep their authored scattering when the map/weather flattens the background fog phase. The optional volumetric cloud raymarch from section 8.3 remains out of scope.

## 35. Phase 13 implementation notes

- Cloud base and fog height: `Core/atmosphere.odin` adds `CLIMATE_CLOUD_BASE_REFERENCE_M` (1100 m, the neutral Temperate base); the seeded day lowers/raises `cloud_base_m` with the day's humidity, offsets all cloud layer altitudes from that base (clamped above the base), and scales `fog_falloff_scale` by the cloud height above map elevation so low cloud bases give taller fog and high arid bases keep ground fog shallow. `weather_derive_optics` skips authored samples, so seed 0 and `weather_enabled = false` keep the authored sliders exact (`Day_Weather.authored` also gates `atmosphere_apply_weather`).
- Wind: `Core/atmosphere.odin` and `Common/Wind.glsl` share `weather_wind_ground_shear`/`bf_wind_ground_shear` (0.35 at ground rising to 1 by 18 m) and a small vertical turbulence component (`weather_wind_vertical_at`/`bf_wind_vertical_at`) with mirrored constants; `weather_wind_at` gains an optional ground height. `Precip.vert` now samples `bf_wind_sample_at` with the camera-centred ground reference, so rain/snow/sleet/hail follow the gust train, ground shear and vertical air motion.
- Hail: `Precip_Type` appends `Hail` (ordinal 5) with `Day_Weather.hail_intensity` and `Weather_Local_State.hail_intensity`; hail forms in seeded storms when surface precipitation is rain or sleet, storm strength is at least 0.15 and cloud-base temperature is at or below freezing (`WEATHER_STREAM_HAIL` stream 19). `weather_apply_overrides`, lightning gating (rain/hail only), surface dust wash, `BF_PRECIP_HAIL`, `Precip.vert` (round ice stones plus ground splashes), `Post_Chain` instance/splash budgets, roof shear fall speed, renderer env clamp, and the editor precipitation combo all handle it.
- Shaft shadow: `Froxel.comp::froxel_shadow` uses a 0.75-radius shaft disk instead of the 1.5-radius self-shadow PCF so canopy and terrain light shafts stay sharp.
- Reported weather-art fixes: `Common/Weather.glsl::bf_weather_rain_spray_noise` raises the rain-spray mist threshold and squares the falloff (used by both `Froxel.comp` and `HeightFog.glsl`) so dense mist regions are rare. Puddles now require near-horizontal normals (`smoothstep(0.975, 0.998, n.y)`). Height fog density is clamped at its base (`bf_fog_density_at`, `Froxel.comp`) and `bf_fog_optical_depth` integrates the below-base constant layer separately from the above-base exponential, preventing raised ground-fog bases from blowing up into vertical fog walls at map-edge valleys.
- Tests/validation: `Core/tests_climate.odin` adds cloud-base cloud-deck/fog-height coupling, hail gating/overrides, wind shear/vertical checks, and disabled-weather authored-state checks; `BF_GPU/tests_post.odin` covers hail instance/splash budgets. Ran `odin test Engine/src/Core` (58 tests; the pre-existing unrelated `camera_boom_orbit_zoom_and_spring` and `camera_projection_lens_and_view_angles`/camera socket failures remain), `odin test Engine/src/Modules/BF_GPU` (240 pass), `odin test Engine/src/Extensions/BF_Editor_Level` (401 pass), `odin test Engine/src/Shared/Shader_Graph` (22 pass), `odin check ... -no-entry-point` on Core, BF_GPU, BF_Editor_Level and BF_MapDB, and `glslc --target-env=vulkan1.3` on the modified and including atmosphere, fog, sky, cloud-shadow, precipitation, traditional and thermal shaders (all compile). Live renderer smoke captures for the hail, mist, puddle and map-edge fog fixes were not run in this headless session.
