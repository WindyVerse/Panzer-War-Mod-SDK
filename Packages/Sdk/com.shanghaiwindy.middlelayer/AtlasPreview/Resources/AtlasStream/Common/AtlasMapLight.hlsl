#ifndef WINDY_ATLAS_MAP_LIGHT
#define WINDY_ATLAS_MAP_LIGHT

// The daylight of the map itself, drawn with the formulas of the native preview. A scene or the weather replaces it,
// see AtlasDaylight.hlsl. Include the noise first. Directions are in Unity's axes.
#include "AtlasAtmosphere.hlsl"
#include "../Shared/AtlasSurfaceModel.hlsl"
#include "../Shared/AtlasShadingModel.hlsl"

MapDaylight MapLight()
{
    MapDaylight day;
    day.look = AtlasLook();
    day.sky = _AtlasSky.rgb;
    day.ambient = _AtlasSky.w;
    day.sun = AtlasSafeDirection(_AtlasSun.xyz) * ToUnity;
    day.direct = _AtlasSun.w;
    return day;
}

float BelowClouds(MapDaylight day, float3 world, float shade)
{
    return shade * CloudShade(day.look, world.xz * ToUnity.xz, day.sun);
}
#endif
