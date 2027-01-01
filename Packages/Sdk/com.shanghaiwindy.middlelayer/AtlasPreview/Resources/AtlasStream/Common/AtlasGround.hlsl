#ifndef WINDY_ATLAS_GROUND
#define WINDY_ATLAS_GROUND

TEXTURE2D(_AtlasColor);
SAMPLER(sampler_AtlasColor);
TEXTURE2D(_AtlasWeights);
TEXTURE2D(_AtlasContact);
TEXTURE2D(_AtlasGroundLight);

float2 AtlasPageUV(float2 local, float interior)
{
    return (local * interior + 1) / (interior + 2);
}

float4 AtlasContactAt(float2 local)
{
    if (_AtlasPage.w <= 2)
        return 0;
    float2 uv = AtlasPageUV(local, _AtlasPage.w - 2);
    return SAMPLE_TEXTURE2D(_AtlasContact, sampler_AtlasColor, uv);
}

// Input is south-positive source XZ. Each cropped bake includes a 1px gutter.
// Outside its authored bounds, no edge texel is projected across the outskirts.
float2 AtlasGroundSample(float2 meters)
{
    if (_AtlasLightTexel.x <= 0)
        return 1;
    float2 local = (meters - _AtlasLightBounds.xy) / _AtlasLightBounds.zw;
    if (any(local < 0) || any(local > 1))
        return 1;
    float2 uv = local * (1 - 2 * _AtlasLightTexel.xy) + _AtlasLightTexel.xy;
    return SAMPLE_TEXTURE2D_LOD(_AtlasGroundLight, sampler_AtlasColor, uv, 0).rg;
}

float2 AtlasGroundLightAt(float2 meters)
{
    float2 light = AtlasGroundSample(meters);
    return lerp(1, light, _AtlasBakedStrength.xy);
}
#endif
