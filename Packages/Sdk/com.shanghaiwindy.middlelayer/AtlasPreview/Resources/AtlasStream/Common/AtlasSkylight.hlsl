#ifndef WINDY_ATLAS_SKYLIGHT
#define WINDY_ATLAS_SKYLIGHT
#include "../Shared/AtlasDaylightModel.hlsl"

// Map metres have Z to the south.
static const float3 ToUnity = float3(1, 1, -1);

DaylightLook AtlasLook()
{
    DaylightLook look;
    look.ambient = _AtlasLookAmbient;
    look.bounce = _AtlasLookBounce;
    look.sunlight = _AtlasLookSunlight;
    look.horizon = _AtlasLookHorizon;
    look.sunHorizon = _AtlasLookSunHorizon;
    look.zenith = _AtlasLookZenith;
    look.air = _AtlasLookAir;
    look.dust = _AtlasLookDust;
    look.clouds = _AtlasLookClouds;
    look.wallFill = _AtlasLookWallFill;
    look.shadeFill = _AtlasLookShadeFill;
    return look;
}
#endif
