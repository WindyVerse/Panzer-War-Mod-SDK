#ifndef WINDY_ATLAS_MATERIAL
#define WINDY_ATLAS_MATERIAL
#include "../Shared/AtlasMineralModel.hlsl"
#include "../Shared/AtlasPavingModel.hlsl"
#include "../Shared/AtlasWallModel.hlsl"

void AtlasCutout(Varyings input)
{
    #if defined(ATLAS_MODEL) || defined(ATLAS_TERRAIN)
        if (input.material >= FirstMaterial)
        {
            SurfaceRecord surface = LoadSurface(input.material - FirstMaterial);
            if (surface.allocation.x >= 0 && surface.tintCutoff.w > 0)
            {
                float slot = surface.allocation.x;
                float4 texel = SAMPLE_TEXTURE2D_ARRAY(_AtlasCutout, sampler_AtlasCutout, input.uv, slot);
                clip(texel.a - surface.tintCutoff.w);
            }
        }
    #endif
}

half4 AtlasDepth(Varyings input) : SV_Target
{
    AtlasCutout(input);
    return input.clipPos.z;
}

half4 AtlasNormals(Varyings input) : SV_Target
{
    AtlasCutout(input);
    float3 n = SafeNormalize(input.normal);
    #if defined(_GBUFFER_NORMALS_OCT)
        float2 packed = saturate(PackNormalOctQuadEncode(n) * 0.5 + 0.5);
        n = PackFloat2To888(packed);
    #endif
    return half4(n, 0);
}

// The derivatives come from the caller: after a non-uniform discard they are undefined on GLSL ES.
float3 MappedNormal(float3 n, float2 slope, float3 dx, float3 dy, float2 du, float2 dv)
{
    float3 a = cross(dy, n);
    float3 b = cross(n, dx);
    float3 tangent = a * du.x + b * dv.x;
    float3 bitangent = a * du.y + b * dv.y;
    float scale = rsqrt(max(1e-12, max(dot(tangent, tangent), dot(bitangent, bitangent))));
    float z = sqrt(max(0.01, 1 - dot(slope, slope)));
    return SafeNormalize(n * z + scale * (tangent * slope.x - bitangent * slope.y));
}

#if defined(ATLAS_DETAIL_ARRAY)
float3 ModelDetail(float3 resident, float4 detail, uint flags)
{
    if ((flags & LumaDetail) == 0)
        return detail.rgb;
    // Chroma and coverage stay with the streamed material. A bright sign
    // stroke over a dark background needs a neutral lift at its edge.
    float target = detail.a;
    #if !defined(UNITY_COLORSPACE_GAMMA)
        target = SRGBToLinear(target);
    #endif
    float luma = dot(resident, LumaWeights);
    float chroma = min(1.35, (target + 0.015) / (luma + 0.015));
    return saturate(target + (resident - luma) * chroma);
}
#endif

#if defined(ATLAS_MODEL_LOW)
#include "AtlasLowModel.hlsl"
#else
// Full model material: every kind except ATLAS_MODEL_LOW, which uses the twin in AtlasLowModel.hlsl.
uint SampleMaterial(Varyings input, float range, inout float3 normal, out float3 color,
                    inout float smoothness, inout float metal)
{
    SurfaceRecord surface = LoadSurface(input.material - FirstMaterial);
    uint flags = uint(surface.parameters.w);
    float slot = surface.allocation.x;
    color = 0.25 * surface.tintCutoff.rgb;
    if (slot < 0)
        return flags;

    float4 texel, packed;
    [branch] if (surface.tintCutoff.w > 0)
    {
        texel = SAMPLE_TEXTURE2D_ARRAY(_AtlasCutout, sampler_AtlasCutout, input.uv, slot);
        packed = SAMPLE_TEXTURE2D_ARRAY(_AtlasCutoutHybrid, sampler_AtlasCutout, input.uv, slot);
    }
    else
    {
        texel = SAMPLE_TEXTURE2D_ARRAY(_AtlasBase, sampler_AtlasBase, input.uv, slot);
        packed = SAMPLE_TEXTURE2D_ARRAY(_AtlasHybrid, sampler_AtlasBase, input.uv, slot);
    }
    float3 p = input.world * ToUnity;
    float3 dx = ddx(p), dy = ddy(p);
    // Derivatives of the mapped normal and the detail array, taken before the discard.
    float3 worldDx = ddx(input.world), worldDy = ddy(input.world);
    float2 du = ddx(input.uv), dv = ddy(input.uv);
    clip(texel.a - surface.tintCutoff.w);
    float3 face = normal;
    float near = DetailRange(range);
    #if defined(ATLAS_DETAIL_ARRAY)
        float fade = 1 - smoothstep(44, 110, near);
        uint slice = (flags >> DetailShift) & DetailSliceMask;
        // Keep the resident alpha in sync with shadow and depth cutouts.
        bool architecture = (flags & ArchitectureDetail) != 0;
        float available = architecture ? _AtlasArchitectureReady : _AtlasSurfaceRanges.w;
        [branch] if (slice > 0 && fade * available > 0)
        {
            float4 detail;
            [branch] if (architecture)
            {
                detail = _AtlasArchitecture.SampleGrad(sampler_AtlasBase, float3(input.uv, slice - 1), du, dv);
                #if !defined(UNITY_COLORSPACE_GAMMA)
                    detail.rgb = SRGBToLinear(detail.rgb);
                #endif
            }
            else
            {
                detail = DetailColor(input.uv, slice - 1, du, dv);
            }
            texel.rgb = lerp(texel.rgb, ModelDetail(texel.rgb, detail, flags), fade);
        }
    #endif
    color = texel.rgb * surface.tintCutoff.rgb;
    normal = MappedNormal(face * ToUnity, (packed.rg * 2 - 1) * surface.parameters.x, worldDx, worldDy, du, dv) * ToUnity;
    smoothness = saturate(packed.a * surface.parameters.y);
    metal = saturate(packed.b * surface.parameters.z);
    float contrast = (flags & LeafSurface) != 0 ? PlantContrast : SolidContrast;
    color = LocalContrast(color, surface.allocation.yzw * surface.tintCutoff.rgb, contrast, range);
    #if defined(ATLAS_MODEL)
        [branch] if ((flags & MasonrySurface) != 0 && near < 96)
            AgeWall(p, input.localOffset, face, input.tint.y, near, _AtlasClimate > 0, color, smoothness);
    #endif
    #if !defined(ATLAS_TERRAIN_LOW)
        if ((flags & ExposedPaving) != 0)
            WeatherPaving(p.xz, normal.y, max(length(dx.xz), length(dy.xz)), color, smoothness);
    #endif
    #if defined(ATLAS_DETAIL_ARRAY)
        if ((flags & StoneSurface) != 0 && face.y > 0.85)
        {
            PavingDetail(p.xz, dx.xz, dy.xz, dot(_AtlasPaving, 1), surface.tintCutoff.rgb,
                         range, normal, color, smoothness);
            smoothness = min(0.24, smoothness);
        }
        #if defined(ATLAS_TERRAIN)
            [branch] if ((flags & (GroundSurface | StoneSurface)) == GroundSurface &&
                         face.y > 0.85 && any(_AtlasLayers == (input.material - FirstMaterial)) &&
                         dot(_AtlasPaving, 1) > 0 && range < PavingFadeEnd && _AtlasSurfaceRanges.w > 0)
                WornPaving(p.xz, dx.xz, dy.xz, range, normal, color, smoothness);
        #endif
        #if defined(ATLAS_TERRAIN) || defined(ATLAS_MODEL)
            float relief = MineralFade(range);
            [branch] if ((flags & (MasonrySurface | RockSurface)) != 0 && relief > 0)
            {
                bool rock = (flags & RockSurface) != 0;
                if (rock)
                    RockStrata(p, dx, dy, face, relief * StrataShare, normal, color, smoothness);
                // The pivot of a model stands for the ground below it. Rocks in a page are the ground.
                #if defined(ATLAS_MODEL)
                    float sand = DriftedSand(p.xz, input.localOffset.y, face.y, rock);
                #else
                    float sand = rock ? SettledSand(p.xz, face.y) : 0;
                #endif
                DesertDust(p, dx, dy, sand * SandFade(near), color, smoothness);
            }
        #endif
    #endif
    return flags;
}
#endif
#endif
