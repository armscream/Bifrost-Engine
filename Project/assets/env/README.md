# Environment HDR

Drop equirectangular HDRI files in this folder. Each `.bmap` level can store
its own environment HDR source (the ENVIRONMENT section) and the active level's
source is baked into a 256² × 6 cubemap with a box-filtered mip chain at
runtime. A level with an empty source falls back to the project's
`renderer_settings.environment_hdr`.

Resolution order:

1. `BF_ENV_HDR=<path>` environment variable.
2. The active level's environment source.
3. The project's `renderer_settings.environment_hdr` fallback.
4. First `*.hdr` / `*.exr` in `assets/env`, `bin/Debug/assets/env`,
   `import/env`, `bin/Debug/import/env`, `assets`, or `import`.
5. Procedural overcast-sky fallback.

Supported formats:

- Radiance RGBE (`.hdr`) — RLE and legacy flat scanlines.
- OpenEXR (`.exr`) — scanline parts, half/float channels, R/G/B or luminance.

The startup log reports the resolved file, the cubemap handle and the mean
radiance of the baked mips:

```
[BF_GPU] environment source: assets\env\citrus_orchard_road_puresky_4k.exr
[BF_GPU] environment cubemap ready (256² x6, 9 mips) bindless=0x01000000 avgRadiance=0.874,0.903,1.021
```

`avgRadiance` also drives auto-exposure in `Traditional.frag`
(`EXPOSURE_KEY / luminance(avgRadiance)`), so an HDRI that is much brighter or
darker than the previous one still lands in the same tonal range. If a scene
looks too dark or too bright, check that line first — a wrong number means the
wrong file was resolved.

Tips for matching a reference render:

- Use a linear HDR/EXR, not an LDR/JPEG renamed to `.hdr`.
- A studio/outdoor HDRI with a bright horizon and a detailed ground gives
  metals and glass believable reflections; a flat gradient leaves them dark.
- A 4K equirect is baked to 256² faces at startup, which costs about a second.

Example (PowerShell):

```
$env:BF_ENV_HDR = "C:\path\to\studio.exr"
```
