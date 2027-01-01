#ifndef WINDY_ATLAS_OUTPUT
#define WINDY_ATLAS_OUTPUT

// Game cameras have no URP Stop NaN, so one NaN pixel turns into a black blob through Bloom.
// Largest radiance an Atlas fragment writes. Half precision overflows to Inf at 65504.
static const float AtlasMaxRadiance = 60000;
static const uint AtlasAbsoluteMask = 0x7FFFFFFF;
static const uint AtlasAllBits = 0xFFFFFFFF;
static const uint AtlasInfinityBits = 0x7F800000;
// Squared length below which a direction counts as zero.
static const float AtlasMinimumDirectionSquared = 1e-12;

// NaN becomes black by a bit test; isnan may be removed by mobile fast-math.
float3 AtlasFinite(float3 color)
{
    uint3 bits = asuint(color) & AtlasAbsoluteMask;
    uint3 keep = uint3(bits <= AtlasInfinityBits) * AtlasAllBits;
    color = asfloat(asuint(color) & keep);
    return clamp(color, 0, AtlasMaxRadiance);
}

// Normalize with straight up for a zero or invalid vector.
float3 AtlasSafeDirection(float3 direction)
{
    uint3 bits = asuint(direction) & AtlasAbsoluteMask;
    bool3 invalid = bits >= AtlasInfinityBits;
    float lengthSquared = dot(direction, direction);
    if (any(invalid) || !(lengthSquared > AtlasMinimumDirectionSquared))
        return float3(0, 1, 0);
    return direction * rsqrt(lengthSquared);
}
#endif
