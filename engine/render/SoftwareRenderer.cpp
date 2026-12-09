#include "SoftwareRenderer.h"
#include "../platform/Platform.h"
#include <cstring>

namespace zmf {

namespace {
inline float hash2(int x, int y) {
    uint32_t h = uint32_t(x) * 374761393u + uint32_t(y) * 668265263u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return ((h ^ (h >> 16)) & 0xFFFF) / 65535.f;
}
inline float vnoise(float x, float y) {
    int ix = (int)std::floor(x), iy = (int)std::floor(y);
    float fx = x - ix, fy = y - iy;
    fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy);
    float a = hash2(ix, iy), b = hash2(ix + 1, iy), c = hash2(ix, iy + 1), d = hash2(ix + 1, iy + 1);
    return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy);
}

struct ClipV { Vec4 c; Vec3 wp, n; };

inline ClipV lerpCV(const ClipV& a, const ClipV& b, float t) {
    ClipV r;
    r.c = {lerpf(a.c.x, b.c.x, t), lerpf(a.c.y, b.c.y, t), lerpf(a.c.z, b.c.z, t), lerpf(a.c.w, b.c.w, t)};
    r.wp = lerp(a.wp, b.wp, t); r.n = lerp(a.n, b.n, t);
    return r;
}

Color shadePattern(const Material& m, const Vec3& p, const Vec3& n, float time) {
    if (m.pattern == Pattern::Solid) return m.base;
    float s = m.patternScale;
    float u, v;
    if (std::fabs(n.y) > 0.7f) { u = p.x; v = p.z; }
    else if (std::fabs(n.x) > std::fabs(n.z)) { u = p.z; v = p.y; }
    else { u = p.x; v = p.y; }
    switch (m.pattern) {
        case Pattern::Checker: {
            int a = (int)std::floor(u / s) + (int)std::floor(v / s);
            return (a & 1) ? m.secondary : m.base;
        }
        case Pattern::WoodPlanks: {
            float pw = 0.18f * s;
            int plank = (int)std::floor(v / pw);
            float off = hash2(plank, 7) * 3.f;
            int seg = (int)std::floor((u + off) / (1.2f * s));
            float h = hash2(plank, seg);
            float grain = 0.5f + 0.5f * std::sin((u + off) * 9.f / s + vnoise(u * 2, v * 8) * 4.f);
            Color c = lerpColor(m.base, m.secondary, 0.25f * h + 0.25f * grain);
            float fv = (v / pw) - plank;
            if (fv < 0.04f) c = c * 0.7f;
            return c;
        }
        case Pattern::Tiles: {
            float fu = u / s - std::floor(u / s), fv = v / s - std::floor(v / s);
            if (fu < 0.04f || fv < 0.04f) return m.secondary;
            float h = hash2((int)std::floor(u / s), (int)std::floor(v / s));
            return m.base * (0.94f + 0.08f * h);
        }
        case Pattern::Carpet: case Pattern::Fabric: {
            float nz = vnoise(u * 18 / s, v * 18 / s) * 0.6f + vnoise(u * 60, v * 60) * 0.4f;
            return lerpColor(m.base, m.secondary, nz * 0.5f);
        }
        case Pattern::Grass: {
            float nz = vnoise(u * 1.5f, v * 1.5f) * 0.5f + vnoise(u * 9, v * 9) * 0.3f + vnoise(u * 40, v * 40) * 0.2f;
            float stripe = (((int)std::floor(u / 2.f)) & 1) ? 0.06f : 0.f; // mowing stripes
            return lerpColor(m.base, m.secondary, saturate(nz + stripe));
        }
        case Pattern::Water: {
            float w = std::sin(u * 2.7f + time * 1.3f) + std::sin(v * 3.1f - time * 0.9f) + std::sin((u + v) * 5.f + time * 2.f) * 0.5f;
            float caust = std::pow(saturate(0.5f + 0.25f * w), 3.f);
            return lerpColor(m.base, m.secondary, caust);
        }
        case Pattern::Stripes: {
            float k = std::fmod(std::fabs(u) / s, 1.f);
            return k < 0.5f ? m.base : m.secondary;
        }
        case Pattern::Stone: {
            float bh = 0.35f * s, bw = 0.7f * s;
            int row = (int)std::floor(v / bh);
            float uu = u + (row & 1) * bw * 0.5f;
            float fu = uu / bw - std::floor(uu / bw), fv = v / bh - row;
            if (fu < 0.05f || fv < 0.08f) return m.secondary * 0.8f;
            float h = hash2((int)std::floor(uu / bw), row);
            return m.base * (0.82f + 0.3f * h) * (0.9f + 0.1f * vnoise(u * 10, v * 10));
        }
        case Pattern::Marble: {
            float vein = std::sin((u + v) * 3.f / s + vnoise(u * 2, v * 2) * 6.f);
            return lerpColor(m.base, m.secondary, std::pow(saturate(1 - std::fabs(vein)), 6.f));
        }
        case Pattern::Screen: {
            float bars = 0.5f + 0.5f * std::sin(u * 6 + time * 2.f);
            return lerpColor(m.base, m.secondary, bars);
        }
        case Pattern::Metal: {
            return m.base * (0.9f + 0.1f * vnoise(u * 30, v * 2));
        }
        default: return m.base;
    }
}
} // namespace

bool SoftwareRenderer::project(const CameraView& cam, int w, int h, const Vec3& p, float& sx, float& sy) {
    Mat4 vp = cam.proj(float(w) / h) * cam.view();
    Vec4 c = vp * Vec4(p, 1);
    if (c.w <= 0.05f) return false;
    sx = (c.x / c.w * 0.5f + 0.5f) * w;
    sy = (1 - (c.y / c.w * 0.5f + 0.5f)) * h;
    return true;
}

void SoftwareRenderer::render(const RenderScene& scene, const CameraView& cam, Image& target, const RenderSettings& rs) {
    double t0 = nowSeconds();
    const int W = target.w, H = target.h;
    depth_.assign(size_t(W) * H, 1.f);
    tris_.clear(); mats_.clear(); itemLights_.clear(); lights_.clear();
    stats_ = RenderStats();

    // Sky gradient background.
    Color skyTop = scene.sky * (0.25f + 0.75f * scene.daylight), skyBot = scene.fogColor * (0.3f + 0.7f * scene.daylight);
    for (int y = 0; y < H; y++) {
        uint32_t c = packColor(lerpColor(skyTop, skyBot, float(y) / H));
        uint32_t* r = target.row(y);
        for (int x = 0; x < W; x++) r[x] = c;
    }

    float aspect = float(W) / H;
    Mat4 V = cam.view(), P = cam.proj(aspect), VP = P * V;
    for (auto& l : scene.lights) {
        float rr = l.radius;
        lights_.push_back({l.pos, l.color.rgb() * l.intensity, rr, l.bounded ? l.bounds : AABB(l.pos - Vec3(rr, rr, rr), l.pos + Vec3(rr, rr, rr))});
    }

    // --- Geometry stage
    std::vector<ClipV> cv;
    for (const DrawItem& it : scene.items) {
        if (!it.mesh || it.layer > rs.maxLayer || it.material.base.a <= 0.f) continue;
        // Frustum cull via transformed bounds corners.
        const AABB& b = it.mesh->bounds;
        Vec3 corners[8];
        for (int i = 0; i < 8; i++) corners[i] = it.world.point({(i & 1) ? b.mx.x : b.mn.x, (i & 2) ? b.mx.y : b.mn.y, (i & 4) ? b.mx.z : b.mn.z});
        int outside[6] = {0};
        AABB wb;
        for (auto& c : corners) {
            wb.expand(c);
            Vec4 cc = VP * Vec4(c, 1);
            if (cc.x < -cc.w) outside[0]++;
            if (cc.x > cc.w) outside[1]++;
            if (cc.y < -cc.w) outside[2]++;
            if (cc.y > cc.w) outside[3]++;
            if (cc.z < 0) outside[4]++;
            if (cc.w > cam.zFar) outside[5]++;
        }
        bool culled = false;
        for (int k = 0; k < 6; k++) if (outside[k] == 8) culled = true;
        if (culled) { stats_.itemsCulled++; continue; }
        stats_.itemsDrawn++;

        int matIdx = (int)mats_.size();
        mats_.push_back(it.material);
        // Lights affecting this item.
        int lightStart = (int)itemLights_.size(), lightCount = 0;
        if (!it.material.unlit) {
            Vec3 c = wb.center();
            std::vector<std::pair<float, int>> cand;
            for (int li = 0; li < (int)lights_.size(); li++) {
                const auto& L = lights_[li];
                bool overlap = wb.mn.x <= L.bounds.mx.x && wb.mx.x >= L.bounds.mn.x && wb.mn.y <= L.bounds.mx.y && wb.mx.y >= L.bounds.mn.y && wb.mn.z <= L.bounds.mx.z && wb.mx.z >= L.bounds.mn.z;
                if (overlap) cand.push_back({(L.pos - c).lengthSq(), li});
            }
            std::sort(cand.begin(), cand.end());
            for (auto& cd : cand) { if (lightCount >= rs.maxLightsPerItem) break; itemLights_.push_back(cd.second); lightCount++; }
        }

        const Mesh& m = *it.mesh;
        cv.resize(m.verts.size());
        for (size_t i = 0; i < m.verts.size(); i++) {
            Vec3 wp = it.world.point(m.verts[i].pos);
            cv[i].wp = wp;
            cv[i].n = it.world.dir(m.verts[i].normal);
            cv[i].c = VP * Vec4(wp, 1);
        }
        for (size_t t = 0; t + 2 < m.idx.size(); t += 3) {
            ClipV in[3] = {cv[m.idx[t]], cv[m.idx[t + 1]], cv[m.idx[t + 2]]};
            // Trivial reject against frustum side planes.
            bool allOut = false;
            for (int pl = 0; pl < 4 && !allOut; pl++) {
                int o = 0;
                for (auto& v : in) {
                    float d = (pl == 0) ? v.c.x + v.c.w : (pl == 1) ? v.c.w - v.c.x : (pl == 2) ? v.c.y + v.c.w : v.c.w - v.c.y;
                    if (d < 0) o++;
                }
                allOut = (o == 3);
            }
            if (allOut) continue;
            // Clip against near plane z >= 0.
            ClipV poly[4]; int pn = 0;
            for (int k = 0; k < 3; k++) {
                const ClipV& a = in[k]; const ClipV& bb = in[(k + 1) % 3];
                bool ai = a.c.z >= 0, bi = bb.c.z >= 0;
                if (ai) poly[pn++] = a;
                if (ai != bi) { float tt = a.c.z / (a.c.z - bb.c.z); poly[pn++] = lerpCV(a, bb, tt); }
                if (pn >= 4) break;
            }
            if (pn < 3) continue;
            for (int k = 1; k + 1 < pn; k++) {
                const ClipV* vv[3] = {&poly[0], &poly[k], &poly[k + 1]};
                Tri tr;
                bool bad = false;
                for (int j = 0; j < 3; j++) {
                    float w = vv[j]->c.w;
                    if (w <= 1e-5f) { bad = true; break; }
                    float iw = 1.f / w;
                    tr.x[j] = (vv[j]->c.x * iw * 0.5f + 0.5f) * W;
                    tr.y[j] = (1.f - (vv[j]->c.y * iw * 0.5f + 0.5f)) * H;
                    tr.z[j] = vv[j]->c.z * iw;
                    tr.iw[j] = iw;
                    tr.pw[j] = vv[j]->wp * iw;
                    tr.nw[j] = vv[j]->n * iw;
                }
                if (bad) continue;
                float area = (tr.x[1] - tr.x[0]) * (tr.y[2] - tr.y[0]) - (tr.x[2] - tr.x[0]) * (tr.y[1] - tr.y[0]);
                if (std::fabs(area) < 1e-6f) continue;
                if (area > 0) { // clockwise on screen (y down) => back face
                    if (!it.material.doubleSided) continue;
                    std::swap(tr.x[1], tr.x[2]); std::swap(tr.y[1], tr.y[2]); std::swap(tr.z[1], tr.z[2]);
                    std::swap(tr.iw[1], tr.iw[2]); std::swap(tr.pw[1], tr.pw[2]); std::swap(tr.nw[1], tr.nw[2]);
                    for (int j = 0; j < 3; j++) tr.nw[j] = -tr.nw[j];
                }
                float mnY = std::min({tr.y[0], tr.y[1], tr.y[2]}), mxY = std::max({tr.y[0], tr.y[1], tr.y[2]});
                tr.minY = std::max(0, (int)std::floor(mnY));
                tr.maxY = std::min(H - 1, (int)std::ceil(mxY));
                if (tr.minY > tr.maxY) continue;
                float mnX = std::min({tr.x[0], tr.x[1], tr.x[2]}), mxX = std::max({tr.x[0], tr.x[1], tr.x[2]});
                if (mxX < 0 || mnX >= W) continue;
                tr.mat = matIdx; tr.lightStart = lightStart; tr.lightCount = lightCount;
                tris_.push_back(tr);
            }
        }
    }
    stats_.triangles = (int)tris_.size();

    // --- Raster stage: horizontal bands in parallel.
    const int bands = std::max(1, std::min(H / 8, (pool_ ? pool_->size() : 1) * 4));
    Vec3 sunDir = (-scene.sunDir).normalized();
    Vec3 sunCol = scene.sunColor.rgb() * scene.daylight;
    Vec3 amb = scene.ambient.rgb();
    Vec3 fogC = scene.fogColor.rgb() * (0.3f + 0.7f * scene.daylight);
    auto rasterBand = [&](int band) {
        int y0 = band * H / bands, y1 = (band + 1) * H / bands;
        for (const Tri& t : tris_) {
            if (t.maxY < y0 || t.minY >= y1) continue;
            const Material& mat = mats_[t.mat];
            int ry0 = std::max(y0, t.minY), ry1 = std::min(y1 - 1, t.maxY);
            float mnX = std::min({t.x[0], t.x[1], t.x[2]}), mxX = std::max({t.x[0], t.x[1], t.x[2]});
            int rx0 = std::max(0, (int)std::floor(mnX)), rx1 = std::min(W - 1, (int)std::ceil(mxX));
            // Edge functions (counter-clockwise in screen space after cull/swap => area < 0).
            float A0 = t.y[1] - t.y[2], B0 = t.x[2] - t.x[1];
            float A1 = t.y[2] - t.y[0], B1 = t.x[0] - t.x[2];
            float A2 = t.y[0] - t.y[1], B2 = t.x[1] - t.x[0];
            float area = A0 * (t.x[0] - t.x[1]) + B0 * (t.y[0] - t.y[1]);
            if (std::fabs(area) < 1e-8f) continue;
            float invA = 1.f / area;
            for (int y = ry0; y <= ry1; y++) {
                float py = y + 0.5f;
                uint32_t* row = target.row(y);
                float* drow = &depth_[size_t(y) * W];
                for (int x = rx0; x <= rx1; x++) {
                    float px = x + 0.5f;
                    float w0 = (A0 * (px - t.x[1]) + B0 * (py - t.y[1])) * invA;
                    float w1 = (A1 * (px - t.x[2]) + B1 * (py - t.y[2])) * invA;
                    float w2 = 1.f - w0 - w1;
                    if (w0 < -1e-5f || w1 < -1e-5f || w2 < -1e-5f) continue;
                    float z = w0 * t.z[0] + w1 * t.z[1] + w2 * t.z[2];
                    if (z >= drow[x] || z < 0) continue;
                    float iw = w0 * t.iw[0] + w1 * t.iw[1] + w2 * t.iw[2];
                    float wv = 1.f / iw;
                    Vec3 wp = (t.pw[0] * w0 + t.pw[1] * w1 + t.pw[2] * w2) * wv;
                    Color base = rs.patterns ? shadePattern(mat, wp, (t.nw[0] * w0 + t.nw[1] * w1 + t.nw[2] * w2), scene.time) : mat.base;
                    Vec3 col;
                    if (mat.unlit) col = base.rgb();
                    else {
                        Vec3 n = ((t.nw[0] * w0 + t.nw[1] * w1 + t.nw[2] * w2) * wv).normalized();
                        Vec3 light = amb * (0.75f + 0.25f * n.y);
                        // Sun only where not covered by a roof region (indoor approximation).
                        bool covered = false;
                        for (const AABB& r : scene.roofs) if (r.containsXZ(wp.x, wp.z) && wp.y < r.mx.y) { covered = true; break; }
                        if (!covered) light += sunCol * std::max(0.f, n.dot(sunDir));
                        Vec3 viewDir = (cam.eye - wp).normalized();
                        float spec = 0;
                        for (int li = 0; li < t.lightCount; li++) {
                            const LightRef& L = lights_[itemLights_[t.lightStart + li]];
                            if (!L.bounds.contains(wp)) continue;
                            Vec3 d = L.pos - wp; float dist = d.length();
                            if (dist >= L.radius) continue;
                            Vec3 ld = d / std::max(dist, 1e-4f);
                            float att = 1.f - dist / L.radius; att *= att;
                            float ndl = std::max(0.f, n.dot(ld));
                            light += L.col * (ndl * att);
                            if (rs.specular && mat.specular > 0) {
                                Vec3 hv = (ld + viewDir).normalized();
                                float sp = std::max(0.f, n.dot(hv));
                                sp *= sp; sp *= sp; sp *= sp; sp *= sp;
                                spec += sp * att * mat.specular;
                            }
                        }
                        col = base.rgb() * light + Vec3(spec, spec, spec) + base.rgb() * mat.emissive;
                    }
                    float dist = (cam.eye - wp).length();
                    float fog = 1.f - std::exp(-scene.fogDensity * dist);
                    col = lerp(col, fogC, saturate(fog));
                    // Soft shoulder tone map.
                    col = Vec3(col.x / (1 + 0.12f * col.x), col.y / (1 + 0.12f * col.y), col.z / (1 + 0.12f * col.z)) * 1.12f;
                    row[x] = packRGBA(col.x, col.y, col.z, 1);
                    drow[x] = z;
                }
            }
        }
    };
    if (pool_) pool_->parallelFor(bands, rasterBand);
    else for (int b = 0; b < bands; b++) rasterBand(b);
    stats_.ms = (nowSeconds() - t0) * 1000.0;
}

} // namespace zmf
