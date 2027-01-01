#ifndef ATLAS_SHADING_MODEL
#define ATLAS_SHADING_MODEL

// How materials, leaves, windows, blades and water answer the daylight of the map. The native preview and the Unity
// client compile this file. PanzerWarArt owns it, in tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook
// --unity copies it to the client. It follows daylight_model and surface_model, and their axes: X east, Y up, Z south.

struct MapDaylight
{
    DaylightLook look;
    float3 sky;      // horizon colour of the map
    float ambient;   // strength of the ambient light
    float3 sun;      // unit vector towards the sun
    float direct;    // strength of the sun
};

// Codes of the surfaces in the alpha of the picture, for resolve_model. Blades are too thin for a full contact shade.
static const float SolidCode = 1;
static const float WaterCode = 0.8;

float BladeCode(float coverage)
{
    return lerp(0.12, 0.68, coverage);
}

float Fifth(float x)
{
    float square = x * x;
    return square * square * x;
}

// Share of the sun under the drifting clouds.
float CloudShade(DaylightLook look, float2 meters, float3 sun)
{
    const float cloudHeight = 1750;
    const float cloudPeriod = 2150;
    float2 p = (meters + sun.xz * (cloudHeight / max(sun.y, 0.01))) / cloudPeriod;
    p.y *= 1.65;
    float cover = 0.7 * WeatherNoise(p) + 0.3 * WeatherNoise(AcrossWind(p) * 2.13 + float2(21.3, 5.7));
    return lerp(look.clouds.x, look.clouds.y, smoothstep(0.31, 0.75, cover));
}

// Shade is the share of the sun left by casters, by the bake and by clouds. Indirect is the baked ambient light.
float3 MapIrradiance(MapDaylight day, float3 normal, float shade, float3 indirect)
{
    float facing = saturate(dot(normal, day.sun));
    float3 ambient = HemisphereLight(LowerLight(day.look), UpperLight(day.look, day.sky), normal.y)
                   + OpenShadeLight(day.look, normal.y, indirect, 1 - facing * shade)
                   + WallLight(normal.y, facing);
    float3 direct = day.look.sunlight.rgb * (day.look.sunlight.a * day.direct * facing * shade);
    return ambient * day.ambient * indirect + direct;
}

// The clear sky that windows and water reflect.
float3 MapSky(MapDaylight day, float3 direction)
{
    float facing = saturate(dot(direction, day.sun));
    float3 sky = ClearSky(day.look, day.sky, saturate(direction.y), facing);
    return HorizonTint(sky, day.sky) + SunGlow(facing);
}

float3 SurfaceLight(MapDaylight day, float3 color, float3 irradiance, float3 normal, float3 view, float smoothness,
                    float metallic, float shade)
{
    float3 between = view + day.sun;
    float facing = saturate(dot(normal, between) * rsqrt(max(dot(between, between), 1e-10)));
    float gloss = pow(facing, exp2(3 + 5 * smoothness)) * smoothness * shade;
    return color * irradiance * (1 - metallic * 0.58) + lerp(0.04, color, metallic) * gloss;
}

// Light that passes through the leaves of crowns and shrubs.
float3 LeafLight(MapDaylight day, float3 color, float3 normal, float3 view, float shade)
{
    float rim = pow(saturate(dot(-day.sun, view)), 3);
    float transfer = saturate(0.35 - dot(normal, day.sun));
    return color * float3(0.99, 1.17, 0.58) * (0.16 + shade * transfer * (0.72 + rim));
}

// How much of a blade is visible, from its width in pixels.
float BladeCoverage(float pixels)
{
    return smoothstep(0.12, 1.4, pixels);
}

// The rib of a leaf, across from its middle.
float BladeVein(float across, float coverage)
{
    float offset = abs(across);
    return 1 + coverage * (0.14 * (1 - smoothstep(0, 0.23, offset)) - 0.09 * offset);
}

// Blades curl their rim into the light, pass some of it on and stand in their own shade at the root. Height runs from
// root to tip, shade leaves out the clouds and open includes them.
float3 BladeLight(MapDaylight day, float3 color, float3 normal, float height, bool petal, float shade, float open)
{
    const float backlight = 0.32;
    const float rootAmbient = 0.76;
    float translucency = saturate(dot(-normal, day.sun)) * backlight * height;
    color *= MapIrradiance(day, normal, open, 1) + shade * translucency;
    if (petal)
        return color * 0.94;
    float3 season = lerp(float3(0.59, 0.77, 0.87), float3(1.32, 1.24, 0.93), saturate(height) * shade);
    return color * lerp(rootAmbient, 1, height) * season;
}

// Below the width of a pixel blades give way to the ground they stand on, which keeps its measured brightness.
float3 BladeGround(MapDaylight day, float3 ground, float luma, float open)
{
    ground *= clamp(luma / max(0.001, dot(ground, LumaWeights)), 0.45, 2.2);
    return ground * MapIrradiance(day, float3(0, 1, 0), open, 1);
}

float3 CoverGround(float3 ground, float3 blade, float coverage)
{
    return lerp(ground, blade, 0.21 + 0.79 * coverage);
}

// The frame and the curtain share the atlas of the pane, and only smooth glass reflects the sky. A broad reflected
// skylight crosses the upper sash first, which keeps the lower pane dark and the painted frame matt.
float3 WindowLight(MapDaylight day, float3 lit, float smoothness, float3 normal, float3 view, float3 indirect)
{
    float3 ray = reflect(-view, normal);
    float horizon = smoothstep(-0.08, 0.38, ray.y);
    float skyBand = smoothstep(-0.12, 0.21, ray.y) * (1 - smoothstep(0.24, 0.65, ray.y));
    float grazing = 1 - saturate(dot(normal, view));
    float reflectance = 0.041 + 0.054 * horizon + 0.026 * skyBand + 0.51 * Fifth(grazing);
    float3 environment = lerp(LowerLight(day.look) * day.ambient, MapSky(day, ray), horizon);
    environment *= lerp(0.36, 1, saturate(dot(indirect, LumaWeights)));
    float pane = smoothstep(0.53, 0.78, smoothness);
    return lerp(lit, lerp(lit * float3(0.76, 0.79, 0.8), environment, reflectance), pane);
}

struct WaterWaves
{
    float3 normal;
    float swell;
};

// Wind ripples in two bands that do not align. Short waves fade before the projection can turn them into a distant
// checkerboard of highlights. P is the place on the map, drift how far the wind has carried the waves and footprint the
// size of a pixel on the water.
WaterWaves RippleWater(float2 p, float2 drift, float strength, float footprint)
{
    float coarse = WeatherNoise(AcrossWind(p - drift) * float2(0.21, 0.53)) - 0.5;
    float small = WeatherNoise(AcrossWind(AcrossWind(p - 0.37 * drift)) * float2(0.73, 2.75)) - 0.5;
    float2 bands = float2(coarse, small) * (1 - smoothstep(float2(0.38, 0.08), float2(2.5, 0.47), footprint));
    float2 slope = strength * (float2(0.12, 0.05) * bands.x + float2(0.09, -0.115) * bands.y);
    WaterWaves waves;
    waves.normal = normalize(float3(slope.x, 1, slope.y));
    waves.swell = bands.x;
    return waves;
}

// Share of the sky in the water. Waves tilt away at the grazing angles at which a flat surface would be a mirror.
float WaterMirror(float3 normal, float3 view)
{
    return 0.021 + 0.72 * Fifth(1 - saturate(dot(normal, view)));
}

float WaterGlint(float3 reflected, float3 sun)
{
    return pow(saturate(dot(reflected, sun)), 138);
}

float3 WaterBody(float3 water, float2 p, float swell)
{
    return water * (0.86 + 0.28 * WeatherNoise(AcrossWind(p) * 0.036) + 0.12 * swell);
}

// Under a bridge or a wall the water keeps most of its reflected sky.
float WaterShade(float shade)
{
    return lerp(0.75, 1, shade);
}

float3 WaterLight(MapDaylight day, float3 water, float2 p, float footprint, float3 view, float shade)
{
    WaterWaves waves = RippleWater(p, 0, 1, footprint);
    float3 reflected = reflect(-view, waves.normal);
    float3 body = WaterBody(water, p, waves.swell);
    float3 color = lerp(body, MapSky(day, reflected), WaterMirror(waves.normal, view));
    return (color + float3(0.23, 0.204, 0.16) * WaterGlint(reflected, day.sun)) * WaterShade(shade);
}

#endif
