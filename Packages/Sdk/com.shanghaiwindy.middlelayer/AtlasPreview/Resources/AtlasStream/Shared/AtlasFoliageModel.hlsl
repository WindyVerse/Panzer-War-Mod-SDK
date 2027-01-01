#ifndef ATLAS_FOLIAGE_MODEL
#define ATLAS_FOLIAGE_MODEL

// Normals and colours of crowns and shrubs.
// PanzerWarArt owns this file, in tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook --unity copies it to
// the client. It follows surface_model.

float CrownClump(float3 p)
{
    return WeatherNoise(p.xz * 0.65 + p.y * float2(0.33, -0.54));
}

// Bends a leaf card towards the open side of the crown. The local tilt stays visible up close.
float3 CrownNormal(float3 normal, float3 offset, float spread)
{
    float3 outward = normalize(float3(offset.x, 0.38 * length(offset.xz) + 0.085 * offset.y + 0.0001, offset.z));
    return normalize(lerp(normal, outward, spread) + float3(0, 0.13, 0));
}

// Shrubs, reeds and crops keep the tilt of their cards and turn a little to the sky.
float3 ShrubNormal(float3 normal)
{
    return normalize(normal + float3(0, 0.28, 0));
}

float CanopySpread(float range)
{
    return 0.43 + 0.24 * smoothstep(8, 70, range);
}

// One season colour per tree, with a cool centre under the canopy.
float3 CrownTint(float3 offset, float clump, float variation)
{
    float open = smoothstep(0.08, 0.68, length(offset.xz) / max(1, offset.y) + 0.21 * clump);
    float3 season = lerp(float3(0.88, 0.98, 1.06), float3(1.14, 1.04, 0.85), variation);
    return season * lerp(float3(0.63, 0.73, 0.79), 1.10, open) * (0.84 + 0.32 * clump);
}

#endif
