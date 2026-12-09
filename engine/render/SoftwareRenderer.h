// ZMF Reality Engine - CPU rasterizer used for virtual broadcast cameras.
// Runs identically on any machine (no GPU driver dependency) so live feeds,
// recordings and streaming work headless; the window view uses Direct3D 11.
#pragma once
#include "Mesh.h"
#include "Image.h"
#include "../core/ThreadPool.h"

namespace zmf {

struct RenderSettings {
    int maxLightsPerItem = 4;
    int maxLayer = 99;        // hide geometry of floors above this (cutaway)
    bool patterns = true;     // procedural surface detail
    bool specular = true;
};

struct RenderStats {
    int itemsDrawn = 0, itemsCulled = 0, triangles = 0;
    double ms = 0;
};

class SoftwareRenderer {
public:
    explicit SoftwareRenderer(ThreadPool* pool) : pool_(pool) {}
    void render(const RenderScene& scene, const CameraView& cam, Image& target, const RenderSettings& rs = {});
    const RenderStats& stats() const { return stats_; }
    // Project a world point to pixel coordinates; returns false if behind camera.
    static bool project(const CameraView& cam, int w, int h, const Vec3& p, float& sx, float& sy);

    struct LightRef { Vec3 pos; Vec3 col; float radius; AABB bounds; };
    struct Tri {
        float x[3], y[3], z[3], iw[3];
        Vec3 pw[3];  // world pos / w
        Vec3 nw[3];  // normal / w
        int mat;
        int lightStart, lightCount;
        int minY, maxY;
    };
private:
    ThreadPool* pool_;
    std::vector<float> depth_;
    std::vector<Tri> tris_;
    std::vector<Material> mats_;
    std::vector<int> itemLights_;
    std::vector<LightRef> lights_;
    RenderStats stats_;
};

} // namespace zmf
