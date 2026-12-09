#include "Mixer.h"
#include <cmath>
#include <algorithm>

namespace zmf {

int Mixer::play(int speaker, AudioClipPtr clip, double start, float gain, bool whisper) {
    std::lock_guard<std::mutex> lk(m_);
    int id = nextId_++;
    voices_.push_back({id, speaker, std::move(clip), start, gain, whisper});
    return id;
}

void Mixer::clear() { std::lock_guard<std::mutex> lk(m_); voices_.clear(); }

void Mixer::prune(double now) {
    std::lock_guard<std::mutex> lk(m_);
    voices_.erase(std::remove_if(voices_.begin(), voices_.end(), [&](const Voice& v) { return !v.clip || v.start + v.clip->duration() < now - 1.0; }), voices_.end());
}

bool Mixer::speaking(int speaker, double t, float* open, float* round) const {
    std::lock_guard<std::mutex> lk(m_);
    for (auto& v : voices_) {
        if (v.speaker != speaker || !v.clip) continue;
        double rel = t - v.start;
        if (rel >= 0 && rel <= v.clip->duration()) {
            if (open || round) { float o, r; v.clip->visemeAt((float)rel, o, r); if (open) *open = o; if (round) *round = r; }
            return true;
        }
    }
    return false;
}

double Mixer::busyUntil(int speaker) const {
    std::lock_guard<std::mutex> lk(m_);
    double u = 0;
    for (auto& v : voices_) if (v.speaker == speaker && v.clip) u = std::max(u, v.start + v.clip->duration());
    return u;
}

void Mixer::setChannels(const std::vector<std::pair<int, std::string>>& speakers) {
    std::vector<DeskChannel> nd;
    for (auto& s : speakers) {
        DeskChannel c; c.speaker = s.first; c.label = s.second;
        if (auto* old = channel(s.first)) { c.volume = old->volume; c.mute = old->mute; }
        nd.push_back(c);
    }
    desk_ = nd;
}

DeskChannel* Mixer::channel(int speaker) {
    for (auto& c : desk_) if (c.speaker == speaker) return &c;
    return nullptr;
}

float Mixer::ambience(const std::string& type, double t) {
    noise_ = noise_ * 1664525u + 1013904223u;
    float n = ((noise_ >> 9) & 0xFFFF) / 32768.f - 1.f;
    lp1_ += (n - lp1_) * 0.02f;   // low rumble
    lp2_ += (n - lp2_) * 0.25f;   // hiss/water
    float hvac = lp1_ * 0.05f;
    if (type == "pool" || type == "yard") {
        float lap = 0.5f + 0.5f * (float)std::sin(t * 0.9) * (float)std::sin(t * 0.37 + 1.0);
        return hvac * 0.5f + lp2_ * 0.035f * lap + lp1_ * 0.04f;
    }
    if (type == "kitchen") return hvac + (float)std::sin(t * 2 * PI * 120) * 0.006f + lp2_ * 0.004f;
    if (type == "arena") return lp1_ * 0.08f + lp2_ * 0.01f;
    if (type == "diary") return hvac * 0.3f;
    return hvac;
}

void Mixer::render(double t0, int n, const ListenTarget& tg, const IAudioWorld& world, std::vector<float>& out) {
    out.assign(n, 0.f);
    if (tg.mode == ListenMode::Mute) return;
    std::vector<Voice> vs;
    { std::lock_guard<std::mutex> lk(m_); vs = voices_; }
    double t1 = t0 + double(n) / AUDIO_RATE;
    SpeakerInfo target;
    bool haveTarget = tg.mode == ListenMode::Mic && world.speakerInfo(tg.speaker, target);
    std::string room = tg.mode == ListenMode::Mic ? (haveTarget ? target.room : "") : tg.room;
    for (auto& v : vs) {
        if (!v.clip || v.start > t1 || v.start + v.clip->duration() < t0) continue;
        SpeakerInfo si;
        if (!world.speakerInfo(v.speaker, si)) continue;
        float g = 0;
        if (tg.mode == ListenMode::Mic) {
            if (!haveTarget) continue;
            if (v.speaker == tg.speaker) g = 1.f;
            else if (si.room == target.room) {
                float d = (si.micPos - target.micPos).length();
                g = d < 6.f ? 0.18f / (1.f + d * d) : 0.f;   // bleed: ~ -18 dB at 1 m
                if (v.whisper) g *= 0.35f;
            }
        } else {
            if (si.room == room) {
                float d = (si.micPos - tg.listener).length();
                g = 1.f / (1.f + 0.06f * d);
                if (v.whisper) g *= 0.45f;
            }
        }
        DeskChannel* ch = channel(v.speaker);
        if (ch) { if (ch->mute) g = 0; g *= ch->volume; }
        g *= v.gain;
        if (g <= 0.0005f) continue;
        long startIdx = (long)std::llround((v.start - t0) * AUDIO_RATE);
        for (int i = 0; i < n; i++) {
            long si2 = i - startIdx;
            if (si2 < 0 || si2 >= (long)v.clip->samples.size()) continue;
            out[i] += v.clip->samples[si2] * g;
        }
    }
    std::string ambType = world.roomType(room);
    float amb = tg.mode == ListenMode::Mic ? ambienceLevel * 0.4f : ambienceLevel;
    for (int i = 0; i < n; i++) {
        float s = out[i] + ambience(ambType, t0 + double(i) / AUDIO_RATE) * amb;
        s *= masterVolume;
        out[i] = std::tanh(s * 1.1f) / 1.1f * 1.05f; // gentle limiter
    }
}

void Mixer::updateMeters(double t, const IAudioWorld& world) {
    std::lock_guard<std::mutex> lk(m_);
    for (auto& c : desk_) { c.level *= 0.6f; c.speaking = false; }
    for (auto& v : voices_) {
        if (!v.clip) continue;
        double rel = t - v.start;
        if (rel < 0 || rel > v.clip->duration()) continue;
        for (auto& c : desk_) if (c.speaker == v.speaker) {
            float r = v.clip->rms((size_t)(rel * AUDIO_RATE), AUDIO_RATE / 20) * v.gain * c.volume * (c.mute ? 0.f : 1.f);
            c.level = std::max(c.level, r * 2.5f);
            c.speaking = true;
        }
    }
}

} // namespace zmf
