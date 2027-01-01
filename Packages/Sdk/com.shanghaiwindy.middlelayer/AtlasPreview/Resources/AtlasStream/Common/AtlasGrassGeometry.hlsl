#ifndef WINDY_ATLAS_GRASS_GEOMETRY
#define WINDY_ATLAS_GRASS_GEOMETRY

// The data include of a pipeline supplies LoadTuft.
#include "AtlasPlant.hlsl"

struct GrassVaryings
{
    float4 clipPos : SV_POSITION;
    float3 world : TEXCOORD0;
    half3 color : TEXCOORD1;
    half3 normal : TEXCOORD2;
    half4 lighting : TEXCOORD3; // sky, direct visibility, transverse distance, height
    half3 shape : TEXCOORD4; // petal (-1 for a blade, 0..1 for petals, 2..3 far away), width in pixels, soil brightness
};

float2 WindDisplacement(Tuft tuft, float height, float fraction)
{
    const float breezeSpeed = 4;
    const float waveNumber = 0.63;
    float strength = saturate(_AtlasWind.z / breezeSpeed);
    float phase = dot(tuft.root.xz, _AtlasWind.xy) * waveNumber - _AtlasTime * _AtlasWind.z;
    float breeze = 0.32 + 0.44 * sin(phase) + 0.24 * sin(phase * 2.3 + tuft.angle);
    return _AtlasWind.xy * (strength * breeze * _AtlasGust * height * fraction * fraction);
}

float LeafWidth(uint form, float height, float variation)
{
    const float bladeHalfWidth = 0.034;
    const float stemHalfWidth = 0.019;
    float leafHalfWidth = lerp(form == Flower ? 0.055 : 0.079, 0.105, _AtlasDistant);
    float taper = 1 - 0.63 * height * height;
    float width = bladeHalfWidth * taper;
    if (form == Broadleaf || form == Flower)
        width = leafHalfWidth * (0.26 + 0.74 * sin(PI * height));
    else if (form == Rush)
        width = stemHalfWidth * taper;
    return width * (0.72 + 0.52 * variation) * lerp(1, 2.95, _AtlasDistant);
}

// Crossed seed spikes share a stem. Flower petals turn outward from the
// centre. Ordinary blades collapse the same ribbon to zero area.
void FlowerOrSeed(float3 ribbon, uint form, float angle, float height, float width,
                  inout float2 offset, inout float y, inout float3 tint)
{
    if (form != Flower && form != SeedHead && form != Rush)
        return;
    const float planeStep = PI / 3;
    float rotation = angle + (-1 - ribbon.z) * planeStep;
    float2 tangent = float2(cos(rotation), sin(rotation));
    float t = ribbon.y;
    if (form == Flower)
    {
        float radius = width * 0.206;
        float radial = 2 * t - 1;
        float breadth = 0.12 + 0.29 * sin(PI * abs(radial));
        float2 petal = tangent * ribbon.x * breadth + float2(-tangent.y, tangent.x) * radial;
        offset += petal * radius;
        y += radius * (0.18 * (radial * radial + 0.3 * abs(ribbon.x)) +
                       0.43 * dot(petal, float2(cos(angle), sin(angle))));
        tint *= 1 + 0.24 * abs(radial);
    }
    else
    {
        offset += tangent * width * ribbon.x * (0.016 + 0.022 * sin(PI * t));
        y += height * (t - 0.12) * 0.17;
        tint = lerp(tint, float3(0.51, 0.35, 0.15), 0.36 + 0.36 * t);
    }
}

GrassVaryings RibbonVertex(float3 ribbon, Tuft tuft)
{
    uint type = min(tuft.palette & 255u, uint(AtlasMaxSpecies - 1));
    float4 plant = _AtlasPlant[type];
    uint form = uint(plant.w);
    bool head = ribbon.z < 0;
    float blade = max(ribbon.z, 0);
    const float goldenAngle = 2.39996323;
    float angle = tuft.angle + blade * goldenAngle;
    float2 axis = float2(cos(angle), sin(angle));
    float2 tangent = float2(-axis.y, axis.x);

    float variation = frac(blade * 0.618034 + tuft.angle * 0.27);
    float h = head ? 1 : ribbon.y;
    float width = plant.y * tuft.scale;
    float height = plant.x * tuft.scale;
    float reach = blade == 0 ? 1 : 0.36 + 0.64 * variation;
    bool basal = _AtlasDistant < 0.5 && (form == Flower || form == Broadleaf) && blade > 0;
    if (basal && form == Flower)
        reach *= 0.61;
    float arch = PlantSpread(form);
    bool stem = blade == 0 && (form == Flower || form == SeedHead || form == Rush);
    float reachRatio = stem ? 0.16 : arch;
    float outward = width * (0.22 * sqrt(variation) + reachRatio * h * lerp(0.5, 1, h));
    float patch = float((tuft.palette >> 8) & 255u) / 255;
    float clump = float((tuft.palette >> 16) & 255u) / 255;
    float growth = smoothstep(0.26, 0.72, 0.68 * patch + 0.32 * clump);
    height *= 0.67 + 0.33 * growth;
    float2 offset = axis * outward + WindDisplacement(tuft, height, h);
    float droop = basal ? 0.34 + 0.45 * frac(tuft.angle * 1.69 + blade * 0.45) : 0.28;
    float y = height * reach * h * (1 - reachRatio * droop * h * h);
    float3 tint = _AtlasTint[type].rgb * lerp(float3(1.24, 1.08, 0.74), float3(0.63, 0.86, 1.11), growth);
    float3 flower = lerp(_AtlasTint[type].rgb * 1.4, float3(1.08, 1, 0.83), smoothstep(0.35, 0.76, patch));
    if (form == Flower)
        tint = flower;

    if (head)
    {
        FlowerOrSeed(ribbon, form, angle, height, width, offset, y, tint);
    }
    else
    {
        float halfWidth = width * LeafWidth(form, h, variation);
        if (basal && blade > (form == Flower ? 6 : 9))
            halfWidth = 0;
        if (stem)
            halfWidth = width * 0.029;
        // A small twist turns the edge into the sun as the leaf unfolds.
        float twist = (h - 0.3) * (variation - 0.5) * 1.55;
        float2 ribbonSide = tangent + axis * twist;
        if (stem)
        {
            float2 eye = GetCameraPositionWS().xz - tuft.root.xz;
            ribbonSide = float2(eye.y, -eye.x) * rsqrt(max(0.01, dot(eye, eye)));
        }
        offset += ribbonSide * (ribbon.x * halfWidth);
        if (form == Flower)
            tint = lerp(float3(0.092, 0.166, 0.031), float3(0.176, 0.217, 0.045), clump);
        float3 young = float3(1.10, 1.08, 0.84);
        float3 old = float3(0.79, 0.84, 0.93);
        float season = frac(tuft.angle / TWO_PI + variation * 0.38);
        tint *= lerp(old, young, season) * lerp(0.37, 1.21, sqrt(h));
    }

    float2 face = -axis * (0.43 + 0.19 * variation) + tangent * (0.26 * ribbon.x);
    float3 normal = normalize(float3(face.x, 0.55 + arch * h, face.y));
    bool distantFlower = _AtlasDistant > 0.5 && form == Flower && blade == 1;
    bool petal = distantFlower || (head && form == Flower);
    if (distantFlower)
    {
        float2 eye = GetCameraPositionWS().xz - tuft.root.xz;
        float2 side = float2(eye.y, -eye.x) * rsqrt(max(0.01, dot(eye, eye)));
        float stemRoot = 0.22 * sqrt(frac(tuft.angle * 0.27));
        offset = float2(cos(tuft.angle), sin(tuft.angle)) * width * (stemRoot + 0.16)
               + WindDisplacement(tuft, height, 1) + side * (ribbon.x * width * 0.36);
        y = height * 0.955 + (ribbon.y - 0.33) * width * 0.54;
        tint = lerp(_AtlasTint[type].rgb * 1.4, float3(1, 0.94, 0.72), smoothstep(0.35, 0.76, patch));
    }
    if (petal)
        normal = normalize(float3(-axis.x * 0.43, 1, -axis.y * 0.43));
    const float rootBurial = 0.012;
    GrassVaryings output;
    output.world = tuft.root + float3(offset.x, y - rootBurial, offset.y);
    output.clipPos = AtlasWorldToClip(output.world);
    output.normal = normal;
    output.color = tint;
    output.lighting = float4(tuft.light, ribbon.x, h);
    float focal = 0.5 * abs(UNITY_MATRIX_P._m11) * _ScreenParams.y;
    float soil = float(tuft.palette >> 24) / 255;
    output.shape.x = petal ? ribbon.y + 2 * _AtlasDistant : -1;
    output.shape.y = (petal ? 0.25 : 0.11) * width * focal / max(0.01, output.clipPos.w);
    output.shape.z = soil * soil;
    return output;
}

GrassVaryings GrassVertex(float3 ribbon : POSITION, uint instanceID : SV_InstanceID)
{
    // All vertices of an empty cell fall on one point.
    GrassVaryings output = (GrassVaryings)0;
    output.clipPos = float4(0, 0, UNITY_NEAR_CLIP_VALUE, 1);
    Tuft tuft = LoadTuft(instanceID);
    if (tuft.scale > 0)
        output = RibbonVertex(ribbon, tuft);
    return output;
}

half PetalCentre(GrassVaryings input)
{
    if (input.shape.x < 0)
        return 0;
    if (input.shape.x > 1.5)
    {
        float2 uv = float2(input.lighting.z, (input.shape.x - 2.33) * 1.55);
        float edge = 0.345 + 0.065 * cos(5 * atan2(uv.y, uv.x));
        clip(edge - length(uv));
        return 1 - smoothstep(0.08, 0.18, length(uv));
    }
    return 1 - smoothstep(0.15, 0.26, length(float2(input.lighting.z * 0.22, 2 * input.shape.x - 1)));
}
#endif
