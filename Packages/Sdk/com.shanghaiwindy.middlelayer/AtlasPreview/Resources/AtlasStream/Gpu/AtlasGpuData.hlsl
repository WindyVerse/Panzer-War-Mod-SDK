#ifndef WINDY_ATLAS_GPU_DATA
#define WINDY_ATLAS_GPU_DATA

// Rows of the surface shader, read from structured buffers through the culled
// index list. Vulkan guarantees four storage buffers per stage, so no stage of
// any shader here uses more. UnityIndirect.cginc would add the argument buffer
// only to subtract a start instance, which no Atlas draw sets.
#include "AtlasGpuPlacement.hlsl"
#include "AtlasGpuProxy.hlsl"

StructuredBuffer<uint> _AtlasVisible;
StructuredBuffer<PackedProxy> _AtlasProxies;
StructuredBuffer<SurfaceRecord> _AtlasSurfaces;
StructuredBuffer<int> _AtlasCoverPages;
// Elements in each buffer above, bound with it. Loose globals, outside UnityPerMaterial.
uint _AtlasVisibleCount;
uint _AtlasProxyCount;
uint _AtlasSurfaceCount;
uint _AtlasCoverPageCount;

uint VisibleIndex(uint instanceID)
{
    return _AtlasVisible[AtlasBufferIndex(instanceID + _AtlasVisibleBase, _AtlasVisibleCount)];
}

Placement LoadPlacement(uint instanceID) { return FetchPlacement(VisibleIndex(instanceID)); }

Proxy LoadProxy(uint instanceID)
{
    return DecodeProxy(_AtlasProxies[AtlasBufferIndex(VisibleIndex(instanceID), _AtlasProxyCount)]);
}

uint LoadPatch(uint instanceID) { return VisibleIndex(instanceID); }
SurfaceRecord LoadSurface(uint row) { return _AtlasSurfaces[AtlasBufferIndex(row, _AtlasSurfaceCount)]; }
uint LoadSurfaceFlags(uint row) { return uint(_AtlasSurfaces[AtlasBufferIndex(row, _AtlasSurfaceCount)].parameters.w); }
int LoadCoverPage(uint slot) { return _AtlasCoverPages[AtlasBufferIndex(slot, _AtlasCoverPageCount)]; }

#define ATLAS_DATA_READY

#endif
