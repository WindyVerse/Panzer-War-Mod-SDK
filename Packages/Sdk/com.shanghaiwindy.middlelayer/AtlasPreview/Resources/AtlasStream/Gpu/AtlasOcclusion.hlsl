#ifndef WINDY_ATLAS_OCCLUSION
#define WINDY_ATLAS_OCCLUSION
#include "AtlasDepthTiles.hlsl"

Texture2D<float> _AtlasDepthLevels;
float4x4 _AtlasDepthMatrix;
float4 _AtlasDepthParams; // width, raster Y sign, silhouette guard (pixels), depth bias (m)
float4 _AtlasDepthRadius; // length of the projection's X/Y rows, near plane, reserved

float DepthAt(uint2 p, uint width, uint baseWidth)
{
    return _AtlasDepthLevels.Load(int3(DepthTexel(p, width, baseWidth), 0));
}

bool Hidden(float3 centre, float radius)
{
    float4 clip = mul(_AtlasDepthMatrix, float4(centre, 1));
    float nearDepth = clip.w - radius;
    if (nearDepth <= _AtlasDepthRadius.z)
        return false;

    // Project the sphere's containing intervals. Both depths are needed on
    // either side of the optical axis, especially for off-centre projections.
    float2 extent = radius * _AtlasDepthRadius.xy;
    float2 oriented = clip.xy * float2(1, _AtlasDepthParams.y);
    float2 low = oriented - extent;
    float2 high = oriented + extent;
    float farDepth = clip.w + radius;
    low = min(low / nearDepth, low / farDepth);
    high = max(high / nearDepth, high / farDepth);
    float2 first = (low * 0.5 + 0.5) * _AtlasDepthParams.x - _AtlasDepthParams.z;
    float2 last = (high * 0.5 + 0.5) * _AtlasDepthParams.x + _AtlasDepthParams.z;
    if (any(first < 0) || any(last >= _AtlasDepthParams.x))
        return false;

    float2 span = last - first;
    float pixels = max(span.x, span.y);
    if (pixels > LAST_FOOTPRINT)
        return false;
    uint footprint = FIRST_FOOTPRINT;
    [unroll] for (uint level = FIRST_FOOTPRINT; level < uint(LAST_FOOTPRINT); level *= 2u)
    {
        if (pixels > level)
            footprint = level * 2u;
    }
    uint2 a = uint2(first) / footprint;
    uint2 b = uint2(last) / footprint;
    uint width = uint(_AtlasDepthParams.x) / footprint;
    uint baseWidth = uint(_AtlasDepthParams.x) / FIRST_FOOTPRINT;
    float top = max(DepthAt(a, width, baseWidth), DepthAt(uint2(b.x, a.y), width, baseWidth));
    float bottom = max(DepthAt(b, width, baseWidth), DepthAt(uint2(a.x, b.y), width, baseWidth));
    // Empty pixels propagate to all parents. Every covered texel must be
    // strictly nearer than the nearest depth of the complete object.
    return max(top, bottom) + _AtlasDepthParams.w < nearDepth;
}
#endif
