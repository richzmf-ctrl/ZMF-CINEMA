// ZMF Reality Engine - procedural original music (theme, stingers, credits bed).
// Generated from seeded chord progressions; no third-party recordings are used.
#pragma once
#include <cstdint>
#include <vector>

namespace zmf {

enum class MusicMood { Theme, Tension, Light, Credits, Stinger };

// Mono samples at AUDIO_RATE.
std::vector<float> generateMusic(MusicMood mood, double seconds, uint64_t seed);
void mixInto(std::vector<float>& dst, const std::vector<float>& src, float gain, size_t offset = 0);

} // namespace zmf
