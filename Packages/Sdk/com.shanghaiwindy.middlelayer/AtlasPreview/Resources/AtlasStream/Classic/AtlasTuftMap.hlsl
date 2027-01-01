#ifndef WINDY_ATLAS_TUFT_MAP
#define WINDY_ATLAS_TUFT_MAP

// Two texels per lattice cell. The first holds the height, the scale and the
// light of a tuft, the second its species, pasture, clump and rotation.
// Must match AtlasTuftMap.
#define PATCH_CELLS 8u
#define PATCH_TUFTS 64u

float4 _AtlasTuftLattice; // First cell XY, spacing and seed

#endif
