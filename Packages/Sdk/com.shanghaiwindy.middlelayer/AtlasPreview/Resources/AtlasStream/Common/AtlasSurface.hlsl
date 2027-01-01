#ifndef WINDY_ATLAS_SURFACE
#define WINDY_ATLAS_SURFACE

#ifndef ATLAS_DATA_READY
#error "Include the data header of a pipeline (AtlasClassicData.hlsl or AtlasGpuData.hlsl) before this file."
#endif

#include "AtlasGround.hlsl"
#include "AtlasGroundShade.hlsl"
#include "AtlasNoise.hlsl"
#include "AtlasMapLight.hlsl"
#include "AtlasDaylight.hlsl"
#include "AtlasWeather.hlsl"
#include "AtlasFoliage.hlsl"
#include "AtlasSurfaceVertex.hlsl"
#include "AtlasWater.hlsl"
#include "AtlasLandscape.hlsl"
#include "AtlasMaterial.hlsl"

#if defined(ATLAS_BUILDING)
    TEXTURE2D_ARRAY(_AtlasBuildingColors);
    SAMPLER(sampler_AtlasBuildingColors);
#endif

float4 AtlasBakedLight(Varyings input, float range, uint flags, GroundStamp ground, out float projected)
{
    float4 result = 1;
    projected = 1;
    #if defined(ATLAS_TERRAIN)
        bool receiver = input.material == TerrainId || (flags & (ExposedPaving | GroundSurface)) != 0;
        if (receiver)
        {
            float2 light = AtlasGroundLightAt(input.world.xz * ToUnity.xz);
            #if defined(ATLAS_DIAGNOSTICS)
                if (_AtlasDebugView == 7)
                    light = 1;
            #endif
            float2 shade = GroundVisibility(ground, range);
            light.r = min(light.r, shade.r);
            projected = shade.g;
            result = light.rrrg;
        }
    #elif defined(ATLAS_MODEL)
        #if defined(ATLAS_DIAGNOSTICS)
            if (_AtlasDebugView == 8)
                return result;
        #endif
        if (input.chart.z >= 0)
        {
            float4 light = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBuildingLight, sampler_AtlasBuildingLight,
                                                       input.chart.xy, input.chart.z, 0);
            result = lerp(1, light * float4(2, 2, 2, 1), _AtlasBakedStrength.zzzw);
        }
    #endif
    return result;
}

half4 AtlasColor(Varyings input) : SV_Target
{
    #if defined(ATLAS_DIAGNOSTICS) && (defined(ATLAS_MODEL) || defined(ATLAS_TERRAIN))
        if (_AtlasDebugView >= 1 && _AtlasDebugView <= 4 && input.material >= FirstMaterial)
        {
            if (_AtlasDebugView == 1)
                return half4(frac(float3(0.31, 0.57, 0.73) * input.material), 1);
            SurfaceRecord row = LoadSurface(input.material - FirstMaterial);
            if (_AtlasDebugView == 2)
                return half4(row.tintCutoff.rgb, 1);
            if (row.allocation.x < 0)
                return half4(1, 0, 1, 1);
            if (_AtlasDebugView == 3)
                return half4(row.allocation.yzw, 1);
            float4 raw;
            if (row.tintCutoff.w > 0)
                raw = SAMPLE_TEXTURE2D_ARRAY(_AtlasCutout, sampler_AtlasCutout, input.uv, row.allocation.x);
            else
                raw = SAMPLE_TEXTURE2D_ARRAY(_AtlasBase, sampler_AtlasBase, input.uv, row.allocation.x);
            return half4(raw.rgb, 1);
        }
        #if defined(ATLAS_TERRAIN)
            if (_AtlasDebugView == 5)
                return half4(AtlasGroundSample(input.world.xz * ToUnity.xz), 0, 1);
        #else
            if (_AtlasDebugView == 6 && input.chart.z >= 0)
                return half4(SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBuildingLight, sampler_AtlasBuildingLight,
                                                        input.chart.xy, input.chart.z, 0).rgb, 1);
        #endif
    #endif
    float3 n = SafeNormalize(input.normal);
    float3 eye = GetCameraPositionWS() - input.world;
    float range = length(eye);
    float3 view = eye / max(range, 0.001);
    float3 color = 0;
    float3 mapNormal = n * ToUnity;
    float smoothness = MapLit() ? 0 : 0.14;
    float metal = 0;
    uint flags = 0;
    GroundStamp ground = (GroundStamp)0;
    #if defined(ATLAS_PROXY)
        color = input.tint;
    #elif defined(ATLAS_BUILDING)
        color = SAMPLE_TEXTURE2D_ARRAY(_AtlasBuildingColors, sampler_AtlasBuildingColors,
                                      input.uv, input.material).rgb;
    #elif defined(ATLAS_REGION)
        float2 source = input.world.xz * ToUnity.xz;
        float2 sourceX = ddx(source);
        float2 sourceY = ddy(source);
        color = RegionalColor(input.world, range, sourceX, sourceY);
        #if !defined(ATLAS_REGION_LOW)
            float footprint = max(length(sourceX), length(sourceY));
            color *= TerrainWeather(source, footprint, _AtlasClimate > 0);
        #endif
    #elif defined(ATLAS_MODEL)
        if (input.material >= FirstMaterial)
            flags = SampleMaterial(input, range, mapNormal, color, smoothness, metal);
        else
            color = input.material == WaterId ? _AtlasWater.rgb : 0.25;
    #else
        // The preview finds contacts in its resolve pass, and the pages hold their own roads.
        if (!MapLit())
            ground = SampleGroundStamp(input.world.xz);
        if (input.material == TerrainId)
        {
            color = TerrainColor(input.world, range, ground, mapNormal, smoothness, metal);
        }
        else if (input.material == WaterId)
        {
            float3 water = WaterRadiance(input.world, view, range);
            return half4(AtlasFinite(AtlasHaze(water, input.world, eye)), MapLit() ? WaterCode : SolidCode);
        }
        else
        {
            flags = SampleMaterial(input, range, mapNormal, color, smoothness, metal);
        }
    #endif

    float projected;
    float4 baked = AtlasBakedLight(input, range, flags, ground, projected);
    bool foliage = (flags & PlantSurface) != 0;
    float crown = saturate(0.5 + 0.5 * n.y);
    #if defined(ATLAS_MODEL)
        if (foliage)
        {
            crown = input.tint.x;
            ShadePlant(input, view * ToUnity, range, flags, mapNormal, color);
        }
    #endif
    n = mapNormal * ToUnity;
    float drySmoothness = smoothness;
    AtlasSurfaceWeather(input.world, SafeNormalize(input.normal), foliage, crown, color, n, metal, smoothness, baked);
    AtlasSunlight light = AtlasSunAt(input.world, range, baked.a, projected);
    bool glass = (flags & GlassSurface) != 0;
    float3 lit;
    [branch] if (MapLit())
    {
        lit = MapSurfaceLight(input.world, color, n, view, smoothness, metal, baked, light.visibility,
                              (flags & LeafSurface) != 0, glass);
    }
    else
    {
        lit = AtlasShade(color, n, view, smoothness, metal, baked, light, foliage);
        if (glass)
            lit = AtlasWindow(lit, drySmoothness, n, view, baked.rgb);
    }
    return half4(AtlasFinite(AtlasHaze(lit, input.world, eye)), SolidCode);
}
#endif
