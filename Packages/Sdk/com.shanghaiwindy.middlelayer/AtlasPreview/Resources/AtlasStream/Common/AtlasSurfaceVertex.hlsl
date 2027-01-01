#ifndef WINDY_ATLAS_SURFACE_VERTEX
#define WINDY_ATLAS_SURFACE_VERTEX

#ifndef ATLAS_DATA_READY
#error "Include the data header of a pipeline (AtlasClassicData.hlsl or AtlasGpuData.hlsl) before this file."
#endif

float3 RotateProxy(float3 p, float2 axis)
{
    return float3(p.x * axis.x + p.z * axis.y, p.y, p.z * axis.x - p.x * axis.y);
}

float3 DecodeTint(uint rgba)
{
    float3 color = float3(rgba & 255, (rgba >> 8) & 255, (rgba >> 16) & 255) / 255.0;
    #if !defined(UNITY_COLORSPACE_GAMMA)
        color = SRGBToLinear(color);
    #endif
    return color;
}

float Elevation(int2 cell)
{
    int limit = int(_AtlasWorld.z * _AtlasWorld.w);
    return _AtlasHeights.Load(int3(clamp(cell, 0, limit), 0));
}

// Clip-space z that moves a vertex `rank` depth steps towards the camera along its view ray.
// The depth of perspective changes by near * dz / z^2 for a move of dz metres.
float OverlayDepthOffset(uint rank, float w)
{
    float step = min(_AtlasDepthSteps.x, _AtlasDepthSteps.y * _ProjectionParams.y / max(w * w, 1e-6));
    return AtlasDepthPull(rank * step, w);
}

// Clip-space z that moves a vertex away when its face turns from the camera. Every face draws, so the back of a thin
// wall or of the next wall at a corner would otherwise win where the depth buffer cannot tell it from the front.
float BackFaceDepthOffset(float3 world, float3 normal, float w)
{
    bool away = dot(normal, GetCameraPositionWS() - world) < 0;
    return away ? AtlasDepthPull(-_AtlasDepthSteps.z, w) : 0;
}

Varyings AtlasVertex(Attributes input, uint instanceID : SV_InstanceID)
{
    Varyings output = (Varyings)0;
    float3 position = input.position;
    float3 normal = input.normal;
    uint material = input.material;
    #if defined(ATLAS_TERRAIN)
        uint overlay = material >> OverlayShift;
        material &= MaterialMask;
    #endif
    // Opaque faces with outward normals. Plants and cutouts show both of their sides.
    bool solid = false;

    #if defined(ATLAS_MODEL) || defined(ATLAS_BUILDING)
        Placement item = LoadPlacement(instanceID);
        position = RotatePlacement(position, item.rotation) * item.scale + item.position;
        normal = RotatePlacement(normal, item.rotation);
    #endif
    #if defined(ATLAS_MODEL)
        output.localOffset = position - item.position;
        output.tint.y = PlaceSeed(item.position.xz);
        if (input.material >= FirstMaterial)
        {
            uint flags = LoadSurfaceFlags(input.material - FirstMaterial);
            solid = (flags & (PlantSurface | CutoutSurface)) == 0;
            [branch] if ((flags & PlantSurface) != 0)
                output.tint.x = AnimateCrown(item, input.position, output.tint.y, position);
        }
        float slice = item.slice * _AtlasChartScale.z - 1;
        output.chart = float3(input.lightUv * _AtlasChartScale.xy, slice);
    #elif defined(ATLAS_BUILDING)
        solid = true;
    #elif defined(ATLAS_PROXY)
        solid = true;
        Proxy proxy = LoadProxy(instanceID);
        position = proxy.centre + RotateProxy(position * proxy.halfSize, proxy.axis);
        normal = RotateProxy(normal / max(proxy.halfSize, 0.001), proxy.axis);
        output.tint = lerp(DecodeTint(proxy.baseTint), DecodeTint(proxy.topTint), input.uv.x);
    #elif defined(ATLAS_REGION)
        uint index = LoadPatch(instanceID);
        uint side = uint(_AtlasWorld.z);
        int2 tile = int2(index % side, index / side);
        int2 cell = tile * int(_AtlasWorld.w) + int2(position.xz);
        float spacing = _AtlasWorld.y / _AtlasWorld.w;
        position.xz = float2(cell) * spacing - _AtlasWorld.x;
        position.y = Elevation(cell);
        float dx = Elevation(cell - int2(1, 0)) - Elevation(cell + int2(1, 0));
        float dz = Elevation(cell - int2(0, 1)) - Elevation(cell + int2(0, 1));
        normal = float3(dx, 2 * spacing, dz);
    #endif
    output.world = position * ToUnity;
    output.normal = SafeNormalize(normal * ToUnity);
    output.uv = input.uv;
    output.material = material;
    output.clipPos = AtlasWorldToClip(output.world);
    // AtlasShadow places the vertex again without these offsets.
    #if defined(ATLAS_TERRAIN)
        output.clipPos.z += OverlayDepthOffset(overlay, output.clipPos.w);
    #else
        if (solid)
            output.clipPos.z += BackFaceDepthOffset(output.world, output.normal, output.clipPos.w);
    #endif
    return output;
}

Varyings AtlasShadow(Attributes input, uint instanceID : SV_InstanceID)
{
    Varyings output = AtlasVertex(input, instanceID);
    #if defined(_CASTING_PUNCTUAL_LIGHT_SHADOW)
        float3 light = normalize(_LightPosition - output.world);
    #else
        float3 light = _LightDirection;
    #endif
    output.clipPos = TransformWorldToHClip(ApplyShadowBias(output.world, output.normal, light));
    #if UNITY_REVERSED_Z
        output.clipPos.z = min(output.clipPos.z, output.clipPos.w * UNITY_NEAR_CLIP_VALUE);
    #else
        output.clipPos.z = max(output.clipPos.z, output.clipPos.w * UNITY_NEAR_CLIP_VALUE);
    #endif
    return output;
}

#endif
