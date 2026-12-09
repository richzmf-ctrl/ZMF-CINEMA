#include "Music.h"
#include "Audio.h"
#include "../core/Math.h"
#include "../core/Rng.h"
#include <cmath>

namespace zmf {

static float midiHz(int n) { return 440.f * std::pow(2.f, (n - 69) / 12.f); }

std::vector<float> generateMusic(MusicMood mood, double seconds, uint64_t seed) {
    Rng rng(seed);
    size_t n = size_t(seconds * AUDIO_RATE);
    std::vector<float> out(n, 0.f);
    float bpm = mood == MusicMood::Tension ? 92 : mood == MusicMood::Light ? 112 : mood == MusicMood::Credits ? 100 : 104;
    double beat = 60.0 / bpm;
    // Progressions in scale degrees (minor for tension, major otherwise).
    static const int major[] = {0, 2, 4, 5, 7, 9, 11}, minor[] = {0, 2, 3, 5, 7, 8, 10};
    const int* sc = mood == MusicMood::Tension ? minor : major;
    int root = mood == MusicMood::Tension ? 45 : 48 + rng.irange(0, 4);
    std::vector<int> prog = mood == MusicMood::Tension ? std::vector<int>{0, 5, 3, 4} : std::vector<int>{0, 4, 5, 3};
    if (rng.chance(0.4f)) prog = mood == MusicMood::Tension ? std::vector<int>{0, 3, 5, 4} : std::vector<int>{0, 5, 3, 4};
    float twoPi = 6.2831853f;
    int barBeats = 4;
    double barLen = beat * barBeats;
    std::vector<int> melody;
    for (int i = 0; i < 16; i++) melody.push_back(rng.irange(0, 6));
    float lp = 0;
    for (size_t i = 0; i < n; i++) {
        double t = double(i) / AUDIO_RATE;
        int bar = int(t / barLen);
        int deg = prog[bar % prog.size()];
        double inBar = std::fmod(t, barLen);
        double inBeat = std::fmod(t, beat);
        int beatIdx = int(inBar / beat);
        // Pad chord (triad) with slow attack.
        float pad = 0;
        for (int k = 0; k < 3; k++) {
            int d = deg + k * 2;
            int note = root + 12 + sc[d % 7] + 12 * (d / 7);
            float f = midiHz(note);
            float ph = float(t) * f;
            pad += (std::sin(twoPi * ph) * 0.6f + std::sin(twoPi * ph * 2.003f) * 0.2f + (2 * (ph - std::floor(ph)) - 1) * 0.12f);
        }
        float env = std::min(1.f, float(inBar) * 2.f);
        pad *= 0.06f * env;
        // Bass on each beat.
        int bnote = root - 12 + sc[deg % 7];
        float bf = midiHz(bnote);
        float bass = std::sin(twoPi * float(t) * bf) * std::exp(-float(inBeat) * 3.f) * 0.22f;
        // Kick + hat
        float kick = 0, hat = 0;
        if (mood != MusicMood::Credits || bar > 0) {
            float kt = float(inBeat);
            if (beatIdx % 2 == 0 || mood == MusicMood::Theme) kick = std::sin(twoPi * (55.f * kt + 30.f * (1 - std::exp(-kt * 30.f)))) * std::exp(-kt * 9.f) * 0.35f;
            double half = std::fmod(t, beat / 2);
            float noise = rng.range(-1, 1);
            hat = noise * std::exp(-float(half) * 60.f) * 0.04f;
        }
        // Lead melody (8th notes) for theme/light.
        float lead = 0;
        if (mood == MusicMood::Theme || mood == MusicMood::Light || mood == MusicMood::Stinger) {
            int step = int(t / (beat / 2));
            int md = melody[step % melody.size()] + deg;
            int note = root + 24 + sc[md % 7] + 12 * (md / 7);
            float ph = float(t) * midiHz(note);
            float lt = float(std::fmod(t, beat / 2));
            lead = ((ph - std::floor(ph)) < 0.5f ? 1.f : -1.f) * std::exp(-lt * 5.f) * 0.05f;
        }
        float s = pad + bass + kick + hat + lead;
        lp += (s - lp) * 0.35f;
        out[i] = lp;
    }
    // Fades.
    size_t fade = std::min(n / 4, size_t(AUDIO_RATE * 1.5));
    for (size_t i = 0; i < fade; i++) { float g = float(i) / fade; out[i] *= g; out[n - 1 - i] *= g; }
    return out;
}

void mixInto(std::vector<float>& dst, const std::vector<float>& src, float gain, size_t offset) {
    if (dst.size() < offset + src.size()) dst.resize(offset + src.size(), 0.f);
    for (size_t i = 0; i < src.size(); i++) dst[offset + i] += src[i] * gain;
}

} // namespace zmf
