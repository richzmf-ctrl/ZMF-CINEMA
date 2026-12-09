#include "Image.h"
#include "FontData.h"
#include <cstdio>
#include <cstring>

namespace zmf {

void Image::downscaleFrom(const Image& src) {
    if (src.w == w && src.h == h) { px = src.px; return; }
    for (int y = 0; y < h; y++) {
        int sy0 = y * src.h / h, sy1 = std::max(sy0 + 1, (y + 1) * src.h / h);
        for (int x = 0; x < w; x++) {
            int sx0 = x * src.w / w, sx1 = std::max(sx0 + 1, (x + 1) * src.w / w);
            uint32_t r = 0, g = 0, b = 0, n = 0;
            for (int yy = sy0; yy < sy1; yy++)
                for (int xx = sx0; xx < sx1; xx++) {
                    uint32_t p = src.px[size_t(yy) * src.w + xx];
                    r += p & 255; g += (p >> 8) & 255; b += (p >> 16) & 255; n++;
                }
            px[size_t(y) * w + x] = (r / n) | ((g / n) << 8) | ((b / n) << 16) | 0xFF000000u;
        }
    }
}

bool Image::savePPM(const std::string& path) const {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) return false;
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    std::vector<uint8_t> row(size_t(w) * 3);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) { uint32_t p = px[size_t(y) * w + x]; row[x * 3] = p & 255; row[x * 3 + 1] = (p >> 8) & 255; row[x * 3 + 2] = (p >> 16) & 255; }
        fwrite(row.data(), 1, row.size(), f);
    }
    fclose(f);
    return true;
}

bool Image::saveBMP(const std::string& path) const {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) return false;
    int rowBytes = (w * 3 + 3) & ~3;
    uint32_t dataSize = rowBytes * h, fileSize = 54 + dataSize;
    uint8_t hdr[54] = {'B', 'M'};
    memcpy(hdr + 2, &fileSize, 4);
    uint32_t off = 54, dib = 40; memcpy(hdr + 10, &off, 4); memcpy(hdr + 14, &dib, 4);
    int32_t ww = w, hh = h; memcpy(hdr + 18, &ww, 4); memcpy(hdr + 22, &hh, 4);
    uint16_t planes = 1, bpp = 24; memcpy(hdr + 26, &planes, 2); memcpy(hdr + 28, &bpp, 2);
    memcpy(hdr + 34, &dataSize, 4);
    fwrite(hdr, 1, 54, f);
    std::vector<uint8_t> row(rowBytes, 0);
    for (int y = h - 1; y >= 0; y--) {
        for (int x = 0; x < w; x++) { uint32_t p = px[size_t(y) * w + x]; row[x * 3] = (p >> 16) & 255; row[x * 3 + 1] = (p >> 8) & 255; row[x * 3 + 2] = p & 255; }
        fwrite(row.data(), 1, rowBytes, f);
    }
    fclose(f);
    return true;
}

// ------------------------------------------------------------------ Canvas
void Canvas::setClip(int x0, int y0, int x1, int y1) {
    clipX0_ = std::max(0, x0); clipY0_ = std::max(0, y0);
    clipX1_ = std::min(img_.w, x1); clipY1_ = std::min(img_.h, y1);
}

inline void Canvas::blend(int x, int y, const Color& c, float cov) {
    if (x < clipX0_ || y < clipY0_ || x >= clipX1_ || y >= clipY1_) return;
    float a = c.a * cov;
    if (a <= 0.003f) return;
    uint32_t& p = img_.px[size_t(y) * img_.w + x];
    if (a >= 0.997f) { p = packRGBA(c.r, c.g, c.b, 1); return; }
    float r = (p & 255) / 255.f, g = ((p >> 8) & 255) / 255.f, b = ((p >> 16) & 255) / 255.f;
    p = packRGBA(lerpf(r, c.r, a), lerpf(g, c.g, a), lerpf(b, c.b, a), 1);
}

void Canvas::fillRect(int x, int y, int w, int h, const Color& c) {
    int x0 = std::max(x, clipX0_), y0 = std::max(y, clipY0_), x1 = std::min(x + w, clipX1_), y1 = std::min(y + h, clipY1_);
    if (c.a >= 0.997f) {
        uint32_t v = packColor(c);
        for (int yy = y0; yy < y1; yy++) { uint32_t* r = img_.row(yy); for (int xx = x0; xx < x1; xx++) r[xx] = v; }
        return;
    }
    for (int yy = y0; yy < y1; yy++) for (int xx = x0; xx < x1; xx++) blend(xx, yy, c, 1.f);
}
void Canvas::rect(int x, int y, int w, int h, const Color& c, int t) {
    fillRect(x, y, w, t, c); fillRect(x, y + h - t, w, t, c);
    fillRect(x, y + t, t, h - 2 * t, c); fillRect(x + w - t, y + t, t, h - 2 * t, c);
}
void Canvas::gradientRect(int x, int y, int w, int h, const Color& top, const Color& bottom) {
    for (int yy = 0; yy < h; yy++) fillRect(x, y + yy, w, 1, lerpColor(top, bottom, h > 1 ? float(yy) / (h - 1) : 0.f));
}
void Canvas::line(int x0, int y0, int x1, int y1, const Color& c) {
    int dx = std::abs(x1 - x0), dy = -std::abs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1, err = dx + dy;
    for (int guard = 0; guard < 10000; guard++) {
        blend(x0, y0, c, 1.f);
        if (x0 == x1 && y0 == y1) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}
void Canvas::fillCircle(int cx, int cy, int r, const Color& c) {
    for (int y = -r - 1; y <= r + 1; y++)
        for (int x = -r - 1; x <= r + 1; x++) {
            float d = std::sqrt(float(x * x + y * y)) - r;
            float cov = saturate(0.5f - d);
            if (cov > 0) blend(cx + x, cy + y, c, cov);
        }
}
void Canvas::circle(int cx, int cy, int r, const Color& c) {
    for (int y = -r - 1; y <= r + 1; y++)
        for (int x = -r - 1; x <= r + 1; x++) {
            float d = std::fabs(std::sqrt(float(x * x + y * y)) - r);
            float cov = saturate(1.f - d);
            if (cov > 0) blend(cx + x, cy + y, c, cov);
        }
}

int Canvas::lineHeight(FontSize fs, float scale) { return int((fs == FontSize::Small ? FONT_SMALL_H : FONT_LARGE_H) * scale); }
int Canvas::textWidth(const std::string& s, FontSize fs, float scale) {
    int cw = fs == FontSize::Small ? FONT_SMALL_W : FONT_LARGE_W;
    return int(s.size() * cw * scale);
}

int Canvas::text(int x, int y, const std::string& s, const Color& c, FontSize fs, float scale) {
    const unsigned char* data = fs == FontSize::Small ? FONT_SMALL_DATA : FONT_LARGE_DATA;
    int cw = fs == FontSize::Small ? FONT_SMALL_W : FONT_LARGE_W;
    int ch = fs == FontSize::Small ? FONT_SMALL_H : FONT_LARGE_H;
    int dw = std::max(1, int(cw * scale)), dh = std::max(1, int(ch * scale));
    int pen = x;
    for (unsigned char chr : s) {
        int g = (chr >= 32 && chr < 127) ? chr - 32 : ('?' - 32);
        const unsigned char* gl = data + size_t(g) * cw * ch;
        if (pen + dw >= clipX0_ && pen < clipX1_ && y + dh >= clipY0_ && y < clipY1_) {
            for (int yy = 0; yy < dh; yy++) {
                int sy = std::min(ch - 1, int(yy / scale));
                for (int xx = 0; xx < dw; xx++) {
                    int sx = std::min(cw - 1, int(xx / scale));
                    unsigned char cov = gl[sy * cw + sx];
                    if (cov) blend(pen + xx, y + yy, c, cov / 255.f);
                }
            }
        }
        pen += dw;
    }
    return pen - x;
}

int Canvas::textWrapped(int x, int y, int maxW, const std::string& s, const Color& c, FontSize fs, int maxLines) {
    int cw = textWidth("a", fs), lh = lineHeight(fs) + 2;
    int maxChars = std::max(1, maxW / std::max(1, cw));
    size_t pos = 0; int lines = 0;
    while (pos < s.size() && lines < maxLines) {
        size_t end = std::min(s.size(), pos + maxChars);
        if (end < s.size()) { size_t sp = s.rfind(' ', end); if (sp != std::string::npos && sp > pos) end = sp; }
        std::string ln = s.substr(pos, end - pos);
        size_t nl = ln.find('\n');
        if (nl != std::string::npos) { ln = ln.substr(0, nl); end = pos + nl; }
        if (lines == maxLines - 1 && end < s.size() && ln.size() > 3) ln = ln.substr(0, ln.size() - 3) + "...";
        text(x, y + lines * lh, ln, c, fs);
        pos = end;
        while (pos < s.size() && (s[pos] == ' ' || s[pos] == '\n')) pos++;
        lines++;
    }
    return lines * lh;
}

void Canvas::blit(const Image& src, int x, int y, int w, int h) {
    if (src.w == 0 || src.h == 0 || w <= 0 || h <= 0) return;
    int x0 = std::max(x, clipX0_), y0 = std::max(y, clipY0_), x1 = std::min(x + w, clipX1_), y1 = std::min(y + h, clipY1_);
    for (int yy = y0; yy < y1; yy++) {
        int sy = (yy - y) * src.h / h;
        uint32_t* dst = img_.row(yy);
        const uint32_t* s = &src.px[size_t(sy) * src.w];
        for (int xx = x0; xx < x1; xx++) dst[xx] = s[(xx - x) * src.w / w] | 0xFF000000u;
    }
}

} // namespace zmf
