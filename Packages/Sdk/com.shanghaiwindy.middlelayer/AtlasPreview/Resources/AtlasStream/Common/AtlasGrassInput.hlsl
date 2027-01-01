#ifndef WINDY_ATLAS_GRASS_INPUT
#define WINDY_ATLAS_GRASS_INPUT

#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
#include "AtlasClipSpace.hlsl"
#include "AtlasTuft.hlsl"

CBUFFER_START(UnityPerMaterial)
float4 _AtlasWorld;
float4 _AtlasHaze;
float4 _AtlasWater;
#include "AtlasLightingMembers.hlsl"
float4 _AtlasPlant[AtlasMaxSpecies];
float4 _AtlasTint[AtlasMaxSpecies];
float _AtlasGust;
float _AtlasTime;
float _AtlasDistant;
CBUFFER_END

#endif
