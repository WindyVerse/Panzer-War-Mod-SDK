#ifndef WINDY_ATLAS_MINERALS
#define WINDY_ATLAS_MINERALS
#include "../Shared/AtlasMineralModel.hlsl"
#include "../Shared/AtlasPavingModel.hlsl"

#if defined(ATLAS_DETAIL_ARRAY)
// One linear array for colour/height, NormalSAO and prop albedo. Convert
// colour only. The alpha channel of a soil slice is never a cutout mask.
float4 DetailColor(float2 uv, float slice, float2 dx, float2 dy)
{
    float4 value = _AtlasDetail.SampleGrad(sampler_AtlasBase, float3(uv, slice), dx, dy);
    #if !defined(UNITY_COLORSPACE_GAMMA)
        value.rgb = SRGBToLinear(value.rgb);
    #endif
    return value;
}

float MineralFade(float range)
{
    float near = 1 - smoothstep(44, 114, DetailRange(range));
    return _AtlasSoilChannels.w > 0 ? near * _AtlasSurfaceRanges.w : 0;
}

float4 MineralMean(uint id)
{
    float4 mean = _AtlasMineralMeans[id];
    #if defined(UNITY_COLORSPACE_GAMMA)
        mean.rgb = LinearToSRGB(mean.rgb);
    #endif
    return mean;
}

// The control channels index the four ground layers. A mask picks the layer,
// so no vector is indexed by a uniform that may lie outside 0..3.
static const uint LastSoilChannel = 3u;
// The shortest repeat a layer may have, in metres. A zero period never divides.
static const float MinimumSoilPeriod = 0.001;

float SoilChannelValue(float4 values, uint channel)
{
    float4 pick = float4(uint4(0u, 1u, 2u, 3u) == min(channel, LastSoilChannel));
    return dot(values, pick);
}

float SoilPeriod(uint channel)
{
    return max(SoilChannelValue(_AtlasPeriods, channel), MinimumSoilPeriod);
}

Mineral SampleMineral(uint id, float2 p, float2 dx, float2 dy, float scale)
{
    float4 base = DetailColor(p * scale, id * 2, dx * scale, dy * scale);
    float4 sao = _AtlasDetail.SampleGrad(sampler_AtlasBase, float3(p * scale, id * 2 + 1), dx * scale, dy * scale);
    return MineralResponse(base, sao, MineralMean(id));
}

// Use the geometric face, so normal-map relief never moves the projection.
// One dominant plane keeps vertical cliffs and placed rocks within a pair
// of fetches. Gradients are taken before branching on slope or distance.
void RockStrata(float3 p, float3 dx, float3 dy, float3 face, float amount,
                inout float3 normal, inout float3 color, inout float smoothness)
{
    float3 axis = abs(face);
    bool top = axis.y >= max(axis.x, axis.z);
    float3 u = !top && axis.x > axis.z ? float3(0, 0, 1) : float3(1, 0, 0);
    float3 v = top ? float3(0, 0, 1) : float3(0, StrataStretch, 0);
    float2x3 frame = float2x3(u, v);
    Mineral stone = SampleMineral(3, mul(frame, p), mul(frame, dx), mul(frame, dy), _AtlasSoilChannels.w);
    float3 bump = u * stone.slope.x - v * stone.slope.y;
    color *= lerp(1, stone.gain * StrataTint(p), amount);
    normal = SafeNormalize(normal + (bump - face * dot(face, bump)) * amount);
    smoothness = lerp(smoothness, stone.smoothness, amount);
}

void DesertSoil(float3 p, float3 dx, float3 dy, float4 weights, float2 distortion, float canopy,
                float tracks, float verge, float fade, float footprint,
                inout float3 normal, inout float3 color, inout float smoothness)
{
    uint3 channel = uint3(_AtlasSoilChannels.xyz);
    float3 face = normal;
    float3 w = float3(SoilChannelValue(weights, channel.x), SoilChannelValue(weights, channel.y),
                      SoilChannelValue(weights, channel.z));
    float coverage = saturate(dot(w, 1));
    DesertPlace place = PlaceDesert(p.xz, distortion);
    Mineral sand = SampleMineral(0, place.sand, AcrossWind(dx.xz), AcrossWind(dy.xz), SandScale / SoilPeriod(channel.x));
    Mineral pan = SampleMineral(1, place.soil, dx.xz, dy.xz, 1 / SoilPeriod(channel.y));
    Mineral gravel = SampleMineral(2, place.soil, dx.xz, dy.xz, GravelScale / SoilPeriod(channel.z));
    w = DesertShares(w / max(coverage, 0.001), place, distortion, canopy, tracks, verge,
                     float3(sand.height, pan.height, gravel.height));
    // Cracks in the clay are drawn by the preview only.
    [branch] if (MapLit())
        ClayJoints(place.soil, footprint, DryPan(p.xz, distortion, pan.height) * w.y * (1 - tracks), pan);
    Mineral soil = MixDesert(w, place, distortion, sand, pan, gravel);
    float amount = coverage * fade;
    color *= lerp(1, soil.gain, amount);
    normal = SafeNormalize(normal + GroundRelief(soil.slope) * amount * (1 - 0.5 * tracks));
    smoothness = lerp(smoothness, soil.smoothness, amount);
    float outcrop = Outcrop(face.y, distortion) * fade;
    [branch] if (outcrop > 0)
        RockStrata(p, dx, dy, face, outcrop, normal, color, smoothness);
}

// Sand at the foot of houses and rocks, or on the slopes of a rock that is part of the ground.
void DesertDust(float3 p, float3 dx, float3 dy, float cover, inout float3 color, inout float smoothness)
{
    [branch] if (cover > 0)
    {
        const float2 lean = float2(0.53, -0.71);
        Mineral dust = SampleMineral(0, p.xz + p.y * lean, dx.xz + dx.y * lean, dy.xz + dy.y * lean,
                                     1 / SoilPeriod(uint(_AtlasSoilChannels.x)));
        CoatWithSand(dust, MineralMean(0).rgb, cover, false, color, smoothness);
    }
}

float3 AtlasPavingTint()
{
    uint layer = uint(dot(_AtlasLayers, _AtlasPaving));
    return LoadSurface(layer).tintCutoff.rgb;
}

void PavingDetail(float2 p, float2 dx, float2 dy, float weight, float3 tint, float range,
                  inout float3 normal, inout float3 color, inout float smoothness)
{
    float blend = weight * _AtlasSurfaceRanges.w * PavingFade(range);
    [branch] if (blend > 0.01)
    {
        float footprint = max(length(dx), length(dy));
        StoneBed bed = LayStone(p);
        float4 base = DetailColor(bed.uv, 0, dx / StonePeriod, dy / StonePeriod);
        float4 data = _AtlasDetail.SampleGrad(sampler_AtlasBase, float3(bed.uv, 1), dx / StonePeriod, dy / StonePeriod);
        float3 dry;
        float2 slope;
        float dryness;
        FinishStone(p, bed, base, data, footprint, dry, slope, dryness);
        color = lerp(color, dry * tint, blend);
        normal = SafeNormalize(lerp(normal, GroundRelief(slope) + float3(0, 1, 0), blend));
        smoothness = lerp(smoothness, dryness, blend);
    }
}

#if defined(ATLAS_TERRAIN)
// Wear strips on the ground page expose the same stone as the surrounding
// terrain. Only terrain draws have valid page bounds and control weights.
void WornPaving(float2 p, float2 dx, float2 dy, float range,
                inout float3 normal, inout float3 color, inout float smoothness)
{
    float2 local = (p - _AtlasPage.xy) / _AtlasWorld.y;
    float2 uv = AtlasPageUV(local, _AtlasPage.z);
    float scale = _AtlasPage.z / ((_AtlasPage.z + 2) * _AtlasWorld.y);
    float4 w = _AtlasWeights.SampleGrad(sampler_AtlasColor, uv, dx * scale, dy * scale);
    float amount = dot(w, _AtlasPaving) / max(0.001, dot(w, 1));
    float shown = WearAggregate(p, amount, range, color);
    PavingDetail(p, dx, dy, shown, AtlasPavingTint(), range, normal, color, smoothness);
}
#endif
#endif
#endif
