#include "Mesh.h"

namespace zmf {

void Mesh::append(const Mesh& o, const Mat4& xf) {
    uint32_t base = (uint32_t)verts.size();
    for (auto v : o.verts) {
        v.pos = xf.point(v.pos);
        v.normal = xf.dir(v.normal).normalized();
        verts.push_back(v);
    }
    for (auto i : o.idx) idx.push_back(base + i);
    computeBounds();
}

namespace geo {

static void quad(Mesh& m, Vec3 a, Vec3 b, Vec3 c, Vec3 d, Vec3 n) {
    uint32_t s = (uint32_t)m.verts.size();
    m.verts.push_back({a, n, {0, 0}}); m.verts.push_back({b, n, {1, 0}});
    m.verts.push_back({c, n, {1, 1}}); m.verts.push_back({d, n, {0, 1}});
    m.idx.insert(m.idx.end(), {s, s + 1, s + 2, s, s + 2, s + 3});
}

Mesh boxMinMax(const Vec3& a, const Vec3& b) {
    Mesh m;
    // counter-clockwise when viewed from outside
    quad(m, {a.x, a.y, b.z}, {b.x, a.y, b.z}, {b.x, b.y, b.z}, {a.x, b.y, b.z}, {0, 0, 1});   // +Z
    quad(m, {b.x, a.y, a.z}, {a.x, a.y, a.z}, {a.x, b.y, a.z}, {b.x, b.y, a.z}, {0, 0, -1});  // -Z
    quad(m, {b.x, a.y, b.z}, {b.x, a.y, a.z}, {b.x, b.y, a.z}, {b.x, b.y, b.z}, {1, 0, 0});   // +X
    quad(m, {a.x, a.y, a.z}, {a.x, a.y, b.z}, {a.x, b.y, b.z}, {a.x, b.y, a.z}, {-1, 0, 0});  // -X
    quad(m, {a.x, b.y, b.z}, {b.x, b.y, b.z}, {b.x, b.y, a.z}, {a.x, b.y, a.z}, {0, 1, 0});   // +Y
    quad(m, {a.x, a.y, a.z}, {b.x, a.y, a.z}, {b.x, a.y, b.z}, {a.x, a.y, b.z}, {0, -1, 0});  // -Y
    m.computeBounds();
    return m;
}

Mesh box(const Vec3& s, bool invert) {
    Mesh m = boxMinMax(s * -0.5f, s * 0.5f);
    if (invert) {
        for (auto& v : m.verts) v.normal = -v.normal;
        for (size_t i = 0; i < m.idx.size(); i += 3) std::swap(m.idx[i + 1], m.idx[i + 2]);
    }
    return m;
}

Mesh cylinder(float r0, float r1, float h, int sides, bool caps) {
    Mesh m;
    float slope = (r0 - r1) / h;
    for (int i = 0; i <= sides; i++) {
        float a = 2 * PI * i / sides, c = std::cos(a), s = std::sin(a);
        Vec3 n = Vec3(c, slope, s).normalized();
        m.verts.push_back({{c * r0, 0, s * r0}, n, {float(i) / sides, 0}});
        m.verts.push_back({{c * r1, h, s * r1}, n, {float(i) / sides, 1}});
    }
    for (int i = 0; i < sides; i++) {
        uint32_t a = i * 2, b = a + 1, c = a + 2, d = a + 3;
        m.idx.insert(m.idx.end(), {a, b, d, a, d, c});
    }
    if (caps) {
        for (int top = 0; top < 2; top++) {
            float y = top ? h : 0, r = top ? r1 : r0;
            if (r <= 0.0001f) continue;
            Vec3 n(0, top ? 1.f : -1.f, 0);
            uint32_t c0 = (uint32_t)m.verts.size();
            m.verts.push_back({{0, y, 0}, n, {0.5f, 0.5f}});
            for (int i = 0; i <= sides; i++) {
                float a = 2 * PI * i / sides;
                m.verts.push_back({{std::cos(a) * r, y, std::sin(a) * r}, n, {0, 0}});
            }
            for (int i = 0; i < sides; i++) {
                if (top) m.idx.insert(m.idx.end(), {c0, c0 + 2 + i, c0 + 1 + i});
                else m.idx.insert(m.idx.end(), {c0, c0 + 1 + i, c0 + 2 + i});
            }
        }
    }
    m.computeBounds();
    return m;
}

Mesh ellipsoid(const Vec3& rad, int slices, int stacks) {
    Mesh m;
    for (int j = 0; j <= stacks; j++) {
        float v = float(j) / stacks, phi = v * PI;
        for (int i = 0; i <= slices; i++) {
            float u = float(i) / slices, th = u * 2 * PI;
            Vec3 n(std::sin(phi) * std::cos(th), std::cos(phi), std::sin(phi) * std::sin(th));
            Vec3 p(n.x * rad.x, n.y * rad.y, n.z * rad.z);
            Vec3 nn(n.x / rad.x, n.y / rad.y, n.z / rad.z);
            m.verts.push_back({p, nn.normalized(), {u, v}});
        }
    }
    for (int j = 0; j < stacks; j++)
        for (int i = 0; i < slices; i++) {
            uint32_t a = j * (slices + 1) + i, b = a + slices + 1;
            m.idx.insert(m.idx.end(), {a, a + 1, b, a + 1, b + 1, b});
        }
    m.computeBounds();
    return m;
}
Mesh sphere(float r, int sl, int st) { return ellipsoid({r, r, r}, sl, st); }

Mesh hemisphere(float r, int slices, int stacks) {
    Mesh m;
    for (int j = 0; j <= stacks; j++) {
        float phi = float(j) / stacks * PI * 0.5f;
        for (int i = 0; i <= slices; i++) {
            float th = float(i) / slices * 2 * PI;
            Vec3 n(std::sin(phi) * std::cos(th), std::cos(phi), std::sin(phi) * std::sin(th));
            m.verts.push_back({n * r, n, {0, 0}});
        }
    }
    for (int j = 0; j < stacks; j++)
        for (int i = 0; i < slices; i++) {
            uint32_t a = j * (slices + 1) + i, b = a + slices + 1;
            m.idx.insert(m.idx.end(), {a, a + 1, b, a + 1, b + 1, b});
        }
    m.computeBounds();
    return m;
}

Mesh plane(float sx, float sz) {
    Mesh m;
    quad(m, {-sx / 2, 0, sz / 2}, {sx / 2, 0, sz / 2}, {sx / 2, 0, -sz / 2}, {-sx / 2, 0, -sz / 2}, {0, 1, 0});
    m.computeBounds();
    return m;
}

Mesh disc(float r, int sides) {
    Mesh m;
    m.verts.push_back({{0, 0, 0}, {0, 1, 0}, {0.5f, 0.5f}});
    for (int i = 0; i <= sides; i++) {
        float a = 2 * PI * i / sides;
        m.verts.push_back({{std::cos(a) * r, 0, std::sin(a) * r}, {0, 1, 0}, {0, 0}});
    }
    for (int i = 0; i < sides; i++) m.idx.insert(m.idx.end(), {0u, uint32_t(i + 2), uint32_t(i + 1)});
    m.computeBounds();
    return m;
}

Mesh torus(float R, float r, int seg, int sides) {
    Mesh m;
    for (int i = 0; i <= seg; i++) {
        float a = 2 * PI * i / seg;
        Vec3 c(std::cos(a) * R, 0, std::sin(a) * R);
        for (int j = 0; j <= sides; j++) {
            float b = 2 * PI * j / sides;
            Vec3 n(std::cos(a) * std::cos(b), std::sin(b), std::sin(a) * std::cos(b));
            m.verts.push_back({c + n * r, n, {0, 0}});
        }
    }
    for (int i = 0; i < seg; i++)
        for (int j = 0; j < sides; j++) {
            uint32_t a = i * (sides + 1) + j, b = a + sides + 1;
            m.idx.insert(m.idx.end(), {a, a + 1, b, a + 1, b + 1, b});
        }
    m.computeBounds();
    return m;
}

} // namespace geo
} // namespace zmf
