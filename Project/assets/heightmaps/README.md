# Heightmaps

Level Tools > Terrain > Generate from Heightmap reads an 8- or 16-bit PNG and
resamples its first channel into the document's square heightfield. The
heightmap dialog opens in this folder when it exists.

- `demo_heightmap.png` — 256 x 256, 8-bit greyscale. Six-octave value noise
  with a ridged middle band and a tapered edge, so the viewport wireframe reads
  as a plateau. Generated procedurally; no source art.

Height maps are square-independent: the Terrain section's Resolution field
decides the grid, values 0..1 map to `Height scale` metres above the layer
origin, and `Cell size` sets the world spacing.
