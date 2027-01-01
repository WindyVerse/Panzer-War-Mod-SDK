#ifndef WINDY_ATLAS_CLASSIC_ROWS
#define WINDY_ATLAS_CLASSIC_ROWS

// Must match ConstantRowTable.MaxRows and the rows that AtlasClassicPlacementStore,
// AtlasClassicProxies and AtlasClassicTables write per record.
#define ATLAS_CONSTANT_ROWS 1023
#define ATLAS_COVER_ROWS 64
#define PLACEMENT_ROWS 2u
#define PROXY_ROWS 3u
#define SURFACE_ROWS 3u

CBUFFER_START(AtlasInstanceTable)
float4 _AtlasInstanceRows[ATLAS_CONSTANT_ROWS];
CBUFFER_END

#endif
