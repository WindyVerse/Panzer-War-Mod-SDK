#ifndef WINDY_ATLAS_GPU_PROXY
#define WINDY_ATLAS_GPU_PROXY

#include "../Common/AtlasProxy.hlsl"

// Five naturally aligned 8-byte pairs mirror the native 40-byte record.
// float3 fields inside structured buffers would have platform-specific padding.
struct PackedProxy
{
    uint2 centreXY;
    uint2 centreZBase;
    uint2 extentXY;
    uint2 extentZTop;
    uint2 axis;
};

Proxy DecodeProxy(PackedProxy data)
{
    Proxy proxy;
    proxy.centre = asfloat(uint3(data.centreXY, data.centreZBase.x));
    proxy.baseTint = data.centreZBase.y;
    proxy.halfSize = asfloat(uint3(data.extentXY, data.extentZTop.x));
    proxy.topTint = data.extentZTop.y;
    proxy.axis = asfloat(data.axis);
    return proxy;
}

#endif
