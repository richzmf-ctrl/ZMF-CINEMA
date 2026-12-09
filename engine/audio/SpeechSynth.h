// ZMF Reality Engine - ZMF VoiceDNA Synth: a local, parametric formant speech synthesizer.
//
// Pipeline: text normalisation -> lexicon + letter-to-sound rules -> phonemes ->
// prosody (durations, pitch accents, declination, question rises) -> Klatt-style
// cascade formant synthesis (glottal pulse source, aspiration, frication, bursts).
//
// It is fully deterministic and CPU-cheap (~100x real time on one core), and every
// VoiceDNA parameter maps to an audible, controllable property. It is not a neural
// voice and does not clone real voices: it sounds synthetic. Higher-fidelity local
// engines (Windows SAPI voices, Piper neural TTS) plug in through ISpeechBackend.
#pragma once
#include "Audio.h"
#include "../core/Json.h"
#include <string>
#include <vector>

namespace zmf {

struct VoiceParams {
    float pitchHz = 120.f;        // mean fundamental frequency
    float pitchRange = 1.0f;      // intonation range multiplier
    float formantScale = 1.0f;    // vocal tract length (>1 = shorter tract / brighter)
    float brightness = 0.5f;      // spectral tilt (0 dark .. 1 bright)
    float breathiness = 0.15f;    // aspiration mixed into voicing
    float rate = 1.0f;            // speaking speed multiplier
    float jitter = 0.01f;         // pitch period irregularity (vocal texture)
    float shimmer = 0.04f;        // amplitude irregularity
    float nasality = 0.1f;
    float vibrato = 0.0f;
    float creak = 0.0f;           // vocal fry at phrase ends
    float f1Shift = 0.f, f2Shift = 0.f;  // accent vowel-space shifts (Hz)
    float pauseScale = 1.0f;      // rhythm / cadence
    float emphasis = 0.5f;        // pitch accent strength
    uint64_t seed = 1;
    Json toJson() const;
    static VoiceParams fromJson(const Json& j);
};

enum class SpeechStyle { Normal, Whisper, Excited, Angry, Sad, Happy, Calm };

struct SpeechRequest {
    std::string text;
    VoiceParams voice;
    SpeechStyle style = SpeechStyle::Normal;
};

class ISpeechBackend {
public:
    virtual ~ISpeechBackend() = default;
    virtual const char* name() const = 0;
    virtual bool available() const = 0;
    virtual AudioClipPtr synthesize(const SpeechRequest& req) = 0;
};

class FormantSynth : public ISpeechBackend {
public:
    const char* name() const override { return "ZMF VoiceDNA Formant Synth"; }
    bool available() const override { return true; }
    AudioClipPtr synthesize(const SpeechRequest& req) override;
    // Duration estimate without generating samples (used for scheduling).
    static float estimateDuration(const std::string& text, float rate);
    static std::vector<std::string> phonemize(const std::string& text);  // for tests/debug
};

} // namespace zmf
