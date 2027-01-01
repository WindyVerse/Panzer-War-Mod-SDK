#ifndef WINDY_ATLAS_CLASSIC_DATA
#define WINDY_ATLAS_CLASSIC_DATA

// OpenGL ES guarantees no storage buffer in the vertex stage. The visible rows
// arrive in constant buffers of up to 16 KB, the smallest size that every
// device binds. ConstantRowTable fills them. Integers travel as exact floats.
#include "AtlasClassicRows.hlsl"

// Four cover slots share one row.
#define COVER_SLOTS_PER_ROW 4u

CBUFFER_START(AtlasSurfaceTable)
float4 _AtlasSurfaceRows[ATLAS_CONSTANT_ROWS];
CBUFFER_END

CBUFFER_START(AtlasCoverTable)
float4 _AtlasCoverRows[ATLAS_COVER_ROWS];
CBUFFER_END

// Every read stays inside its table on every API: Vulkan and Metal define no
// result past the end, and the Classic shaders also run there as the fallback.
// The first row of a record that spans the given rows.
uint AtlasInstanceRow(uint row, uint rows)
{
    return min(row, ATLAS_CONSTANT_ROWS - rows);
}

Placement LoadPlacement(uint instanceID)
{
    uint row = AtlasInstanceRow(_AtlasVisibleBase + instanceID * PLACEMENT_ROWS, PLACEMENT_ROWS);
    float4 positionScale = _AtlasInstanceRows[row];
    float4 rotationSlice = _AtlasInstanceRows[row + 1u];
    float3 axis = rotationSlice.xyz;
    Placement item;
    item.position = positionScale.xyz;
    item.scale = positionScale.w;
    item.rotation = float4(axis, sqrt(saturate(1 - dot(axis, axis))));
    item.slice = rotationSlice.w;
    return item;
}

Proxy LoadProxy(uint instanceID)
{
    uint row = AtlasInstanceRow(_AtlasVisibleBase + instanceID * PROXY_ROWS, PROXY_ROWS);
    float4 centreBase = _AtlasInstanceRows[row];
    float4 sizeTop = _AtlasInstanceRows[row + 1u];
    Proxy proxy;
    proxy.centre = centreBase.xyz;
    proxy.baseTint = uint(centreBase.w);
    proxy.halfSize = sizeTop.xyz;
    proxy.topTint = uint(sizeTop.w);
    proxy.axis = _AtlasInstanceRows[row + 2u].xy;
    return proxy;
}

uint LoadPatch(uint instanceID) { return uint(_AtlasInstanceRows[AtlasInstanceRow(_AtlasVisibleBase + instanceID, 1u)].x); }

uint AtlasSurfaceFirstRow(uint row)
{
    // Bound the index before scaling, on every API. Adreno 750 read zeros when GLES
    // folded (material - 2) * 3 into a negative constant offset on the uniform block,
    // and Adreno shares that compiler between GLES and Vulkan.
    row = min(row, ATLAS_CONSTANT_ROWS / SURFACE_ROWS - 1u);
    return row * SURFACE_ROWS;
}

SurfaceRecord LoadSurface(uint row)
{
    uint first = AtlasSurfaceFirstRow(row);
    SurfaceRecord surface;
    surface.tintCutoff = _AtlasSurfaceRows[first];
    surface.parameters = _AtlasSurfaceRows[first + 1u];
    surface.allocation = _AtlasSurfaceRows[first + 2u];
    return surface;
}

uint LoadSurfaceFlags(uint row) { return uint(_AtlasSurfaceRows[AtlasSurfaceFirstRow(row) + 1u].w); }

// A mask picks the component, so no vector is indexed by a varying value.
int LoadCoverPage(uint slot)
{
    uint bounded = min(slot, ATLAS_COVER_ROWS * COVER_SLOTS_PER_ROW - 1u);
    float4 row = _AtlasCoverRows[bounded / COVER_SLOTS_PER_ROW];
    float4 pick = float4(uint4(0u, 1u, 2u, 3u) == bounded % COVER_SLOTS_PER_ROW);
    return int(dot(row, pick));
}

#define ATLAS_DATA_READY

#endif
