#ifndef WINDY_ATLAS_FOLIAGE
#define WINDY_ATLAS_FOLIAGE
#include "../Shared/AtlasFoliageModel.hlsl"

// Use local height so a tilted placement keeps the same stiffness profile.
// Moving the vertex before projecting it keeps the depth and shadow passes
// registered with the colour pass.
float AnimateCrown(Placement item, float3 local, float variant, inout float3 position)
{
    float4 bounds = _AtlasModelBounds;
    float height = max(0.01, 2 * bounds.y);
    float crown = saturate(0.5 + (local.y - bounds.w) / height);
    float2 root = item.position.xz * ToUnity.xz;
    float2 eyeDelta = GetCameraPositionWS().xz - root;
    float limit2 = _AtlasSurfaceRanges.y * _AtlasSurfaceRanges.y;
    float motion = 1 - smoothstep(0.36 * limit2, limit2, dot(eyeDelta, eyeDelta));
    float shelter = smoothstep(0.05, 0.96, crown);

    [branch] if (motion > 0 && _AtlasWind.z > 0)
    {
        const float maxOffsetMeters = 0.21;
        const float canopyFlex = 0.022;
        const float galeSpeed = 11;
        float speed = saturate(_AtlasWind.z / galeSpeed);
        float travel = _AtlasTime * lerp(0.62, 1.94, speed);
        float phase = dot(root, _AtlasWind.xy) * 0.19 - travel;
        float bend = 0.27 + 0.48 * sin(phase + variant);
        float flutter = sin(phase * 3.2 + local.x + local.z + variant * TWO_PI);
        float amplitude = min(maxOffsetMeters, height * item.scale * canopyFlex);
        float sway = (bend + 0.22 * flutter) * amplitude * sqrt(speed) * shelter * motion;
        position.xz += _AtlasWind.xy * ToUnity.xz * sway;
    }

    return crown;
}

// Turns the cards to the viewer, then towards the open side of the crown or to the sky.
void ShadePlant(Varyings input, float3 view, float range, uint flags, inout float3 normal, inout float3 color)
{
    #if defined(ATLAS_MODEL)
        if (dot(normal, view) < 0)
            normal = -normal;
        if ((flags & CanopySurface) != 0)
        {
            normal = CrownNormal(normal, input.localOffset, CanopySpread(range));
            color *= CrownTint(input.localOffset, CrownClump(input.world * ToUnity), input.tint.y);
        }
        else if ((flags & UnderstorySurface) != 0)
        {
            normal = ShrubNormal(normal);
        }
    #endif
}

#endif
