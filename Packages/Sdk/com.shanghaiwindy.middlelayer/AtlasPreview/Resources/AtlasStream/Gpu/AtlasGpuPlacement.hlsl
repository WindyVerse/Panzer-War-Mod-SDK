#ifndef WINDY_ATLAS_GPU_PLACEMENT
#define WINDY_ATLAS_GPU_PLACEMENT

#include "../Common/AtlasPlacement.hlsl"

struct PlacementRecord
{
    float4 positionScale;
    uint4 rotationModelSlice;
};

StructuredBuffer<PlacementRecord> _AtlasItems;
// Elements in _AtlasItems, bound with the buffer.
uint _AtlasItemCount;

// Vulkan without robust buffer access and Metal define no result past the end
// of a buffer. An index past the last element reads the last one, and an
// unbound count reads the first.
uint AtlasBufferIndex(uint index, uint count)
{
    return min(index, max(count, 1u) - 1u);
}

uint FetchModel(uint index) { return _AtlasItems[AtlasBufferIndex(index, _AtlasItemCount)].rotationModelSlice.z; }

Placement FetchPlacement(uint index)
{
    PlacementRecord data = _AtlasItems[AtlasBufferIndex(index, _AtlasItemCount)];
    uint2 packed = data.rotationModelSlice.xy;
    int4 quaternion = asint(uint4(packed.x << 16, packed.x, packed.y << 16, packed.y)) >> 16;
    Placement item;
    item.position = data.positionScale.xyz;
    item.scale = data.positionScale.w;
    item.rotation = normalize(float4(quaternion));
    item.slice = data.rotationModelSlice.w;
    return item;
}

#endif
