#ifndef WINDY_ATLAS_SURFACE_INPUT
#define WINDY_ATLAS_SURFACE_INPUT

// Kind aliases and the switches derived from the kind and the pipeline.
#include "AtlasSurfaceKinds.hlsl"

// Types, constants and textures of the surface shader. The data include of a
// pipeline follows and supplies LoadPlacement, LoadProxy, LoadPatch,
// LoadSurface, LoadSurfaceFlags and LoadCoverPage.

#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

#include "AtlasClipSpace.hlsl"
#include "AtlasPlacement.hlsl"
#include "AtlasProxy.hlsl"

struct SurfaceRecord
{
    float4 tintCutoff;
    float4 parameters;
    float4 allocation;
};

struct Attributes
{
    float3 position : POSITION;
    float3 normal : NORMAL;
    float2 uv : TEXCOORD0;
    uint material : TEXCOORD1;
    #if defined(ATLAS_MODEL)
        float2 lightUv : TEXCOORD2;
    #endif
};

struct Varyings
{
    float4 clipPos : SV_POSITION;
    float3 world : TEXCOORD0;
    float3 normal : TEXCOORD1;
    float2 uv : TEXCOORD2;
    nointerpolation uint material : TEXCOORD3;
    float3 tint : TEXCOORD4;
    #if defined(ATLAS_MODEL)
        float3 chart : TEXCOORD5;
        float3 localOffset : TEXCOORD6;
    #endif
};

static const uint TerrainId = 0;
static const uint WaterId = 1;
static const uint FirstMaterial = 2;
// The client stores the stacking rank of a ground overlay above the material of a page vertex
// (AtlasTerrainOverlays.cs).
static const uint OverlayShift = 24;
static const uint MaterialMask = (1u << OverlayShift) - 1;
static const uint PlantSurface = 1;
static const uint ExposedPaving = 2;
static const uint GroundSurface = 4;
// See visual/daylight.hpp. The archive owns bits 0..2. The exported table
// supplies material roles, a one-based slice in bits 11..15 and the
// auxiliary luminance selector in bit 16 (visual/daylight.hpp).
static const uint GlassSurface = 8;
static const uint MeadowSurface = 16;
static const uint EarthSurface = 32;
static const uint StoneSurface = 64;
static const uint CanopySurface = 128;
static const uint MasonrySurface = 256;
static const uint UnderstorySurface = 512;
static const uint LeafSurface = CanopySurface | UnderstorySurface;
static const uint RockSurface = 1024;
static const uint DetailShift = 11;
static const uint DetailSliceMask = 31;
static const uint LumaDetail = 1u << 16;
static const uint ArchitectureDetail = 1u << 17;
// Set by the client (AtlasSurfaces.cs) on alpha-tested materials: the highest bit that a float row keeps exact.
static const uint CutoutSurface = 1u << 23;

CBUFFER_START(UnityPerMaterial)
float4 _AtlasWorld;  // radius, tile meters, tiles per side, grid cells per tile
float4 _AtlasPage;   // source XZ, interior resolution, contact width with gutter
#include "AtlasLightingMembers.hlsl"
float4 _AtlasWater;
float4 _AtlasLayers;
float4 _AtlasPeriods;
float4 _AtlasSurfaceRanges; // Soil microdetail, tree wind, ripple distances, resident detail array
float4 _AtlasSoilChannels; // Sand, hardpan and gravel control indices, inverse bedrock metres
float4 _AtlasPaving;
float4 _AtlasRoadLayer;
float4 _AtlasMineralMask;
float4x4 _AtlasMineralMeans;
float _AtlasTime;
float _AtlasDebugView;
float _AtlasNoiseScale;
float _AtlasArchitectureReady;
float4 _AtlasHaze;
float4 _AtlasBakedStrength;
float4 _AtlasChartScale;
float4 _AtlasLightBounds;
float4 _AtlasLightTexel;
uint _AtlasVisibleBase;
uint _AtlasCoverWidth;
CBUFFER_END

// Half extents and vertical centre of the model. One mesh per draw, so it is a constant of the draw.
float4 _AtlasModelBounds;
// Fractions of the depth range: x pulls one ground overlay rank by at most y metres, z pushes a back face away.
float4 _AtlasDepthSteps;
float3 _LightDirection;
float3 _LightPosition;
Texture2D<float> _AtlasHeights;
TEXTURE2D(_AtlasOverview);
SAMPLER(sampler_AtlasOverview);
TEXTURE2D_ARRAY(_AtlasCover);
SAMPLER(sampler_AtlasCover);
TEXTURE2D_ARRAY(_AtlasBase);
SAMPLER(sampler_AtlasBase);
TEXTURE2D_ARRAY(_AtlasHybrid);
#if defined(ATLAS_DETAIL_ARRAY)
    TEXTURE2D_ARRAY(_AtlasDetail);
    TEXTURE2D_ARRAY(_AtlasArchitecture);
#endif
TEXTURE2D_ARRAY(_AtlasCutout);
SAMPLER(sampler_AtlasCutout);
TEXTURE2D_ARRAY(_AtlasCutoutHybrid);
TEXTURE2D_ARRAY(_AtlasBuildingLight);
SAMPLER(sampler_AtlasBuildingLight);

#endif
