#ifndef WINDY_ATLAS_TUFT_CHOICE
#define WINDY_ATLAS_TUFT_CHOICE

// Which tuft grows at a root of the lattice. AtlasHabitat draws the two
// textures. AtlasCullGrass asks every frame, AtlasClassicTufts once per map.
#include "../Shared/AtlasLattice.hlsl"
#include "AtlasTuft.hlsl"
#include "AtlasPlant.hlsl"

static const float FullTurn = 6.2831853;
static const int NoSpecies = -1;

Texture2D<float4> _AtlasHabitat;
SamplerState sampler_AtlasHabitat;
Texture2D<float4> _AtlasHabitatWeights;
SamplerState sampler_AtlasHabitatWeights;

float4 _AtlasGrassRect;           // World XZ corner, inverse span and reference height
float4 _AtlasAffinity[AtlasMaxSpecies];
float4 _AtlasPlant[AtlasMaxSpecies];   // height, width, cluster threshold, form
int _AtlasSpeciesCount;
float _AtlasPatchMeters;
float _AtlasWindReach;
float _AtlasHabitatTexel;

bool Suitable(float4 weights)
{
    const float minimumWeight = 0.02;
    return dot(weights, 1.0) >= minimumWeight;
}

float4 HabitatLayers(float2 uv)
{
    return _AtlasHabitatWeights.SampleLevel(sampler_AtlasHabitatWeights, uv, 0);
}

// A point test lets the leaf tips emerge through raised curbs. Keep the
// occupied footprint clear, including the snapped habitat texel and wind.
bool Fits(float2 uv, float radius)
{
    float reach = radius * _AtlasGrassRect.z + 0.5 * _AtlasHabitatTexel;
    float2 d = float2(reach, -reach);
    return Suitable(HabitatLayers(uv + d.xx)) && Suitable(HabitatLayers(uv + d.xy)) &&
           Suitable(HabitatLayers(uv + d.yx)) && Suitable(HabitatLayers(uv + d.yy));
}

float Distribution(int species, float4 layers, float2 patchCoord)
{
    float affinity = dot(layers, _AtlasAffinity[species]);
    if (affinity <= 0)
        return 0;
    float cluster = _AtlasPlant[species].z;
    float value = WeatherNoise(patchCoord + float2(9.71, 13.87) * species);
    return affinity * smoothstep(cluster - 0.26, cluster + 0.18, value);
}

int SpeciesAt(float2 key, float2 xz, float4 layers, int seed)
{
    float2 patchCoord = xz / _AtlasPatchMeters + seed * 0.007;
    float cumulative[AtlasMaxSpecies];
    float sum = 0;
    [loop] for (int i = 0; i < min(_AtlasSpeciesCount, AtlasMaxSpecies); ++i)
    {
        sum += Distribution(i, layers, patchCoord);
        cumulative[i] = sum;
    }
    float chosen = CornerNoise(key - 113) * max(1, sum);
    if (chosen >= sum)
        return NoSpecies;
    int species = 0;
    [loop] while (species + 1 < min(_AtlasSpeciesCount, AtlasMaxSpecies) && chosen >= cumulative[species])
        ++species;
    return species;
}

float TuftScale(float2 key)
{
    return 0.72 + 0.60 * CornerNoise(key + 191);
}

// Sample the colour fields once per root. A plant keeps its colour
// as it moves between rings.
Tuft GrowTuft(int species, float3 root, float scale, float2 key, float jitter, float4 ground)
{
    Tuft tuft;
    tuft.root = root;
    tuft.scale = scale;
    uint pasture = uint(round(WeatherNoise(root.xz * 0.38) * 255));
    uint clump = uint(round(WeatherNoise(root.xz * 1.27) * 255));
    uint soil = uint(round(sqrt(saturate(ground.w)) * 255));
    tuft.palette = uint(species) | (pasture << 8) | (clump << 16) | (soil << 24);
    tuft.angle = CornerNoise(key + 331) * FullTurn;
    tuft.light = ground.yz;
    tuft.light.x *= clamp(0.72 + 1.45 * ground.w, 0.70, 1.28) * (0.88 + 0.24 * jitter);
    return tuft;
}

#endif
