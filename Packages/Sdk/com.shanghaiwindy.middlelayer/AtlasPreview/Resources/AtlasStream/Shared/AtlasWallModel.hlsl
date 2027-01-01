#ifndef ATLAS_WALL_MODEL
#define ATLAS_WALL_MODEL

// The weather of whole walls, over the tiles of brick and plaster.
// PanzerWarArt owns this file, in tools/scripts/atlas_native/shaders/shared, and AtlasDetailCook --unity copies it to
// the client. It follows surface_model.

struct WallPlace
{
    float3 offset;  // from the pivot of the building
    float3 face;    // geometric normal
    float broad;    // noise at the metre scale
    float grain;    // noise at the decimetre scale
    float seed;     // one value per building
};

// Rain paths, lime and salt of temperate walls in wall metres, so they continue across separate UV islands. Water
// discolours the plaster and leaves it matt.
void StreakWall(WallPlace wall, float amount, inout float3 color, inout float smoothness)
{
    float height = wall.offset.y;
    float2 tangent = float2(wall.face.z, -wall.face.x) * rsqrt(max(0.001, dot(wall.face.xz, wall.face.xz)));
    float2 flow = float2(dot(wall.offset.xz, tangent) * 3.7 + wall.seed * 31, height * 0.41);
    float wash = smoothstep(0.55, 0.91, WeatherNoise(flow)) * (0.32 + 0.68 * wall.grain);
    float chalk = smoothstep(0.44, 0.85, WeatherNoise(flow * float2(0.23, 1.65) + float2(49, 17))) * wall.broad;
    float salt = (1 - smoothstep(0.03, 0.28, abs(height - 0.28 - 0.56 * wall.broad))) * wall.grain;
    float runoff = WeatherNoise(flow * float2(3.21, 1.37) + 0.13 * wall.grain);
    float minerals = chalk * (0.54 + 0.91 * wall.grain) + 0.52 * salt;
    float3 variation = (wall.seed - 0.5) * float3(0.15, 0.12, 0.09);
    color *= 1 + amount * (variation - wash * (0.47 + runoff) * float3(0.285, 0.29, 0.265));
    color += amount * minerals * float3(0.023, 0.021, 0.016);
    smoothness *= 1 - amount * saturate(0.28 * chalk + 0.12 * wash + 0.2 * salt);
}

float UprightFace(float up)
{
    return 1 - smoothstep(0.28, 0.74, abs(up));
}

// The tile carries mortar and chips, and this the weather of the whole wall. P is the place on the map, offset the
// same place from the pivot of the building.
void AgeWall(float3 p, float3 offset, float3 face, float seed, float range, bool arid,
             inout float3 color, inout float smoothness)
{
    WallPlace wall;
    wall.offset = offset;
    wall.face = face;
    wall.broad = WeatherNoise(p.xz * 0.37 + p.y * float2(0.18, -0.3));
    wall.grain = WeatherNoise(p.xz * 5.3 + p.y * float2(2.6, 4.1));
    wall.seed = seed;
    float amount = UprightFace(face.y) * (1 - smoothstep(38, 96, range));
    color *= 1 + amount * ((wall.broad - 0.5) * 0.17 + (wall.grain - 0.5) * 0.12 * (1 - smoothstep(8, 30, range)));
    if (!arid)
    {
        StreakWall(wall, amount, color, smoothness);
        float foot = amount * (1 - smoothstep(0.04, 0.48 + 0.74 * wall.broad, offset.y));
        color *= 1 - foot * float3(0.18, 0.21, 0.24);
        smoothness *= 1 - 0.25 * foot;
    }
}

#endif
