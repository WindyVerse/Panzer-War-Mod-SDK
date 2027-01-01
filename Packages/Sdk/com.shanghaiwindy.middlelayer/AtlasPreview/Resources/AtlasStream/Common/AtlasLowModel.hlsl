#ifndef WINDY_ATLAS_LOW_MODEL
#define WINDY_ATLAS_LOW_MODEL

// The model material of the mobile Low and Middle presets: the tinted colour sample and the cutout. The geometric
// normal, the fallback smoothness of a missing slice and the shared lighting stay. No mapped normal, local contrast,
// wall ageing, paving weather or detail array. Only glazing reads its Hybrid texel, so that frames and curtains keep
// their own light and only the panes reflect the sky.
// Model material of ATLAS_MODEL_LOW; the twin in AtlasMaterial.hlsl serves every other kind.
uint SampleMaterial(Varyings input, float range, inout float3 normal, out float3 color,
                    inout float smoothness, inout float metal)
{
    SurfaceRecord surface = LoadSurface(input.material - FirstMaterial);
    uint flags = uint(surface.parameters.w);
    float slot = surface.allocation.x;
    color = 0.25 * surface.tintCutoff.rgb;
    if (slot < 0)
        return flags;

    bool glass = (flags & GlassSurface) != 0;
    float4 texel;
    float4 packed = 0;
    // Every texture read stays before the discard, as in SampleMaterial.
    [branch] if (surface.tintCutoff.w > 0)
    {
        texel = SAMPLE_TEXTURE2D_ARRAY(_AtlasCutout, sampler_AtlasCutout, input.uv, slot);
        [branch] if (glass)
            packed = SAMPLE_TEXTURE2D_ARRAY(_AtlasCutoutHybrid, sampler_AtlasCutout, input.uv, slot);
    }
    else
    {
        texel = SAMPLE_TEXTURE2D_ARRAY(_AtlasBase, sampler_AtlasBase, input.uv, slot);
        [branch] if (glass)
            packed = SAMPLE_TEXTURE2D_ARRAY(_AtlasHybrid, sampler_AtlasBase, input.uv, slot);
    }
    clip(texel.a - surface.tintCutoff.w);
    color = texel.rgb * surface.tintCutoff.rgb;
    if (glass)
    {
        smoothness = saturate(packed.a * surface.parameters.y);
        metal = saturate(packed.b * surface.parameters.z);
    }
    return flags;
}

#endif
