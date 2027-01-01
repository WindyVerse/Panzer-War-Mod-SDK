Shader "Hidden/ShanghaiWindy/Atlas/ClassicTest"
{
    SubShader
    {
        Tags { "RenderPipeline" = "UniversalPipeline" }
        Pass
        {
            Cull Off
            ZTest Always
            ZWrite Off
            HLSLPROGRAM
            #pragma target 3.5
            #pragma only_renderers d3d11 vulkan metal gles3
            #pragma vertex TestVertex
            #pragma fragment TestFragment
            #pragma multi_compile_local _ ATLAS_TEST_UPLOADS
            #define ATLAS_PIPELINE_CLASSIC 1
            #include "../Common/AtlasSurfaceInput.hlsl"
            #include "AtlasClassicData.hlsl"
            #include "../Common/AtlasTest.hlsl"

            TestVaryings TestVertex(float3 corner : POSITION, uint instanceID : SV_InstanceID)
            {
                float4 row = _AtlasInstanceRows[_AtlasVisibleBase + instanceID];
                // Without its row an instance still lands in its own cell, in red.
                bool valid = row.y == TestMark && row.x == float(instanceID);
                return TestCell(corner.xy, float(instanceID), valid);
            }
            ENDHLSL
        }
    }
}
