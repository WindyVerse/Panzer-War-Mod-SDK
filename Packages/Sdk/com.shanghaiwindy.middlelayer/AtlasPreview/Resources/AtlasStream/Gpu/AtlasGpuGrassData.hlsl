#ifndef WINDY_ATLAS_GPU_GRASS_DATA
#define WINDY_ATLAS_GPU_GRASS_DATA

// Tuft source of the GPU grass: the culled tufts written by AtlasCullGrass.compute. Included after
// AtlasGrassInput.hlsl.
StructuredBuffer<Tuft> _AtlasVisibleTufts;

Tuft LoadTuft(uint instanceID) { return _AtlasVisibleTufts[instanceID]; }

#endif
