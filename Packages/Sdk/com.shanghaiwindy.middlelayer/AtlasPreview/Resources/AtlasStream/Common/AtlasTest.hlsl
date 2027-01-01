#ifndef WINDY_ATLAS_TEST
#define WINDY_ATLAS_TEST

#ifndef ATLAS_DATA_READY
#error "Include the data header of a pipeline (AtlasClassicData.hlsl or AtlasGpuData.hlsl) before this file."
#endif

static const float TestMark = 1234;
static const float TestHeight = 0.25;

struct TestVaryings
{
    float4 clipPos : SV_POSITION;
    nointerpolation float2 state : TEXCOORD0;
};

TestVaryings TestCell(float2 corner, float cell, bool valid)
{
    TestVaryings output;
    #if defined(ATLAS_TEST_UPLOADS)
        const float width = 0.25;
    #else
        const float width = 0.5;
    #endif
    output.clipPos = float4((cell + corner.x) * width - 1, corner.y * 2 - 1, 0.5, 1);
    float height = _AtlasHeights.Load(int3(int(cell), 0, 0));
    if (cell == 1)
        valid = valid && abs(height - TestHeight) < 0.001;
    output.state = float2(cell, valid ? 1 : 0);
    return output;
}

#if defined(ATLAS_TEST_UPLOADS)
TEXTURE2D(_AtlasGroundLight);
SAMPLER(sampler_AtlasGroundLight);

bool TestGround(float y, float2 expected)
{
    float2 value = SAMPLE_TEXTURE2D_LOD(_AtlasGroundLight, sampler_AtlasGroundLight, float2(0.5, y), 0).rg;
    return all(abs(value - expected) < 0.02);
}

bool TestUpload(uint cell)
{
    const float2 uv = float2(0.5, 0.5);
    if (cell == 2)
    {
        float3 base = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBase, sampler_AtlasBase, uv, 1, 0).rgb;
        float3 moved = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBase, sampler_AtlasBase, uv, 2, 0).rgb;
        float3 mip = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBase, sampler_AtlasBase, uv, 1, 1).rgb;
        float4 cutout = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasCutout, sampler_AtlasCutout, uv, 1, 0);
        float4 packed = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasHybrid, sampler_AtlasBase, uv, 1, 0);
        #if defined(UNITY_COLORSPACE_GAMMA)
            const float mid = 0.5;
        #else
            const float mid = 0.216;
        #endif
        return all(abs(base - float3(0, 1, 0)) < 0.04) && all(abs(moved - float3(1, 0, 0)) < 0.04)
            && all(abs(mip - float3(0, 0, 1)) < 0.04) && all(abs(cutout - float4(1, 0, mid, 0.5)) < 0.04)
            && all(abs(packed - float4(0, 0, 1, 0.5)) < 0.04);
    }
    if (cell == 3 || cell == 4)
    {
        SurfaceRecord surface = LoadSurface(cell - 2);
        if (cell == 3)
            return all(surface.tintCutoff == float4(0.25, 1, 0.5, 0)) && surface.parameters.w == TestMark
                && all(surface.allocation == float4(2, 0.25, 0.5, 1));
        float3 color = SAMPLE_TEXTURE2D_ARRAY(_AtlasBase, sampler_AtlasBase, uv, surface.allocation.x).rgb;
        return all(abs(color * surface.tintCutoff.rgb - float3(0, 0.5, 0)) < 0.04);
    }
    if (cell == 5)
        return TestGround(0.3, float2(1, 0)) && TestGround(0.5, float2(0, 1)) &&
               TestGround(0.9, float2(0.25, 0.75));
    if (cell == 6)
    {
        float4 light = SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBuildingLight, sampler_AtlasBuildingLight, uv, 1, 0);
        return all(abs(light - float4(1, 0, 1, 0.5)) < 0.04);
    }
    return true;
}
#endif

half4 TestFragment(TestVaryings input) : SV_Target
{
    bool valid = input.state.y > 0;
    #if defined(ATLAS_TEST_UPLOADS)
        valid = valid && TestUpload(uint(input.state.x));
    #else
        if (input.state.x == 2)
            valid = valid && SAMPLE_TEXTURE2D_ARRAY_LOD(_AtlasBase, sampler_AtlasBase, float2(0.5, 0.5), 1, 0).g > 0.8;
    #endif
    return valid ? half4(0, 1, 0, 1) : half4(1, 0, 0, 1);
}
#endif
