#ifndef WINDY_ATLAS_CLASSIC_GRASS_DATA
#define WINDY_ATLAS_CLASSIC_GRASS_DATA

// Tuft source of the Classic grass: a patch row of AtlasInstanceRows and the tuft map texels. Included after
// AtlasGrassInput.hlsl.
#include "../Shared/AtlasLattice.hlsl"
#include "AtlasClassicRows.hlsl"
#include "AtlasTuftMap.hlsl"

Texture2D<float4> _AtlasTufts;
Texture2D<float4> _AtlasTuftKinds;
float4 _AtlasGrassRect;
float4 _AtlasGrassRing; // Nothing, range and fade start
uint _AtlasVisibleBase;

// An instance row holds the first texel of a visible patch.
Tuft LoadTuft(uint instanceID)
{
    float2 corner = _AtlasInstanceRows[min(_AtlasVisibleBase + instanceID / PATCH_TUFTS, ATLAS_CONSTANT_ROWS - 1u)].xy;
    uint index = instanceID % PATCH_TUFTS;
    int2 texel = int2(corner) + int2(index % PATCH_CELLS, index / PATCH_CELLS);
    float4 growth = _AtlasTufts.Load(int3(texel, 0));
    Tuft tuft = (Tuft)0;
    if (growth.y <= 0)
        return tuft;

    int2 cell = int2(_AtlasTuftLattice.xy) + texel;
    float2 jitter = CellJitter(CellKey(cell, int(_AtlasTuftLattice.w)));
    float2 xz = CellRoot(cell, jitter, _AtlasTuftLattice.z);
    tuft.root = float3(xz.x, _AtlasGrassRect.w + growth.x, xz.y);
    tuft.scale = growth.y * (1 - smoothstep(_AtlasGrassRing.z, _AtlasGrassRing.y, distance(tuft.root, GetCameraPositionWS())));
    float4 kind = _AtlasTuftKinds.Load(int3(texel, 0));
    uint3 palette = uint3(round(kind.xyz * 255));
    tuft.palette = palette.x | (palette.y << 8) | (palette.z << 16);
    tuft.angle = kind.w * TWO_PI;
    tuft.light = growth.zw;
    return tuft;
}

#endif
