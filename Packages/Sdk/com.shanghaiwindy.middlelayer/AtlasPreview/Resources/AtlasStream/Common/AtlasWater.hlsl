#ifndef WINDY_ATLAS_WATER
#define WINDY_ATLAS_WATER

// Inland water. Its waves are those of the native preview. A scene or the weather lights it and moves the waves. The
// pass reads neither an opaque copy nor a reflection texture: the sampler slots of a terrain page are all in use.

// The sky of the scene from its two colours, the fog at the horizon and the ambient light overhead.
float3 SceneSky(float elevation)
{
    const float clearing = 1.6;
    const float skyline = 0.3;
    const float openSky = 0.45;
    const float bankShade = 0.3;
    float3 sky = lerp(_AtlasAmbientSky.rgb, _AtlasSky.rgb, exp(-clearing * elevation));
    // Banks, trees and houses hide a part of the sky above the horizon.
    return lerp(_AtlasAmbientGround.rgb * bankShade, sky, lerp(openSky, 1, smoothstep(0, skyline, elevation)));
}

// Ripples of the last metres before the camera, and the rings of raindrops.
float2 FineRipples(float2 p, float2 drift, float range)
{
    float fade = 1 - smoothstep(0.55, 1, range / _AtlasSurfaceRanges.z);
    [branch] if (fade <= 0)
        return 0;
    float rainfall = 0;
    #if defined(_WINDY_SURFACE_WEATHER)
        rainfall = saturate(_WindyWetness.x * _WindyWetness.z);
    #endif
    return (NoisePair(p * 7.1 + drift.yx) - 0.5) * (fade * (0.029 + rainfall * 0.14));
}

float3 SceneWater(float2 p, float footprint, float3 view, float range, AtlasSunlight sun)
{
    const float strongBreeze = 7;
    const float glintStrength = 0.1;
    const float sunInBody = 0.58;
    float breeze = saturate(_AtlasWind.z / strongBreeze);
    float2 drift = _AtlasWind.xy * ToUnity.xz * (_AtlasTime * (0.075 + 0.35 * breeze));
    WaterWaves waves = RippleWater(p, drift, lerp(0.7, 1.6, breeze), footprint);
    float2 ripples = FineRipples(p, drift, range);
    float3 normal = normalize(waves.normal + float3(ripples.x, 0, ripples.y));

    float3 reflected = reflect(-view, normal);
    float3 light = AtlasAmbient(normal) + sunInBody * sun.radiance * saturate(sun.direction.y);
    float3 body = WaterBody(_AtlasWater.rgb, p, waves.swell) * light;
    float3 color = lerp(body, SceneSky(saturate(reflected.y)), WaterMirror(normal, view));
    color += sun.radiance * (glintStrength * WaterGlint(reflected, sun.direction * ToUnity));
    return color * WaterShade(sun.visibility);
}

float3 WaterRadiance(float3 world, float3 view, float range)
{
    float2 p = world.xz * ToUnity.xz;
    float2 wind = AcrossWind(p);
    float footprint = max(length(ddx(wind)), length(ddy(wind)));
    AtlasSunlight sun = AtlasSunAt(world, range, 1, 1);
    [branch] if (MapLit())
        return WaterLight(MapLight(), _AtlasWater.rgb, p, footprint, view * ToUnity, sun.visibility);
    return SceneWater(p, footprint, view * ToUnity, range, sun);
}
#endif
