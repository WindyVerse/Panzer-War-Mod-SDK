#ifndef ATLAS_DAYLIGHT_MODEL
#define ATLAS_DAYLIGHT_MODEL

// Daylight without weather: exposure, air, sky, clouds and ambient light. The native preview, the light bake and the
// Unity client compile this file. PanzerWarArt owns it, in tools/scripts/atlas_native/shaders/shared, and
// AtlasDetailCook --unity copies it to the client. Colours are linear RGB.

// One climate of assets/atlas/streaming/daylight/surfaces.json.
struct DaylightLook
{
    float4 ambient;    // sky light on upward faces, weight over the map's sky
    float4 bounce;     // light on downward faces, gain of both
    float4 sunlight;   // tint and gain
    float4 horizon;    // away from the sun, weight over the map's sky
    float4 sunHorizon; // towards the sun, weight over the map's sky
    float4 zenith;     // colour, how fast it replaces the horizon
    float4 air;        // scattered light, weight over the map's sky
    float4 dust;       // scattered light near the ground, amount
    float4 clouds;     // sunlight between and below clouds, opacity of the panorama
    float4 wallFill;   // warm light on sheltered upright faces
    float4 shadeFill;  // warm light in occluded corners
};

static const float3 LumaWeights = float3(0.2126, 0.7152, 0.0722);

float3 OverMapSky(float4 tint, float3 mapSky)
{
    return lerp(mapSky, tint.rgb, tint.a);
}

// The same shoulder for ground, buildings, foliage and proxies.
float3 ExposeDaylight(float3 color)
{
    float3 x = max(0, color * 1.08);
    return saturate(x * (1.51 * x + 0.605) / (x * (1.5 * x + 0.83) + 0.62));
}

float DustLayer(DaylightLook look, float altitude)
{
    return look.dust.a * (1 - smoothstep(32, 340, altitude));
}

// Aerial perspective at the ground gives way to the map's long range extinction as the view rises.
float AirDepth(DaylightLook look, float density, float altitude, float range)
{
    float height = max(0, altitude);
    float layer = 1 + 16 / (1 + height * 0.028 + height * height * 0.00058);
    float dust = DustLayer(look, height) * (0.11 + 0.48 * smoothstep(80, 620, range));
    return max(0, range - 26) * density * layer * (1 + dust) / (1 + height * 0.0018);
}

float3 AirColor(DaylightLook look, float3 mapSky, float altitude)
{
    return lerp(OverMapSky(look.air, mapSky), look.dust.rgb, DustLayer(look, altitude));
}

float3 ThroughAir(float3 exposed, float3 air, float visibility)
{
    return lerp(air, exposed, pow(saturate(visibility), float3(1.05, 1, 0.93)));
}

float3 ClearSky(DaylightLook look, float3 mapSky, float elevation, float facing)
{
    float3 horizon = lerp(OverMapSky(look.horizon, mapSky), OverMapSky(look.sunHorizon, mapSky), facing * facing);
    return lerp(horizon, look.zenith.rgb, 1 - exp(-elevation * look.zenith.a));
}

// The panorama overlaps its own edges by a tenth. XY is the place of a direction with Z to the south and the first row
// at the top, Z the weight of XY against the same row 0.9 further on.
float3 PanoramaPlace(float3 direction)
{
    const float overlap = 0.1;
    float turn = frac(atan2(direction.z, direction.x) * 0.318309886 + 0.633);
    float u = turn * (1 - overlap);
    return float3(u, saturate(0.997 - asin(saturate(direction.y)) * 0.89), smoothstep(0, overlap, u));
}

// Clouds end at the horizon and below the pole, so neither shows a seam.
float3 CloudySky(DaylightLook look, float3 sky, float3 panorama, float elevation)
{
    float weight = smoothstep(0, 0.1, elevation) * (1 - smoothstep(0.75, 0.96, elevation));
    return lerp(sky, panorama * 0.98 + 0.038, weight * look.clouds.z);
}

// A pale horizon in the map softens the blue of the dome and of its reflections.
float3 HorizonTint(float3 sky, float3 mapSky)
{
    float chroma = max(mapSky.r, max(mapSky.g, mapSky.b)) - min(mapSky.r, min(mapSky.g, mapSky.b));
    return lerp(dot(sky, LumaWeights) * 0.82 + mapSky * 0.18, sky, saturate(chroma / 0.16));
}

float3 SunGlow(float facing)
{
    float halo = 0.22 * pow(facing, 10) + 0.52 * pow(facing, 180) + 0.8 * pow(facing, 1800);
    return float3(1, 0.88, 0.68) * halo;
}

// Light per unit of the map's ambient strength.
float3 UpperLight(DaylightLook look, float3 mapSky)
{
    return OverMapSky(look.ambient, mapSky) * look.bounce.a;
}

float3 LowerLight(DaylightLook look)
{
    return look.bounce.rgb * look.bounce.a;
}

float3 HemisphereLight(float3 lower, float3 upper, float up)
{
    return lerp(lower, upper, saturate(0.5 + 0.5 * up));
}

// Broad skylight wraps unlit walls while eaves and undersides stay dark. Also per unit of ambient strength.
float3 WallLight(float up, float facingSun)
{
    return float3(0.26, 0.24, 0.22) * (saturate(1 - abs(up)) * (1 - saturate(facingSun)));
}

// Warm light from brick and dry paving around a sheltered place. Keeps the baked black point.
float3 OpenShadeLight(DaylightLook look, float up, float3 indirect, float shelter)
{
    float exposure = saturate(dot(indirect, LumaWeights));
    return shelter * (look.wallFill.rgb * (1 - abs(up)) + look.shadeFill.rgb * (1 - exposure));
}

#endif
