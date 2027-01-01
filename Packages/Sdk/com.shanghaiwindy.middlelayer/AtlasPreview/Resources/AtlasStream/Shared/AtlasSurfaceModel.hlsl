#ifndef ATLAS_SURFACE_MODEL
#define ATLAS_SURFACE_MODEL

// What the finishes of all surfaces have in common, for ground_model, mineral_model, paving_model, wall_model and
// foliage_model. The native preview and the Unity client compile these files. PanzerWarArt owns them, in
// tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook --unity copies them to the client. They follow
// lattice, and the includer does all texture reads.
//
// Positions and slopes are in map metres: X east, Y up, Z south. A renderer with Z to the north flips the Z of the
// returned normals.

float2 AcrossWind(float2 xy)
{
    return mul(float2x2(0.8, -0.6, 0.6, 0.8), xy);
}

// Upward normal offset of a tangent slope on flat ground.
float3 GroundRelief(float2 slope)
{
    return float3(slope.x, 0, -slope.y);
}

// More contrast inside a material without clipping pale trim or blackening leaf edges.
float3 LocalContrast(float3 color, float3 mean, float amount, float range)
{
    float contrast = amount * (1 - smoothstep(50, 180, range));
    return color * clamp(1 + contrast * (color / max(0.035, mean) - 1), 0.76, 1.21);
}

static const float SolidContrast = 0.28;
static const float PlantContrast = 0.095;

// One stable value for everything that stands at a place.
float PlaceSeed(float2 origin)
{
    return CornerNoise(floor(origin * 4));
}

#endif
