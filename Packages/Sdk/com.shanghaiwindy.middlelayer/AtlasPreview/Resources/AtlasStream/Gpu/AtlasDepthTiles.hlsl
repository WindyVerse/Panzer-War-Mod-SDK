#ifndef WINDY_ATLAS_DEPTH_TILES
#define WINDY_ATLAS_DEPTH_TILES

// Four max-depth levels per tile. The first level covers two source pixels
// along each axis. Larger footprints deliberately bypass occlusion.
#define TILE_LANES 8
#define FIRST_FOOTPRINT 2
#define LAST_FOOTPRINT 16
#define UNCOVERED_DEPTH 1.0e20

// The first level fills the left of one image. The smaller ones are stacked
// beside it, because a kernel may not read one mip while it writes another.
uint2 DepthTexel(uint2 p, uint width, uint baseWidth)
{
    return width == baseWidth ? p : p + uint2(baseWidth, baseWidth - 2 * width);
}

#endif
