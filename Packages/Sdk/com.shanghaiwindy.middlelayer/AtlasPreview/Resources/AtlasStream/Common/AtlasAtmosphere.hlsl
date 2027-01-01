#ifndef WINDY_ATLAS_ATMOSPHERE
#define WINDY_ATLAS_ATMOSPHERE
#include "AtlasSkylight.hlsl"
#include "AtlasOutput.hlsl"

float AtlasAir(float distanceToEye)
{
    const int mapFog = -1;
    const int linearFog = 1;
    const int exponentialFog = 2;
    const int exponentialSquaredFog = 3;
    int mode = int(_AtlasFog.x);
    if (mode == mapFog)
        return exp(-AirDepth(AtlasLook(), _AtlasWater.w, GetCameraPositionWS().y, distanceToEye));
    if (mode == linearFog)
        return saturate(1 - (distanceToEye - _AtlasFog.z) * _AtlasFog.w);
    float depth = distanceToEye * _AtlasFog.y;
    if (mode == exponentialFog)
        return exp(-depth);
    if (mode == exponentialSquaredFog)
        return exp(-depth * depth);
    return 1;
}

// The coarse region covers the whole map, so only its border fades out. The scene's air model alone hides distance.
float AtlasBorder(float3 world)
{
    float inside = _AtlasWorld.x - max(abs(world.x), abs(world.z));
    return smoothstep(0, _AtlasHaze.z, inside);
}

float AtlasVisibility(float3 world, float3 eye)
{
    return AtlasBorder(world) * AtlasAir(length(eye));
}

// The daylight of the map itself (AtlasLightSource.Map) is for the editor preview. A scene or the weather replaces it.
bool MapLit()
{
    return _AtlasShadows.z < 0.5;
}

// The map's own daylight has an exposure curve, and it shows the ground up to the horizon. A game camera receives linear light for its own
// post-processing, and the scene's fog.
float3 AtlasHaze(float3 color, float3 world, float3 eye)
{
    if (!MapLit())
        return lerp(_AtlasSky.rgb, color, AtlasVisibility(world, eye));
    float3 air = AirColor(AtlasLook(), _AtlasSky.rgb, GetCameraPositionWS().y);
    return ThroughAir(ExposeDaylight(color), air, AtlasAir(length(eye)));
}

struct AtlasSunlight
{
    float3 direction;
    float3 radiance;
    float visibility;
};

float3 AtlasAmbient(float3 normal)
{
    return max(0, HemisphereLight(_AtlasAmbientGround.rgb, _AtlasAmbientSky.rgb, normal.y));
}

float4 AtlasShadowCoord(float3 world)
{
    #if defined(_MAIN_LIGHT_SHADOWS_SCREEN)
        return ComputeScreenPos(TransformWorldToHClip(world));
    #else
        return TransformWorldToShadowCoord(world);
    #endif
}

// Bake visibility only applies to the authored sun direction. Ambient
// occlusion survives a change of time, while a second shadow never multiplies
// the first one. When URP cannot draw shadows the static mask remains active.
AtlasSunlight AtlasSunAt(float3 world, float distanceToEye, float bakedVisibility, float projected)
{
    // Past the shadow distance the attenuation is exactly one, so the shadow map is only sampled inside it.
    Light primary = GetMainLight();
    #if defined(MAIN_LIGHT_CALCULATE_SHADOWS)
        [branch] if (GetMainLightShadowFade(world) < 1)
            primary = GetMainLight(AtlasShadowCoord(world), world, half4(1, 1, 1, 1));
    #endif
    bool sceneLight = _AtlasShadows.w > 0 && dot(primary.color, primary.color) > 0.0001;
    float visible = lerp(1, bakedVisibility, _AtlasShadows.x);
    float shadow = 1;
    #if defined(MAIN_LIGHT_CALCULATE_SHADOWS)
        if (sceneLight && _AtlasShadows.y > 0)
        {
            const float contactStart = 0.08;
            const float contactEnd = 0.18;
            float handoff = smoothstep(contactStart, contactEnd, distanceToEye / _AtlasShadows.y);
            // Retain a contact contribution from the bake inside cascade 0.
            const float minimumBakedContact = 0.38;
            if (!MapLit())
                visible = lerp(1, visible, lerp(minimumBakedContact, 1, handoff));
            shadow = primary.shadowAttenuation;
        }
    #endif
    AtlasSunlight result;
    result.direction = sceneLight ? primary.direction : AtlasSafeDirection(_AtlasSun.xyz);
    visible = min(visible, projected);
    float3 source = sceneLight ? primary.color : _AtlasSun.www;
    result.visibility = min(visible, shadow);
    result.radiance = source * result.visibility;
    return result;
}
#endif
