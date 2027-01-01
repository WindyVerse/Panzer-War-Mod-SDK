#ifndef WINDY_ATLAS_TUFT
#define WINDY_ATLAS_TUFT

static const int AtlasMaxSpecies = 8;
static const uint Blade = 0;
static const uint SeedHead = 1;
static const uint Broadleaf = 2;
static const uint Flower = 3;
static const uint Rush = 4;

struct Tuft
{
    float3 root;
    float scale;
    uint palette;   // species, pasture, clump and perceived brightness of the soil (one byte each)
    float angle;
    float2 light;   // indirect and direct visibility
};
#endif
