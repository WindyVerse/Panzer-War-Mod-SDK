#ifndef WINDY_ATLAS_SOIL
#define WINDY_ATLAS_SOIL
#include "../Shared/AtlasGroundModel.hlsl"

// All material layers use the same registered coordinates, only the repeating
// detail is rotated and distorted. Explicit gradients keep mips continuous.
struct SoilCoordinates
{
    float2 position;
    float2 dx;
    float2 dy;
    float rotationMix;
    float fine;
};

struct Soil
{
    float3 grain;
    float2 meadowEarth;
    float2 slope;
    float smoothness;
    float metal;
};

Soil LayerDetail(uint layer, SoilCoordinates coord, float weight)
{
    const float2x2 turn = float2x2(0.8, -0.6, 0.6, 0.8);
    const float scale = 0.79;
    const float2 phase = float2(0.23, 0.62);
    Soil result = (Soil)0;
    result.grain = 1;
    SurfaceRecord material = LoadSurface(uint(_AtlasLayers[layer]));
    uint flags = uint(material.parameters.w);
    result.meadowEarth = float2((flags & MeadowSurface) != 0, (flags & EarthSurface) != 0);
    float slice = material.allocation.x;
    if (slice < 0)
        return result;

    float inverse = rcp(max(_AtlasPeriods[layer], 0.001));
    float2 uv = coord.position * inverse;
    float2 dx = coord.dx * inverse;
    float2 dy = coord.dy * inverse;
    float2 alt = mul(turn, uv) * scale + phase;
    float2 altX = mul(turn, dx) * scale;
    float2 altY = mul(turn, dy) * scale;
    float blend = coord.rotationMix;
    float3 a = 0;
    float3 b = 0;
    float4 packedA = 0;
    float4 packedB = 0;
    [branch] if (blend < 1)
    {
        a = _AtlasBase.SampleGrad(sampler_AtlasBase, float3(uv, slice), dx, dy).rgb;
        packedA = _AtlasHybrid.SampleGrad(sampler_AtlasBase, float3(uv, slice), dx, dy);
    }
    [branch] if (blend > 0)
    {
        b = _AtlasBase.SampleGrad(sampler_AtlasBase, float3(alt, slice), altX, altY).rgb;
        packedB = _AtlasHybrid.SampleGrad(sampler_AtlasBase, float3(alt, slice), altX, altY);
    }
    float2 n = packedA.rg * 2 - 1;
    float2 t = packedB.rg * 2 - 1;
    float3 mean = material.allocation.yzw;
    result.grain = LayerGain(lerp(a, b, blend), mean);
    result.slope = lerp(n, mul(t, turn), blend);
    float2 response = lerp(packedA.ab, packedB.ab, blend);

    // Only one of the four normalized weights can exceed one half. This
    // bounds near-field microdetail to one extra base/Hybrid pair per pixel.
    const float fineFrequency = 3.73;
    float fine = coord.fine * smoothstep(0.5, 0.82, weight);
    [branch] if (fine > 0)
    {
        float3 stoneUv = float3(alt * fineFrequency, slice);
        float2 sx = altX * fineFrequency;
        float2 sy = altY * fineFrequency;
        float3 texel = _AtlasBase.SampleGrad(sampler_AtlasBase, stoneUv, sx, sy).rgb;
        float4 packed = _AtlasHybrid.SampleGrad(sampler_AtlasBase, stoneUv, sx, sy);
        result.grain *= lerp(1, LayerGain(texel, mean), 0.78 * fine);
        result.slope += mul(packed.rg * 2 - 1, turn) * (0.86 * fine);
        response = lerp(response, packed.ab, 0.39 * fine);
    }

    result.smoothness = saturate(response.x * material.parameters.y);
    result.metal = saturate(response.y * material.parameters.z);
    return result;
}

Soil BlendSoil(float4 weights, float detail, SoilCoordinates coord)
{
    const uint layerCount = 4;
    const float negligibleWeight = 0.012;
    Soil result = (Soil)0;
    result.grain = 1;
    [loop] for (uint layer = 0; layer < layerCount; ++layer)
    {
        float weight = weights[layer];
        [branch] if (weight * detail > negligibleWeight)
        {
            Soil component = LayerDetail(layer, coord, weight);
            result.meadowEarth += weight * component.meadowEarth;
            result.grain += weight * (component.grain - 1);
            result.slope += weight * component.slope;
            result.smoothness += weight * component.smoothness;
            result.metal += weight * component.metal;
        }
    }
    return result;
}

#endif
