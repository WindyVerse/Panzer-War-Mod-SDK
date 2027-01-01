#ifndef WINDY_ATLAS_PLACEMENT
#define WINDY_ATLAS_PLACEMENT

// An instance as the loaders of every pipeline return it, in source space.
struct Placement
{
    float3 position;
    float scale;
    float4 rotation;
    float slice; // Layer of the building light chart plus one, 0 without a chart
};

float3 RotatePlacement(float3 v, float4 q)
{
    return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

#endif
