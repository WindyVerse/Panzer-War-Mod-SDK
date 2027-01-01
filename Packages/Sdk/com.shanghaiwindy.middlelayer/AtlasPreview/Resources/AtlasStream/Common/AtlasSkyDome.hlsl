#ifndef WINDY_ATLAS_SKY_DOME
#define WINDY_ATLAS_SKY_DOME
#include "AtlasSkylight.hlsl"
#include "AtlasOutput.hlsl"

// The sky of the native preview (SkyPS in background.hlsl), for a direction in Unity's axes. Declare _AtlasSky, the
// look and _AtlasSun (towards the sun) in UnityPerMaterial first.
TEXTURE2D(_AtlasClouds);
SAMPLER(sampler_AtlasClouds);

float3 AtlasSkyRadiance(float3 ray)
{
    float h = saturate(ray.y);
    float facing = saturate(dot(AtlasSafeDirection(_AtlasSun.xyz), ray));
    DaylightLook look = AtlasLook();
    float3 sky = ClearSky(look, _AtlasSky.rgb, h, facing);
    [branch] if (h > 0 && h < 0.96)
    {
        // The panorama is top-down and Z points south. Unity stores the first row at v=1.
        float3 place = PanoramaPlace(ray * ToUnity);
        float2 uv = float2(place.x, 1 - place.y);
        float3 a = SAMPLE_TEXTURE2D_LOD(_AtlasClouds, sampler_AtlasClouds, uv, 0).rgb;
        float3 b = SAMPLE_TEXTURE2D_LOD(_AtlasClouds, sampler_AtlasClouds, uv + float2(0.9, 0), 0).rgb;
        sky = CloudySky(look, sky, lerp(b, a, place.z), h);
    }
    return HorizonTint(sky, _AtlasSky.rgb) + SunGlow(facing);
}
#endif
