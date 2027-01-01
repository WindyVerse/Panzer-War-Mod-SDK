#ifndef WINDY_ATLAS_NOISE
#define WINDY_ATLAS_NOISE
#define ATLAS_NOISE_TABLE
#include "../Shared/AtlasLattice.hlsl"

// AtlasNoiseTable holds the corners of the lattice. Four of them cost one filtered read.
TEXTURE2D(_AtlasNoise);
SAMPLER(sampler_AtlasNoise);

// Warping the fractional coordinate gives continuous first derivatives. Y is an independent field.
float2 NoisePair(float2 coord)
{
    float2 cell = floor(coord);
    float2 f = frac(coord);
    float2 uv = (cell + 0.5 + f * f * (3 - 2 * f)) * _AtlasNoiseScale;
    return SAMPLE_TEXTURE2D_LOD(_AtlasNoise, sampler_AtlasNoise, uv, 0).rg;
}

float WeatherNoise(float2 coord)
{
    return NoisePair(coord).x;
}
#endif
