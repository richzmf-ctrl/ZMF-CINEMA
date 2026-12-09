// ZMF Reality Engine - meshes, materials, procedural geometry and render scene description.
#pragma once
#include <vector>
#include <string>
#include <memory>
#include "../core/Math.h"

namespace zmf {

struct Vertex {
    Vec3 pos;
    Vec3 normal;
    Vec2 uv;
};

struct Mesh {
    std::vector<Vertex> verts;
    std::vector<uint32_t> idx;
    AABB bounds;
    uint32_t gpuId = 0; // assigned by GPU renderers on upload (0 = not uploaded)
    void computeBounds() { bounds = AABB(); for (auto& v : verts) bounds.expand(v.pos); }
    void append(const Mesh& o, const Mat4& xf);
    size_t triCount() const { return idx.size() / 3; }
};
using MeshPtr = std::shared_ptr<Mesh>;

// Procedural surface patterns evaluated per pixel from world position (no texture memory).
enum class Pattern : uint8_t {
    Solid, Checker, WoodPlanks, Tiles, Carpet, Grass, Water, Stripes, Stone, Marble, Fabric, Screen, Metal
};

struct Material {
    Color base{0.8f, 0.8f, 0.8f, 1};
    Color secondary{0.6f, 0.6f, 0.6f, 1};
    Pattern pattern = Pattern::Solid;
    float patternScale = 1.f;
    float specular = 0.f;       // 0..1
    float emissive = 0.f;       // 0..1 self illumination
    bool unlit = false;
    bool doubleSided = false;
    static Material solid(const Color& c) { Material m; m.base = c; return m; }
    static Material pat(Pattern p, const Color& a, const Color& b, float scale = 1.f) { Material m; m.base = a; m.secondary = b; m.pattern = p; m.patternScale = scale; return m; }
};

// Mesh builders (all in local space, Y up).
namespace geo {
Mesh box(const Vec3& size, bool invertNormals = false);          // centred box
Mesh boxMinMax(const Vec3& mn, const Vec3& mx);
Mesh cylinder(float rBottom, float rTop, float height, int sides = 10, bool caps = true); // base at y=0
Mesh sphere(float r, int slices = 12, int stacks = 8);
Mesh ellipsoid(const Vec3& radii, int slices = 12, int stacks = 8);
Mesh plane(float sx, float sz);                                  // centred, facing +Y
Mesh disc(float r, int sides = 16);
Mesh hemisphere(float r, int slices = 12, int stacks = 5);
Mesh torus(float R, float r, int seg = 16, int sides = 6);
} // namespace geo

struct PointLight {
    Vec3 pos;
    Color color{1, 0.95f, 0.85f};
    float radius = 8.f;
    float intensity = 1.f;
    bool bounded = false;     // if set, light only affects points inside 'bounds' (room-bounded light)
    AABB bounds;
};

struct DrawItem {
    const Mesh* mesh = nullptr;
    Mat4 world;
    Material material;
    bool castShadow = true;
    int layer = 0;            // floor level for culling (cutaway views)
};

struct CameraView {
    Vec3 eye{0, 2, 5}, target{0, 1, 0};
    float fovDeg = 60.f;
    float zNear = 0.1f, zFar = 120.f;
    Mat4 view() const { return Mat4::lookAt(eye, target, {0, 1, 0}); }
    Mat4 proj(float aspect) const { return Mat4::perspective(deg2rad(fovDeg), aspect, zNear, zFar); }
};

struct RenderScene {
    std::vector<DrawItem> items;
    std::vector<PointLight> lights;
    std::vector<AABB> roofs;  // regions shielded from the sun (interiors)
    Vec3 sunDir{-0.4f, -1.f, -0.3f};
    Color sunColor{1.0f, 0.95f, 0.85f};
    Color ambient{0.32f, 0.33f, 0.38f};
    Color sky{0.45f, 0.62f, 0.85f};
    Color fogColor{0.6f, 0.7f, 0.85f};
    float fogDensity = 0.004f;
    float time = 0;           // seconds, animates water/screens
    float daylight = 1.f;     // 0 night .. 1 day
    void clear() { items.clear(); lights.clear(); roofs.clear(); }
    void add(const Mesh* m, const Mat4& w, const Material& mat, bool shadow = true, int layer = 0) { items.push_back({m, w, mat, shadow, layer}); }
};

} // namespace zmf
