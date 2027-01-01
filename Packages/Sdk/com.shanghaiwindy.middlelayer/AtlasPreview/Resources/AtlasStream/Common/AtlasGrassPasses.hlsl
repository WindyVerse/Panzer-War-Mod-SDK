#ifndef WINDY_ATLAS_GRASS_PASSES
#define WINDY_ATLAS_GRASS_PASSES

#include "../Shared/AtlasLattice.hlsl"
#include "AtlasMapLight.hlsl"
#include "AtlasGroundShade.hlsl"
#include "Packages/com.shanghaiwindy.middlelayer/Shader/Weather/WindySurfaceWeather.hlsl"
#include "AtlasGrassGeometry.hlsl"

TEXTURE2D(_AtlasOverview);
SAMPLER(sampler_AtlasOverview);

// The same blade under the daylight of the map. Alpha tells the resolve pass how thin it is.
half4 MapBladeColor(GrassVaryings input, float3 color, float3 normal, float3 eye, float visibility, float coverage)
{
    MapDaylight day = MapLight();
    float open = BelowClouds(day, input.world, visibility);
    bool petal = input.shape.x >= 0;
    float3 blade = BladeLight(day, color * input.lighting.x, normal * ToUnity, input.lighting.w, petal, visibility, open);
    float2 uv = (input.world.xz * ToUnity.xz + _AtlasWorld.x) / (2 * _AtlasWorld.x);
    float3 soil = SAMPLE_TEXTURE2D_LOD(_AtlasOverview, sampler_AtlasOverview, uv, 0).rgb;
    float3 ground = BladeGround(day, soil, input.shape.z, open);
    return half4(AtlasFinite(AtlasHaze(CoverGround(ground, blade, coverage), input.world, eye)), BladeCode(coverage));
}

half4 GrassColor(GrassVaryings input) : SV_Target
{
    half centre = PetalCentre(input);
    float3 eye = GetCameraPositionWS() - input.world;
    float distanceToEye = length(eye);
    float2 shade = 1;
    if (!MapLit())
        shade = GroundVisibility(SampleGroundStamp(input.world.xz), distanceToEye);
    AtlasSunlight sun = AtlasSunAt(input.world, distanceToEye, input.lighting.g, shade.g);
    half3 normal = SafeNormalize(input.normal);
    half h = input.lighting.w;
    half3 tint = input.color;
    float coverage = BladeCoverage(input.shape.y);
    if (input.shape.x < 0)
        tint *= BladeVein(input.lighting.z, coverage);
    else if (input.shape.x > 1.5)
        tint *= lerp(1, half3(1, 0.52, 0.07), centre);
    else
        tint = lerp(tint, half3(0.74, 0.294, 0.024), centre);
    #if defined(_WINDY_SURFACE_WEATHER)
        half2 snow = WindyFoliageWeatherFactors(saturate(input.lighting.r), h, input.world.xz);
        ApplyWindyFoliageWeather(tint, snow);
    #endif
    [branch] if (MapLit())
        return MapBladeColor(input, tint, normal, eye, sun.visibility, coverage);

    half3 view = SafeNormalize(eye);
    half transmission = Pow4(saturate(-dot(sun.direction, view)));
    half diffuse = saturate(dot(sun.direction, normal));
    half3 through = half3(1.12, 0.98, 0.54) * (0.46 * transmission * h);
    half rootAO = lerp(0.76, 1, h);
    half3 ambient = AtlasAmbient(normal) * min(input.lighting.r, shade.r) * rootAO;
    half3 direct = sun.radiance * (diffuse + through) * lerp(0.52, 1, h);
    if (input.shape.x < 0)
        tint *= lerp(half3(0.59, 0.77, 0.87), half3(1.32, 1.24, 0.93), h * sun.visibility);
    return half4(AtlasFinite(AtlasHaze(tint * (ambient + direct), input.world, eye)), 1);
}

half4 GrassDepth(GrassVaryings input) : SV_Target
{
    PetalCentre(input);
    return input.clipPos.z;
}

// Shadow caster vertex of the passes that cast grass shadows.
float3 _LightDirection;

GrassVaryings GrassShadowVertex(float3 ribbon : POSITION, uint instanceID : SV_InstanceID)
{
    GrassVaryings output = GrassVertex(ribbon, instanceID);
    float3 biased = ApplyShadowBias(output.world, output.normal, _LightDirection);
    output.clipPos = TransformWorldToHClip(biased);
    #if UNITY_REVERSED_Z
        output.clipPos.z = min(output.clipPos.z, output.clipPos.w * UNITY_NEAR_CLIP_VALUE);
    #else
        output.clipPos.z = max(output.clipPos.z, output.clipPos.w * UNITY_NEAR_CLIP_VALUE);
    #endif
    return output;
}

#endif
