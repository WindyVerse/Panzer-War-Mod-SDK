#ifndef ATLAS_GROUND_MODEL
#define ATLAS_GROUND_MODEL

// The painted ground: soil layers, roads, fields, meadows and the weathering of open land.
// PanzerWarArt owns this file, in tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook --unity copies it to
// the client. It follows surface_model.

// Bends the repeating detail. The paint, the field boundaries and the roads keep their places.
float2 GroundDistortion(float2 p)
{
    return float2(WeatherNoise(p * 0.076), WeatherNoise(p.yx * 0.052 + 41)) - 0.5;
}

// Detail of a ground layer as a gain over its average, so the paint keeps its exposure at every distance.
float3 LayerGain(float3 color, float3 mean)
{
    return clamp(color / max(mean, 0.018), 0.27, 2.6);
}

static const float LayerRelief = 0.78;
static const float LayerContrast = 0.92;

// Marks of the corridor graph: road, road with its banks, tree foot, wheel tracks.
float RoadShare(float4 marks, float2 p)
{
    return saturate(marks.r * 1.65 - 0.15 + (WeatherNoise(p * 0.54) - 0.5) * 0.28);
}

float3 RoadWear(float3 color, float3 gravel, float4 marks, float road, float2 p)
{
    float bank = max(0, marks.g - marks.r);
    float shoulder = saturate(bank * (1.07 + 0.42 * (WeatherNoise(p * 0.9) - 0.5)));
    color *= lerp(1, float3(0.87, 0.83, 0.78), shoulder);
    color = lerp(color, gravel, 0.78 * road);
    return color * (1 + 0.21 * marks.a - 0.29 * marks.b);
}

// Seasonal streaks, soil moisture and fine tillage, or eroded shelves and pale drifts on dry ground. Everything fades
// before it becomes smaller than a pixel.
float3 TerrainWeather(float2 p, float footprint, bool arid)
{
    float2 uv = AcrossWind(p);
    float3 gain;
    if (arid)
    {
        float basin = WeatherNoise(uv * float2(0.012, 0.021));
        float drift = WeatherNoise(uv * float2(0.031, 0.16) + basin * float2(0.9, 2.7));
        float deposit = smoothstep(0.29, 0.75, 0.58 * basin + 0.42 * drift);
        float3 tint = lerp(float3(0.82, 0.78, 0.76), float3(1.15, 1.16, 1.14), deposit);
        gain = lerp(tint, 1, smoothstep(2.4, 12, footprint));
    }
    else
    {
        float elongated = WeatherNoise(uv * float2(0.082, 0.015));
        float moisture = WeatherNoise(p * 0.032);
        float variable = (elongated - 0.5) * 0.14 + (moisture - 0.5) * 0.21;
        variable *= 1 - smoothstep(13, 36, footprint);
        float fine = WeatherNoise(uv * float2(0.32, 0.081)) - 0.5;
        variable += fine * 0.21 * (1 - smoothstep(2.5, 9, footprint));
        gain = 1 + variable * float3(1.14, 1, 0.77);
    }
    return gain;
}

struct FieldPlace
{
    float2 p;
    float2 distortion;
    float2 local;      // place in the page, 0 to 1
    float pageMeters;
    float pageTexels;
    float furrows;     // signed strength, the sign gives the direction
    float bank;        // road shoulder
    float soil;        // share of unpaved layers
    float footprint;
};

// Fills the band between the coarse field raster and the repeating soil layers. The gain stays centred at one, so
// neighbouring detail levels have the same exposure. Returns the slope of the rows.
float2 FieldRows(FieldPlace field, inout float3 color)
{
    const float turn = 6.28318530718;
    const float rowWidth = 0.88;
    const float stripWidth = 6.4;
    const float fineTexelMeters = 4;
    const float coarseTexelMeters = 16;
    const float fadeBorderMeters = 32;
    float2 axis = field.furrows > 0 ? float2(1, 0) : float2(0, 1);
    float across = dot(field.p, axis) + field.distortion.x * 0.21 + WeatherNoise(field.p * 0.009) * 2;
    float furrow = sin(across * (turn / rowWidth)) * (1 - smoothstep(0.18, 0.56, field.footprint));
    float stripPhase = across * (turn / stripWidth);
    float stripFilter = 1 - smoothstep(1.35, 3.75, field.footprint);
    float row = sin(stripPhase) * stripFilter;
    float fieldMask = abs(field.furrows) * (1 - field.bank);
    color *= 1 + fieldMask * (furrow * 0.13 + row * 0.092);

    float2 edgeMeters = min(field.local, 1 - field.local) * field.pageMeters;
    float border = smoothstep(0, fadeBorderMeters, min(edgeMeters.x, edgeMeters.y));
    float coarse = smoothstep(fineTexelMeters, coarseTexelMeters, field.pageMeters / field.pageTexels);
    float unpaved = saturate(field.soil) * (1 - field.bank);
    float strength = coarse * unpaved * border * (1 - smoothstep(3, 10, field.footprint));
    color *= 1 + strength * (dot(field.distortion, float2(0.14, 0.09)) + row * fieldMask * 0.065);
    float ridge = cos(stripPhase) * stripFilter * fieldMask;
    return (field.distortion * 0.058 + axis * (ridge * 0.075)) * strength;
}

// Coverage is the share of grass and of bare earth. The roles follow material IDs, never the order of the channels.
void MeadowAndEarth(float2 p, float2 coverage, float strength, inout float3 color)
{
    [branch] if (strength > 0 && coverage.x + coverage.y > 0)
    {
        float pasture = WeatherNoise(AcrossWind(p * 0.19));
        float blades = WeatherNoise(p * 4.3);
        float3 meadow = lerp(float3(0.28, 0.54, 0.77), float3(0.98, 1.02, 1.16),
                             smoothstep(0.22, 0.83, pasture + (blades - 0.5) * 0.67));
        color *= lerp(1, meadow, saturate(coverage.x * 1.85) * strength);
        float grit = WeatherNoise(p * 1.65) * 0.46 + 0.54 * blades;
        float lane = smoothstep(0.54, 0.82, coverage.y + (grit - 0.5) * 0.13);
        float3 dust = float3(0.355, 0.275, 0.193) * (0.53 + 0.85 * grit);
        color = lerp(color, dust, lane * strength * 0.68);
    }
}

#endif
