#ifndef WINDY_ATLAS_WEATHER
#define WINDY_ATLAS_WEATHER
#include "Packages/com.shanghaiwindy.middlelayer/Shader/Weather/WindySurfaceWeather.hlsl"

// Atlas carries a world-space normal. Extract the material's tangent-space
// slope so the game's wet film and snow flatten relief without tilting walls.
void AtlasSurfaceWeather(float3 world, float3 geometric, bool foliage, float crown,
                         inout float3 albedo, inout float3 normal, inout float metal,
                         inout float smoothness, inout float4 baked)
{
    #if defined(_WINDY_SURFACE_WEATHER)
        half3 color = albedo;
        #if defined(ATLAS_REGION) || defined(ATLAS_PROXY)
            ApplyWindyWorldWeatherAlbedo(color, saturate(geometric.y), world.xz);
        #else
            half ao = saturate(dot(baked.rgb, half3(0.2126, 0.7152, 0.0722)));
            if (foliage)
            {
                half2 coverage = WindyFoliageWeatherFactors(ao, crown, world.xz);
                ApplyWindyFoliageWeather(color, coverage);
            }
            else
            {
                half3x3 basis = GetLocalFrame(geometric);
                half3 tangentNormal = mul(basis, normal);
                half gloss = smoothness;
                half metallic = metal;
                #if defined(ATLAS_TERRAIN)
                    half originalAO = ao;
                    ApplyWindyWorldWeather(color, tangentNormal, metallic, ao, gloss, geometric, world.xz);
                    baked.rgb = max(0, baked.rgb + ao - originalAO);
                #else
                    ApplyWindyPropWeather(color, tangentNormal, gloss, geometric, world.xz);
                #endif
                smoothness = gloss;
                metal = metallic;
                normal = SafeNormalize(mul(tangentNormal, basis));
            }
        #endif
        albedo = color;
    #endif
}
#endif
