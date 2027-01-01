#ifndef ATLAS_LATTICE
#define ATLAS_LATTICE

// The lattice of the ground plants. The native preview and the Unity client compile this file, so the same seed puts
// every tuft in the same place. PanzerWarArt owns it, in tools/scripts/atlas_native/shaders/shared, and
// AtlasDetailCook --unity copies it to the client.

// The grass distribution is keyed by signed world cell. It must not repeat
// with the small lookup table used for purely cosmetic surface variation.
uint LatticeHash(int2 cell)
{
    uint2 key = asuint(cell);
    uint hash = (key.x * 0x9e3779b9u) ^ (key.y * 0x85ebca6bu);
    hash = (hash ^ (hash >> 16)) * 0x7feb352du;
    hash = (hash ^ (hash >> 15)) * 0x846ca68bu;
    return hash ^ (hash >> 16);
}

float CornerNoise(float2 cell)
{
    const float unit24 = 1.0 / 16777216.0;
    return float(LatticeHash(int2(cell)) >> 8) * unit24;
}

// Each coarser tile elects one of its four children. Walking the same
// choices down to a single cell preserves the exact root across all rings,
// while jitter spans the entire tile instead of one fixed corner.
int2 SelectedChild(int2 origin, int childSize, int seed)
{
    uint choice = LatticeHash(origin + int2(seed, childSize));
    int2 quadrant = int2(choice & 1u, (choice >> 1) & 1u);
    return origin + quadrant * childSize;
}

int2 RepresentativeCell(int2 origin, int stride, int seed)
{
    [loop] for (int step = stride >> 1; step > 0; step >>= 1)
        origin = SelectedChild(origin, step, seed);
    return origin;
}

// Whether a tile's root also stands in the next ring. None does beyond the last ring (stride 0).
bool SelectedByParent(int2 origin, int stride, int nextStride, int seed)
{
    if (nextStride == 0)
        return false;
    if (nextStride == stride)
        return true;
    int2 parent = origin & ~(nextStride - 1);
    return all(origin == SelectedChild(parent, stride, seed));
}

float2 CellKey(int2 cell, int seed)
{
    return float2(cell + int2(seed, -seed));
}

float2 CellJitter(float2 key)
{
    return float2(CornerNoise(key), CornerNoise(key.yx + 73));
}

// The root stays inside its cell.
float2 CellRoot(int2 cell, float2 jitter, float spacing)
{
    return (float2(cell) + 0.08 + 0.84 * jitter) * spacing;
}

// Cosmetic noise over the corners. A renderer that keeps them in a table defines ATLAS_NOISE_TABLE and its own version.
#if !defined(ATLAS_NOISE_TABLE)
float WeatherNoise(float2 coord)
{
    float2 cell = floor(coord);
    float2 t = frac(coord);
    t = t * t * (3 - 2 * t);
    float a = lerp(CornerNoise(cell), CornerNoise(cell + float2(1, 0)), t.x);
    float b = lerp(CornerNoise(cell + float2(0, 1)), CornerNoise(cell + 1), t.x);
    return lerp(a, b, t.y);
}
#endif

#endif
