// ZMF Reality Engine - RGBA8 image and 2D canvas (UI, overlays, broadcast graphics).
#pragma once
#include <vector>
#include <string>
#include <cstdint>
#include "../core/Math.h"

namespace zmf {

inline uint32_t packRGBA(float r, float g, float b, float a = 1.f) {
    auto c = [](float v) { return (uint32_t)(saturate(v) * 255.f + 0.5f); };
    return c(r) | (c(g) << 8) | (c(b) << 16) | (c(a) << 24); // memory order R,G,B,A
}
inline uint32_t packColor(const Color& c) { return packRGBA(c.r, c.g, c.b, c.a); }

struct Image {
    int w = 0, h = 0;
    std::vector<uint32_t> px;
    Image() = default;
    Image(int w_, int h_, uint32_t fill = 0xFF000000) : w(w_), h(h_), px(size_t(w_) * h_, fill) {}
    void resize(int w_, int h_) { w = w_; h = h_; px.assign(size_t(w) * h, 0xFF000000); }
    uint32_t* row(int y) { return &px[size_t(y) * w]; }
    void downscaleFrom(const Image& src); // box filter to this image's size
    bool savePPM(const std::string& path) const;
    bool saveBMP(const std::string& path) const;
};

enum class FontSize { Small, Large };

// Immediate-mode 2D drawing into an Image with alpha blending.
class Canvas {
public:
    explicit Canvas(Image& img) : img_(img), clipX0_(0), clipY0_(0), clipX1_(img.w), clipY1_(img.h) {}
    Image& image() { return img_; }
    void setClip(int x0, int y0, int x1, int y1);
    void resetClip() { setClip(0, 0, img_.w, img_.h); }
    void fillRect(int x, int y, int w, int h, const Color& c);
    void rect(int x, int y, int w, int h, const Color& c, int t = 1);
    void gradientRect(int x, int y, int w, int h, const Color& top, const Color& bottom);
    void line(int x0, int y0, int x1, int y1, const Color& c);
    void fillCircle(int cx, int cy, int r, const Color& c);
    void circle(int cx, int cy, int r, const Color& c);
    int text(int x, int y, const std::string& s, const Color& c, FontSize fs = FontSize::Small, float scale = 1.f);
    static int textWidth(const std::string& s, FontSize fs = FontSize::Small, float scale = 1.f);
    static int lineHeight(FontSize fs = FontSize::Small, float scale = 1.f);
    // Word-wrapped text, returns height used.
    int textWrapped(int x, int y, int maxW, const std::string& s, const Color& c, FontSize fs = FontSize::Small, int maxLines = 100);
    void blit(const Image& src, int x, int y, int w, int h); // scaled nearest/bilinear
private:
    void blend(int x, int y, const Color& c, float cov);
    Image& img_;
    int clipX0_, clipY0_, clipX1_, clipY1_;
};

} // namespace zmf
