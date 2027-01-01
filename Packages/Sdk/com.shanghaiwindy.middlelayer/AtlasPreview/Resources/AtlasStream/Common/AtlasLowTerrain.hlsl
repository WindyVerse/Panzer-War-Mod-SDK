#ifndef WINDY_ATLAS_LOW_TERRAIN
#define WINDY_ATLAS_LOW_TERRAIN

// Fade the grain to the painted page as the two strongest layers trade places.
// This keeps a single texture sample without a seam along the weight boundary.
float3 PrimarySoil(float2 p, float2 dx, float2 dy, float2 uv, float detail)
{
    float4 weights = SAMPLE_TEXTURE2D_LOD(_AtlasWeights, sampler_AtlasColor, uv, 0);
    float2 winners = max(weights.xy, weights.zw);
    float2 others = min(weights.xy, weights.zw);
    float strongest = max(winners.x, winners.y);
    float second = max(min(winners.x, winners.y), max(others.x, others.y));
    const float transition = 0.15;
    detail *= smoothstep(0, transition, strongest - second);

    uint layer = winners.x >= winners.y ? (weights.x >= weights.z ? 0u : 2u)
                                        : (weights.y >= weights.w ? 1u : 3u);
    SurfaceRecord surface = LoadSurface(uint(_AtlasLayers[layer]));
    if (surface.allocation.x < 0 || detail <= 0)
        return 1;

    float scale = rcp(max(_AtlasPeriods[layer], 0.001));
    float3 coord = float3(p * scale, surface.allocation.x);
    float3 albedo = _AtlasBase.SampleGrad(sampler_AtlasBase, coord, dx * scale, dy * scale).rgb;
    return lerp(1, LayerGain(albedo, surface.allocation.yzw), detail * LayerContrast);
}

// Terrain colour of ATLAS_TERRAIN_LOW; the twin in AtlasLandscape.hlsl serves every other kind.
float3 TerrainColor(float3 world, float range, GroundStamp ground, inout float3 normal,
                    inout float smoothness, inout float metal)
{
    float2 p = world.xz * ToUnity.xz;
    float2 dx = ddx(p), dy = ddy(p);
    float2 local = (p - _AtlasPage.xy) / _AtlasWorld.y;
    float2 uv = AtlasPageUV(local, _AtlasPage.z);
    float3 color = SAMPLE_TEXTURE2D(_AtlasColor, sampler_AtlasColor, uv).rgb;

    // Keep the authored road shoulders, canopy marks and projected tracks without procedural wear.
    float4 marks = LocalContact(AtlasContactAt(local), ground);
    float road = saturate(marks.r * 1.65 - 0.15);
    color *= lerp(1, float3(0.87, 0.83, 0.78), saturate(marks.g - marks.r));
    [branch] if (road > 0)
    {
        SurfaceRecord pavement = LoadSurface(uint(dot(_AtlasLayers, _AtlasRoadLayer)));
        if (pavement.allocation.x >= 0)
            color = lerp(color, pavement.allocation.yzw, 0.78 * road);
    }
    color *= 1 + 0.21 * marks.a - 0.29 * marks.b;

    // Only near ground needs a weight lookup. Keep the page-to-region transition of the full shader.
    float end = _AtlasSurfaceRanges.x;
    [branch] if (range < end)
    {
        float detail = (1 - smoothstep(0.55 * end, end, range)) * (1 - road);
        color *= PrimarySoil(p, dx, dy, uv, detail);
    }
    float regional = smoothstep(1.35, 2.35, range / _AtlasWorld.y);
    [branch] if (regional > 0)
        color = lerp(color, RegionalColor(world, range, dx, dy), regional);
    return color;
}

#endif
