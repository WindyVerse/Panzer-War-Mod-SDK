#ifndef WINDY_ATLAS_LANDSCAPE
#define WINDY_ATLAS_LANDSCAPE
#include "../Shared/AtlasGroundModel.hlsl"

// dx and dy are the screen derivatives of world.xz * ToUnity.xz, so that a caller may branch around it.
float3 RegionalColor(float3 world, float range, float2 dx, float2 dy)
{
    float2 source = world.xz * float2(1, -1) + _AtlasWorld.x;
    float mapScale = 1 / (2 * _AtlasWorld.x);
    float3 overview = SAMPLE_TEXTURE2D_GRAD(_AtlasOverview, sampler_AtlasOverview, source * mapScale,
                                            dx * mapScale, dy * mapScale).rgb;
    float2 tileUv = source / _AtlasWorld.y;
    uint2 tile = uint2(clamp(floor(tileUv), 0, _AtlasWorld.z - 1));
    uint index = tile.y * uint(_AtlasWorld.z) + tile.x;
    uint slot = (tile.y % _AtlasCoverWidth) * _AtlasCoverWidth + (tile.x % _AtlasCoverWidth);
    if (LoadCoverPage(slot) != int(index))
        return overview;
    float3 cover = _AtlasCover.SampleGrad(sampler_AtlasCover, float3(tileUv - tile, slot), dx / _AtlasWorld.y,
                                          dy / _AtlasWorld.y).rgb;
    return lerp(cover, overview, smoothstep(5, 8, range / _AtlasWorld.y));
}

// Distances of the shared model are those of the native preview and of the High tier. Other tiers reach them sooner.
float DetailRange(float range)
{
    const float highDetailMeters = 68;
    return range * highDetailMeters / max(1, _AtlasSurfaceRanges.x);
}

#if defined(ATLAS_TERRAIN_LOW)
#include "AtlasLowTerrain.hlsl"
#else
#include "AtlasSoil.hlsl"
#include "AtlasMinerals.hlsl"

// Whether FieldRows changes anything: furrows off a road bank, or the band of the coarse raster, which a page whose
// texels are finer than 4 m never has and which ends at a 10 m footprint (thresholds of FieldRows).
bool UsesFieldRows(float furrows, float bank, float footprint)
{
    const float fineTexelMeters = 4;
    const float rasterEndFootprint = 10;
    bool furrowed = abs(furrows) * (1 - bank) > 0;
    bool raster = _AtlasWorld.y / _AtlasPage.z > fineTexelMeters && footprint < rasterEndFootprint;
    return furrowed || raster;
}

// The two turned copies of a soil layer cross-fade, and both are sampled inside the fade. Where the detail is faint the
// fade narrows, so most pixels sample one copy. The map's own daylight (the preview) keeps the fade of the native
// preview.
float SoilRotation(float noise, float detail)
{
    const float fullDetail = 0.5;
    const float narrowest = 8;
    float blend = smoothstep(0.12, 0.91, noise);
    if (MapLit())
        return blend;
    float sharpness = lerp(narrowest, 1, saturate(detail / fullDetail));
    return saturate((blend - 0.5) * sharpness + 0.5);
}

// Normals of the ground and of materials are in map axes until AtlasColor turns them.
// Full terrain colour: every kind except ATLAS_TERRAIN_LOW, which uses the twin in AtlasLowTerrain.hlsl.
float3 TerrainColor(float3 world, float range, GroundStamp ground, inout float3 normal,
                    inout float smoothness, inout float metal)
{
    float3 position = world * ToUnity;
    float3 dx = ddx(position), dy = ddy(position);
    float2 p = position.xz;
    float2 local = (p - _AtlasPage.xy) / _AtlasWorld.y;
    float2 uv = AtlasPageUV(local, _AtlasPage.z);
    float4 surface = SAMPLE_TEXTURE2D(_AtlasColor, sampler_AtlasColor, uv);
    float4 weights = SAMPLE_TEXTURE2D(_AtlasWeights, sampler_AtlasColor, uv);
    weights /= max(dot(weights, 1.0), 0.001);
    float4 marks = LocalContact(AtlasContactAt(local), ground);
    float footprint = max(length(dx.xz), length(dy.xz));
    // Up to four soil layers sample here. Lower tiers end them sooner.
    float detail = 1 - smoothstep(170, 950, DetailRange(range));
    // RoadShare's noise moves the share by at most 0.14, so below this mark there is no road at all.
    const float roadlessMark = 0.0061;
    // Past the regional band its colour replaces everything the road and the soil grain did to the page colour.
    float regional = smoothstep(1.35, 2.35, range / _AtlasWorld.y);
    bool pageColor = regional < 1;
    float road = marks.r > roadlessMark && pageColor ? RoadShare(marks, p) : 0;
    float furrows = (surface.a * 255 - 128) / 127;
    bool fields = UsesFieldRows(furrows, marks.g, footprint);

    // Work whose result is zero is skipped: from the air most of the ground is past the soil and the field rows.
    float2 distortion = 0;
    [branch] if (detail > 0 || fields)
        distortion = GroundDistortion(p);
    float4 coarse = weights;
    #if defined(ATLAS_DETAIL_ARRAY)
        float relief = MineralFade(range);
        coarse *= 1 - relief * _AtlasMineralMask;
    #endif
    Soil soil = (Soil)0;
    soil.grain = 1;
    [branch] if (detail > 0)
    {
        SoilCoordinates coord;
        coord.position = p + distortion * 2.75;
        coord.dx = dx.xz;
        coord.dy = dy.xz;
        coord.rotationMix = SoilRotation(WeatherNoise(AcrossWind(p) * 0.114), detail);
        // The grit under a tank's camera is finer than the preview needs.
        float nearDetail = 1 - smoothstep(0.55, 1, range / _AtlasSurfaceRanges.x);
        coord.fine = MapLit() ? 0 : nearDetail * (1 - smoothstep(0.016, 0.065, footprint));
        soil = BlendSoil(coarse, detail, coord);
    }
    normal = SafeNormalize(normal + GroundRelief(soil.slope) * (LayerRelief * detail));
    // Dry soil is matt in the daylight of the map.
    float gloss = MapLit() ? 0 : detail;
    smoothness = lerp(smoothness, saturate(soil.smoothness + 0.08 * marks.a), gloss);
    metal = soil.metal * gloss;

    float3 color = surface.rgb;
    [branch] if (pageColor)
    {
        float3 gravel = surface.rgb;
        [branch] if (road > 0)
        {
            SurfaceRecord pavement = LoadSurface(uint(dot(_AtlasLayers, _AtlasRoadLayer)));
            if (pavement.allocation.x >= 0)
                gravel = pavement.allocation.yzw;
        }
        color = RoadWear(surface.rgb, gravel, marks, road, p);
        color *= lerp(1, soil.grain, LayerContrast * detail);
    }
    [branch] if (regional > 0)
        color = lerp(color, RegionalColor(world, range, dx.xz, dy.xz), regional);

    FieldPlace place;
    place.p = p;
    place.distortion = distortion;
    place.local = local;
    place.pageMeters = _AtlasWorld.y;
    place.pageTexels = _AtlasPage.z;
    place.furrows = furrows;
    place.bank = marks.g;
    place.soil = weights.x + weights.y;
    place.footprint = footprint;
    [branch] if (fields)
    {
        float2 rows = FieldRows(place, color);
        normal = SafeNormalize(normal + float3(rows.x, 0, rows.y) * detail);
    }
    color *= TerrainWeather(p, footprint, _AtlasClimate > 0);
    // Like the soil it tints, the meadow ends sooner on lower tiers. The preview keeps the native distances.
    float meadowRange = MapLit() ? range : DetailRange(range);
    MeadowAndEarth(p, soil.meadowEarth, (1 - smoothstep(95, 190, meadowRange)) * (1 - road), color);
    #if defined(ATLAS_DETAIL_ARRAY)
        float bank = saturate(marks.g - marks.r);
        [branch] if (relief > 0)
            DesertSoil(position, dx, dy, weights, distortion, marks.b, road, bank, relief, footprint,
                       normal, color, smoothness);
        float paving = PaintedStone(dot(weights, _AtlasPaving));
        [branch] if (paving > 0 && range < PavingFadeEnd)
            PavingDetail(p, dx.xz, dy.xz, paving, AtlasPavingTint(), range, normal, color, smoothness);
    #endif
    return color;
}
#endif
#endif
