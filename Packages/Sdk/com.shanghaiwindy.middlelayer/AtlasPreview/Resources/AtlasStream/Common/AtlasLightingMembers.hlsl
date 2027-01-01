#ifndef WINDY_ATLAS_LIGHTING_MEMBERS
#define WINDY_ATLAS_LIGHTING_MEMBERS

// Per-camera artist lighting, selected by AtlasLighting before submission.
// Fog mode is -1 for authored air, 0 for an external pass or clear air,
// otherwise Unity FogMode. Shadow controls carry sun alignment, range,
// scene ambient selection and whether URP selected a directional light.
float4 _AtlasSun;
#include "AtlasLookMembers.hlsl"
float _AtlasClimate;
float4 _AtlasSky;
float4 _AtlasWind;
float4 _AtlasFog;
float4 _AtlasAmbientSky;
float4 _AtlasAmbientGround;
float4 _AtlasShadows;
float4 _AtlasShadeRect; // World XZ corner, inverse diameter and meters per texel
#endif
