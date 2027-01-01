#ifndef WINDY_ATLAS_PLANT
#define WINDY_ATLAS_PLANT

// The palette supplies the overall tuft diameter, not the width of one leaf.
// Keep leaf reach and the placement clearance in the same units.
float PlantSpread(uint form)
{
    if (form == Rush)
        return 0.24;
    if (form == Broadleaf)
        return 0.75;
    return 0.52;
}

float PlantClearance(float4 plant, float gust)
{
    const float rootSpread = 0.22;
    const float edgeSlack = 0.08;
    return plant.y * (rootSpread + PlantSpread(uint(plant.w)) + edgeSlack) + plant.x * gust;
}

#endif
