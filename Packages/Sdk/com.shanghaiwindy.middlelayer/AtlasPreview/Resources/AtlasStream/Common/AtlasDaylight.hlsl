#ifndef WINDY_ATLAS_DAYLIGHT
#define WINDY_ATLAS_DAYLIGHT
#include "AtlasMapLight.hlsl"

float3 AtlasWindow(float3 lit, float smoothness, float3 n, float3 view, float3 indirect)
{
    float3 ray = reflect(-view, n);
    // The frame and curtain share this atlas. Only smooth glazing reflects
    // sky. Dark timber must keep its own light even on a shaded elevation.
    float pane = smoothstep(0.53, 0.78, smoothness);
    float horizon = smoothstep(-0.12, 0.42, ray.y);
    float edge = 1 - saturate(dot(n, view));
    float3 environment = lerp(_AtlasAmbientGround.rgb, _AtlasSky.rgb, horizon);
    float3 visibility = lerp(0.38, 1.0, saturate(indirect));
    float reflectance = 0.029 + 0.041 * horizon + 0.39 * Pow4(edge);
    return lerp(lit, lerp(lit * 0.78, environment * visibility, reflectance), pane);
}

// Normalized GGX with the mobile visibility approximation. The material table
// stores perceptual smoothness, while the lobe uses squared roughness.
float3 AtlasShade(float3 color, float3 normal, float3 view, float smoothness,
                  float metal, float4 baked, AtlasSunlight sun, bool foliage)
{
    float3 halfVector = SafeNormalize(sun.direction + view);
    float nl = dot(normal, sun.direction);
    float nv = saturate(dot(normal, view));
    float nh = saturate(dot(normal, halfVector));
    float lh = saturate(dot(sun.direction, halfVector));
    float perceptualRoughness = clamp(1 - smoothness, 0.19, 1);
    float roughness = perceptualRoughness * perceptualRoughness;
    float alpha2 = roughness * roughness;
    float denom = nh * nh * (alpha2 - 1) + 1.00001;
    float normalization = 4 * roughness + 2;
    float specular = alpha2 / (denom * denom * max(0.12, lh * lh) * normalization);
    float3 f0 = lerp(float3(0.04, 0.04, 0.04), color, metal);
    float3 diffuse = color * (0.96 * (1 - metal));

    float3 indirect = AtlasAmbient(normal);
    float3 light = indirect * diffuse * baked.rgb;
    light += sun.radiance * (diffuse + min(specular, 8) * f0) * saturate(nl);

    // Low-cost sky reflection and edge response without a per-object probe.
    float3 ray = reflect(-view, normal);
    float3 reflected = lerp(_AtlasAmbientGround.rgb, _AtlasSky.rgb, smoothstep(-0.4, 0.45, ray.y));
    float edge = Pow4(1 - nv);
    float3 fresnel = lerp(f0, saturate(f0 + smoothness), edge);
    light += reflected * fresnel * (0.10 + 0.37 * smoothness) * saturate(baked.rgb);
    if (foliage)
    {
        float through = Pow4(saturate(-dot(sun.direction, view)));
        float transfer = saturate(0.35 - nl);
        light += color * float3(0.99, 1.17, 0.58) *
            (indirect * 0.24 + sun.radiance * transfer * (0.66 + through));
    }
    return max(0, light);
}

// The same surface under the daylight of the map.
float3 MapSurfaceLight(float3 world, float3 color, float3 normal, float3 view, float smoothness, float metal,
                       float4 baked, float shade, bool leaf, bool glass)
{
    MapDaylight day = MapLight();
    float3 n = normal * ToUnity;
    float3 toEye = view * ToUnity;
    float3 irradiance = MapIrradiance(day, n, BelowClouds(day, world, shade), baked.rgb);
    float3 lit = SurfaceLight(day, color, irradiance, n, toEye, smoothness, metal, shade);
    if (leaf)
        lit += LeafLight(day, color, n, toEye, shade);
    if (glass)
        lit = WindowLight(day, lit, smoothness, n, toEye, baked.rgb);
    return lit;
}
#endif
