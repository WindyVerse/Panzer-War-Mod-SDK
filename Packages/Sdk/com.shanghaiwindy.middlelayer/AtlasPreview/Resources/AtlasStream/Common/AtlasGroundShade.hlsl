#ifndef WINDY_ATLAS_GROUND_SHADE
#define WINDY_ATLAS_GROUND_SHADE

TEXTURE2D(_AtlasGroundShade);
SAMPLER(sampler_AtlasGroundShade);

struct GroundStamp
{
    float2 attenuation;
    float2 roadAndRuts;
    float weight;
};

GroundStamp SampleGroundStamp(float2 worldXZ)
{
    GroundStamp result = (GroundStamp)0;
    float2 uv = (worldXZ - _AtlasShadeRect.xy) * _AtlasShadeRect.z;
    float2 edge = abs(uv - 0.5);
    result.weight = 1 - smoothstep(0.35, 0.50, max(edge.x, edge.y));
    if (result.weight <= 0)
        return result;

    float4 stamp = SAMPLE_TEXTURE2D_LOD(_AtlasGroundShade, sampler_AtlasGroundShade, uv, 0);
    result.attenuation = stamp.rg;
    result.roadAndRuts = stamp.ba;
    return result;
}

float4 LocalContact(float4 marks, GroundStamp stamp)
{
    // Keep the native bank and canopy masks. Only the road and wheel marks
    // are overwritten by the more precise projection near the camera.
    marks.ra = lerp(marks.ra, stamp.roadAndRuts, stamp.weight);
    return marks;
}

float2 GroundVisibility(GroundStamp stamp, float range)
{
    float2 attenuation = stamp.attenuation;
    // Leave the actual silhouette to the real-time shadow map near the eye.
    #if defined(MAIN_LIGHT_CALCULATE_SHADOWS)
        if (_AtlasShadows.y > 0)
            attenuation.y *= smoothstep(0.78, 1, range / _AtlasShadows.y);
    #endif
    return 1 - attenuation * stamp.weight;
}
#endif
