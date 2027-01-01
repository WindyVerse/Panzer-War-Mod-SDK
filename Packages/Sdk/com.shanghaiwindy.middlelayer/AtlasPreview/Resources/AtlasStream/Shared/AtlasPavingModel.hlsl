#ifndef ATLAS_PAVING_MODEL
#define ATLAS_PAVING_MODEL

// Setts, asphalt and loose aggregate of roads and squares.
// PanzerWarArt owns this file, in tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook --unity copies it to
// the client. It follows surface_model.

static const float PavingFadeStart = 32;
static const float PavingFadeEnd = 80;
static const float StonePeriod = 4.65;

float PavingFade(float range)
{
    return 1 - smoothstep(PavingFadeStart, PavingFadeEnd, range);
}

// At two thirds stone the remaining soil is the bedding in the joints.
float PaintedStone(float coverage)
{
    return smoothstep(0.29, 0.70, coverage);
}

struct StoneBed
{
    float2 uv;
    float wear;
    float dust;
};

// A slow shift of the setting-out line softens the repeat.
StoneBed LayStone(float2 p)
{
    StoneBed bed;
    bed.wear = WeatherNoise(AcrossWind(p * 0.41));
    bed.dust = WeatherNoise(p * 1.23 + 31);
    bed.uv = (p + 0.095 * (float2(bed.wear, WeatherNoise(p.yx * 0.34)) - 0.5)) / StonePeriod;
    return bed;
}

// Base holds linear colour and height, data the slope. The low joints stay dark without a film of water.
void FinishStone(float2 p, StoneBed bed, float4 base, float4 data, float footprint,
                 out float3 color, out float2 slope, out float smoothness)
{
    float crown = smoothstep(0.439, 0.546, base.a);
    float grain = (WeatherNoise(p * 41) - 0.5) * (1 - smoothstep(0.008, 0.035, footprint));
    float3 stone = base.rgb * lerp(float3(0.74, 0.82, 0.93), float3(0.88, 0.91, 0.95), bed.wear);
    float3 bedding = lerp(stone * 0.31, float3(0.095, 0.082, 0.064), 0.28 + 0.33 * bed.dust);
    color = lerp(bedding, stone, crown) * (0.61 + 0.38 * bed.wear + 0.14 * bed.dust + 0.19 * grain);
    slope = (data.rg * 2 - 1) * (1.03 + 0.39 * crown);
    smoothness = 0.075 + 0.117 * crown * (1 - 0.5 * bed.dust);
}

// Loose aggregate over painted setts is wear on the same road. Returns the share of stone that shows.
float WearAggregate(float2 p, float stone, float range, inout float3 color)
{
    float erosion = smoothstep(0.025, 0.32, stone);
    color *= lerp(1, float3(0.69, 0.55, 0.46), erosion * PavingFade(range));
    return erosion * (0.67 + 0.24 * stone + 0.09 * WeatherNoise(p * 1.53));
}

// Discolouration of stone, asphalt and aggregate. It continues through intersections, whatever the trim UVs do.
void WeatherPaving(float2 p, float up, float footprint, inout float3 color, inout float smoothness)
{
    const float frostPeriod = 19;
    const float wearPeriod = 5.3;
    const float gritPeriod = 0.72;
    float frost = WeatherNoise(AcrossWind(p) / frostPeriod);
    float stain = WeatherNoise(p / wearPeriod);
    float grit = (WeatherNoise(p / gritPeriod) - 0.5) * (1 - smoothstep(0.18, 0.63, footprint));
    float exposure = smoothstep(0.24, 0.93, up);
    float wear = smoothstep(0.32, 0.82, stain * 0.55 + frost * 0.45 + grit * 0.27);
    float3 aggregate = float3(0.98, 0.98, 0.96) + grit * 0.21;
    float3 wornStone = float3(0.68, 0.68, 0.67) + 0.11 * frost;
    color *= lerp(1, lerp(aggregate, wornStone, wear), exposure);
    smoothness = lerp(smoothness, min(0.28, smoothness), exposure);
}

#endif
