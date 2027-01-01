#ifndef ATLAS_MINERAL_MODEL
#define ATLAS_MINERAL_MODEL

// Sand, hardpan, gravel and rock of dry maps, and the dust they leave on other materials.
// PanzerWarArt owns this file, in tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook --unity copies it to
// the client. It follows surface_model.

// Gain is over the painted map, never a palette of its own.
struct Mineral
{
    float3 gain;
    float2 slope;
    float height;
    float smoothness;
};

// Base holds linear colour and height, data the slope, smoothness and cavity, mean the average of base.
Mineral MineralResponse(float4 base, float4 data, float4 mean)
{
    Mineral result;
    result.height = base.a - mean.a;
    float cavity = 1 - (1 - data.a) * 0.78 + clamp(result.height, -0.3, 0.15) * 0.32;
    result.gain = clamp(base.rgb / max(mean.rgb, 0.018), 0.26, 2.45) * cavity;
    result.slope = data.rg * 2 - 1;
    result.smoothness = min(0.29, data.b);
    return result;
}

// Broken clay plates appear only in isolated, dry hardpan patches. The distance to the joint is in metres and fades
// before it shrinks below a pixel. The two nearest seeds also give the direction of the raised lip.
void ClayJoints(float2 p, float footprint, float weight, inout Mineral pan)
{
    const float plate = 0.34;
    float reach = weight * (1 - smoothstep(0.012, 0.047, footprint));
    [branch] if (reach > 0.01)
    {
        float2 cell = p / plate + pan.height * float2(0.14, -0.11);
        float2 q = frac(cell);
        float first = 8, second = 8;
        float2 a = 0, b = 0;
        [unroll] for (int j = -1; j <= 1; ++j)
        {
            [unroll] for (int i = -1; i <= 1; ++i)
            {
                uint hash = LatticeHash(int2(floor(cell)) + int2(i, j));
                float2 seed = float2(hash & 65535, hash >> 16) / 65535;
                float2 v = float2(i, j) + 0.17 + 0.66 * seed - q;
                float d = dot(v, v);
                bool closest = d < first;
                b = closest ? a : (d < second ? v : b);
                second = closest ? first : min(second, d);
                a = closest ? v : a;
                first = min(first, d);
            }
        }
        float inverse = rsqrt(max(dot(b - a, b - a), 0.001));
        float gap = 0.5 * plate * (second - first) * inverse;
        float width = 0.003 + 0.48 * footprint;
        float joint = (1 - smoothstep(0.001, width + 0.002, gap)) * (0.003 / width);
        float lip = smoothstep(0.001, 0.007, gap) * (1 - smoothstep(0.007, 0.019, gap));
        pan.gain *= 1 + reach * (0.078 * lip - 0.64 * joint);
        pan.slope += (b - a) * inverse * float2(1, -1) * (reach * lip * 0.16);
    }
}

// Where the hardpan is dry enough to crack.
float DryPan(float2 p, float2 distortion, float height)
{
    return smoothstep(0.44, 0.75, WeatherNoise(p * 0.41) + 0.17 * distortion.x - 0.42 * height);
}

static const float StrataStretch = 1.48;

float3 StrataTint(float3 p)
{
    float seam = WeatherNoise(float2(dot(p.xz, float2(0.13, -0.09)), p.y * 2.3));
    return lerp(float3(0.71, 0.59, 0.48), float3(1.09, 1.04, 0.94), seam);
}

float Outcrop(float up, float2 distortion)
{
    return 1 - smoothstep(0.64, 0.919, up + 0.08 * distortion.y);
}

// Sand over another material. Its hue is the local ground where the renderer knows it.
void CoatWithSand(Mineral dust, float3 tint, float cover, bool paved, inout float3 color, inout float smoothness)
{
    float powder = saturate(cover * (1 + dust.height * 2.45));
    color = lerp(color, tint * dust.gain, powder * (paved ? 0.69 : 0.55));
    color *= 1 - (paved ? 0 : 0.18) * cover;
    smoothness = lerp(smoothness, dust.smoothness, powder);
}

static const float SandScale = 1.46;
static const float GravelScale = 1.27;

struct DesertPlace
{
    float2 sand;  // rotated across the wind, for a texture scale of SandScale
    float2 soil;  // hardpan at scale 1 and gravel at GravelScale
    float bands;
};

DesertPlace PlaceDesert(float2 p, float2 distortion)
{
    DesertPlace place;
    float2 wind = AcrossWind(p + distortion * 0.72);
    place.bands = WeatherNoise(wind * float2(0.135, 0.44));
    place.sand = wind + float2(0.18, 0.35) * (place.bands - 0.5);
    place.soil = p + distortion * 1.38;
    return place;
}

// X sand, Y hardpan, Z gravel. Deposits cover the gravel on flats, and high pebbles emerge first.
float3 DesertShares(float3 shares, DesertPlace place, float2 distortion, float canopy, float tracks, float verge,
                    float3 heights)
{
    float fan = smoothstep(0.51, 0.85, place.bands + distortion.x * 0.31 + 0.21 * canopy);
    float scatter = (shares.x * 0.62 + shares.y * 0.38) * fan * (1 - tracks);
    float edge = verge * (0.49 + 0.51 * place.bands);
    shares = lerp(shares, float3(0, 0, 1), scatter);
    shares = lerp(shares, float3(0.46, 0.22, 0.32), edge * 0.68);
    shares = lerp(shares, float3(0.06, 0.86, 0.08), tracks);
    shares *= max(0.18, 1 + heights * float3(1.6, 2.1, 3.8));
    return shares / max(dot(shares, 1), 0.001);
}

// Colour gain, with the slope and the smoothness of the mixture.
Mineral MixDesert(float3 shares, DesertPlace place, float2 distortion, Mineral sand, Mineral pan, Mineral gravel)
{
    float ridge = smoothstep(0.26, 0.77, place.bands - 0.23 * distortion.x);
    float crust = smoothstep(-0.17, 0.03, pan.height + 0.038 * distortion.y);
    sand.gain *= lerp(float3(0.94, 0.855, 0.76), float3(1.19, 1.14, 1.065), ridge);
    pan.gain *= lerp(float3(0.59, 0.51, 0.44), float3(1.045, 1.01, 0.969), crust);
    gravel.gain *= float3(0.846, 0.825, 0.815);
    float2 ripple = mul(sand.slope, float2x2(0.8, -0.6, 0.6, 0.8)) * lerp(0.98, 1.31, ridge);
    Mineral result;
    result.gain = sand.gain * shares.x + pan.gain * shares.y + gravel.gain * shares.z;
    result.slope = ripple * shares.x + pan.slope * (shares.y * 1.32) + gravel.slope * (shares.z * 1.18);
    result.height = dot(shares, float3(sand.height, pan.height, gravel.height));
    result.smoothness = dot(shares, float3(sand.smoothness, pan.smoothness, gravel.smoothness));
    return result;
}

static const float StrataShare = 0.48;

float SandFade(float range)
{
    return 1 - smoothstep(40, 82, range);
}

// Cover of the sand on a rock that is part of the ground. It lies on slopes and ledges and slides off the cliffs.
float SettledSand(float2 p, float up)
{
    float patch = WeatherNoise(AcrossWind(p) * float2(0.77, 1.73));
    return 0.93 * smoothstep(0.34, 0.72, up + 0.24 * (patch - 0.5));
}

// Cover of the sand blown against the foot of a wall or a rock, at a height over the ground.
float DriftedSand(float2 p, float height, float up, bool rock)
{
    float patch = WeatherNoise(AcrossWind(p) * float2(0.77, 1.73));
    float rise = (0.18 + 0.62 * patch) * (rock ? 1.42 : 1);
    float foot = 1 - smoothstep(0.012, rise, abs(height));
    return foot * (rock ? 0.93 : 1 - smoothstep(0.34, 0.82, abs(up)));
}

#endif
