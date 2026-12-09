#include "Audio.h"
#include <cstdio>
#include <cstring>
#include <cmath>
#include <algorithm>

namespace zmf {

void AudioClip::visemeAt(float t, float& open, float& round) const {
    open = 0; round = 0;
    if (visemes.empty() || t < 0 || t > duration()) return;
    auto it = std::upper_bound(visemes.begin(), visemes.end(), t, [](float v, const VisemeKey& k) { return v < k.t; });
    if (it == visemes.begin()) { open = it->open; round = it->round; return; }
    if (it == visemes.end()) { open = visemes.back().open; round = visemes.back().round; return; }
    const VisemeKey& a = *(it - 1); const VisemeKey& b = *it;
    float u = (t - a.t) / std::max(1e-4f, b.t - a.t);
    open = a.open + (b.open - a.open) * u;
    round = a.round + (b.round - a.round) * u;
}

float AudioClip::rms(size_t from, size_t count) const {
    if (from >= samples.size()) return 0;
    count = std::min(count, samples.size() - from);
    double s = 0;
    for (size_t i = 0; i < count; i++) s += samples[from + i] * samples[from + i];
    return count ? (float)std::sqrt(s / count) : 0.f;
}

static void put32(FILE* f, uint32_t v) { fwrite(&v, 4, 1, f); }
static void put16(FILE* f, uint16_t v) { fwrite(&v, 2, 1, f); }

bool writeWav(const std::string& path, const std::vector<float>& mono, int rate) {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) return false;
    uint32_t dataBytes = (uint32_t)mono.size() * 2;
    fwrite("RIFF", 1, 4, f); put32(f, 36 + dataBytes); fwrite("WAVEfmt ", 1, 8, f);
    put32(f, 16); put16(f, 1); put16(f, 1); put32(f, rate); put32(f, rate * 2); put16(f, 2); put16(f, 16);
    fwrite("data", 1, 4, f); put32(f, dataBytes);
    std::vector<int16_t> pcm(mono.size());
    for (size_t i = 0; i < mono.size(); i++) pcm[i] = toPcm16(mono[i]);
    fwrite(pcm.data(), 2, pcm.size(), f);
    fclose(f);
    return true;
}

bool writeWavStereo16(const std::string& path, const std::vector<int16_t>& s, int rate) {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) return false;
    uint32_t dataBytes = (uint32_t)s.size() * 2;
    fwrite("RIFF", 1, 4, f); put32(f, 36 + dataBytes); fwrite("WAVEfmt ", 1, 8, f);
    put32(f, 16); put16(f, 1); put16(f, 2); put32(f, rate); put32(f, rate * 4); put16(f, 4); put16(f, 16);
    fwrite("data", 1, 4, f); put32(f, dataBytes);
    fwrite(s.data(), 2, s.size(), f);
    fclose(f);
    return true;
}

std::vector<float> resampleLinear(const std::vector<float>& in, int fromRate, int toRate) {
    if (fromRate == toRate || in.empty()) return in;
    size_t n = (size_t)((double)in.size() * toRate / fromRate);
    std::vector<float> out(n);
    // Simple anti-alias: average when downsampling heavily.
    double step = double(fromRate) / toRate;
    for (size_t i = 0; i < n; i++) {
        double src = i * step;
        size_t a = (size_t)src;
        if (step > 1.5) {
            size_t b = std::min(in.size(), (size_t)(src + step));
            double s = 0; size_t c = 0;
            for (size_t k = a; k < b; k++) { s += in[k]; c++; }
            out[i] = c ? float(s / c) : 0.f;
        } else {
            double fr = src - a;
            float v0 = in[std::min(a, in.size() - 1)], v1 = in[std::min(a + 1, in.size() - 1)];
            out[i] = float(v0 + (v1 - v0) * fr);
        }
    }
    return out;
}

bool readWav(const std::string& path, std::vector<float>& mono, int* srcRate, std::string* err) {
    FILE* f = fopen(path.c_str(), "rb");
    if (!f) { if (err) *err = "cannot open"; return false; }
    std::vector<uint8_t> d;
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    d.resize(sz); if (fread(d.data(), 1, sz, f) != (size_t)sz) { fclose(f); return false; }
    fclose(f);
    if (sz < 44 || memcmp(d.data(), "RIFF", 4) || memcmp(d.data() + 8, "WAVE", 4)) { if (err) *err = "not a RIFF/WAVE file"; return false; }
    size_t p = 12; int fmt = 0, ch = 0, rate = 0, bits = 0;
    const uint8_t* data = nullptr; size_t dataLen = 0;
    while (p + 8 <= d.size()) {
        uint32_t len; memcpy(&len, &d[p + 4], 4);
        if (!memcmp(&d[p], "fmt ", 4)) {
            uint16_t v16; memcpy(&v16, &d[p + 8], 2); fmt = v16; memcpy(&v16, &d[p + 10], 2); ch = v16;
            uint32_t r; memcpy(&r, &d[p + 12], 4); rate = (int)r; memcpy(&v16, &d[p + 22], 2); bits = v16;
            if (fmt == 0xFFFE && len >= 26) { memcpy(&v16, &d[p + 32], 2); fmt = v16; }
        } else if (!memcmp(&d[p], "data", 4)) { data = &d[p + 8]; dataLen = std::min<size_t>(len, d.size() - p - 8); }
        p += 8 + len + (len & 1);
    }
    if (!data || ch <= 0 || rate <= 0) { if (err) *err = "missing fmt/data chunk"; return false; }
    size_t bps = bits / 8, frames = dataLen / (bps * ch);
    std::vector<float> m(frames);
    for (size_t i = 0; i < frames; i++) {
        float s = 0;
        for (int c = 0; c < ch; c++) {
            const uint8_t* q = data + (i * ch + c) * bps;
            float v = 0;
            if (fmt == 1 && bits == 16) { int16_t x; memcpy(&x, q, 2); v = x / 32768.f; }
            else if (fmt == 1 && bits == 24) { int32_t x = (q[0] << 8) | (q[1] << 16) | (q[2] << 24); v = (x >> 8) / 8388608.f; }
            else if (fmt == 1 && bits == 32) { int32_t x; memcpy(&x, q, 4); v = x / 2147483648.f; }
            else if (fmt == 1 && bits == 8) { v = (q[0] - 128) / 128.f; }
            else if (fmt == 3 && bits == 32) { float x; memcpy(&x, q, 4); v = x; }
            else { if (err) *err = "unsupported sample format"; return false; }
            s += v;
        }
        m[i] = s / ch;
    }
    if (srcRate) *srcRate = rate;
    mono = resampleLinear(m, rate, AUDIO_RATE);
    return true;
}

} // namespace zmf
