// ZMF Reality Engine - audio primitives.
#pragma once
#include <vector>
#include <string>
#include <memory>
#include <cstdint>

namespace zmf {

constexpr int AUDIO_RATE = 22050;   // engine-wide sample rate (speech-optimised, low CPU)

struct VisemeKey { float t; float open; float round; };

struct AudioClip {
    std::vector<float> samples;      // mono, AUDIO_RATE
    std::vector<VisemeKey> visemes;  // lip-sync track (seconds from clip start)
    float duration() const { return samples.size() / float(AUDIO_RATE); }
    void visemeAt(float t, float& open, float& round) const;
    float rms(size_t from, size_t count) const;
};
using AudioClipPtr = std::shared_ptr<AudioClip>;

bool writeWav(const std::string& path, const std::vector<float>& mono, int rate = AUDIO_RATE);
bool writeWavStereo16(const std::string& path, const std::vector<int16_t>& interleaved, int rate);
// Reads PCM16/float WAV, downmixes to mono and resamples to AUDIO_RATE.
bool readWav(const std::string& path, std::vector<float>& mono, int* srcRate = nullptr, std::string* err = nullptr);
std::vector<float> resampleLinear(const std::vector<float>& in, int fromRate, int toRate);
inline int16_t toPcm16(float v) { v = v < -1 ? -1 : (v > 1 ? 1 : v); return (int16_t)(v * 32767.f); }

} // namespace zmf
