// ZMF Reality Engine - virtual microphone network and production audio desk.
//
// Every active houseguest wears a virtual lapel mic. Speech is placed in the world
// at the speaker's mic; each mic channel hears its wearer at full level plus
// distance-attenuated bleed from nearby talkers in the same room (as real lapels do).
// Room buses mix every talker in a room relative to the room's camera plus ambience.
// All of this is simulation-only audio; nothing touches real microphones.
#pragma once
#include "Audio.h"
#include "../core/Math.h"
#include <vector>
#include <string>
#include <mutex>
#include <map>

namespace zmf {

struct SpeakerInfo {
    Vec3 micPos;
    std::string room;
    bool active = true;
};

class IAudioWorld {
public:
    virtual ~IAudioWorld() = default;
    virtual bool speakerInfo(int speaker, SpeakerInfo& out) const = 0;
    virtual std::string roomType(const std::string& room) const = 0;
};

enum class ListenMode { Auto, Room, Mic, Mute };

struct ListenTarget {
    ListenMode mode = ListenMode::Auto;
    std::string room;       // Room/Auto: room to monitor
    int speaker = -1;       // Mic: houseguest id
    Vec3 listener;          // camera position for room mixes
};

struct DeskChannel {
    int speaker = -1;
    std::string label;
    float volume = 1.f;
    bool mute = false;
    float level = 0.f;      // meter (RMS, linear) updated on render
    bool speaking = false;
};

class Mixer {
public:
    // Schedule a line of speech starting at simulation time 'start' (seconds).
    int play(int speaker, AudioClipPtr clip, double start, float gain = 1.f, bool whisper = false);
    // Render 'n' samples of program audio beginning at sim time t0, one sample = 1/AUDIO_RATE sim seconds.
    void render(double t0, int n, const ListenTarget& target, const IAudioWorld& world, std::vector<float>& out);
    // Lip sync / UI queries.
    bool speaking(int speaker, double t, float* open = nullptr, float* round = nullptr) const;
    double busyUntil(int speaker) const;
    void prune(double now);
    void clear();
    void updateMeters(double t, const IAudioWorld& world);

    std::vector<DeskChannel>& desk() { return desk_; }
    DeskChannel* channel(int speaker);
    void setChannels(const std::vector<std::pair<int, std::string>>& speakers);
    float masterVolume = 1.f;
    float ambienceLevel = 0.6f;
    size_t activeVoices() const { std::lock_guard<std::mutex> lk(m_); return voices_.size(); }

private:
    struct Voice { int id; int speaker; AudioClipPtr clip; double start; float gain; bool whisper; };
    float ambience(const std::string& type, double t);
    mutable std::mutex m_;
    std::vector<Voice> voices_;
    std::vector<DeskChannel> desk_;
    int nextId_ = 1;
    uint32_t noise_ = 12345;
    float lp1_ = 0, lp2_ = 0;
};

} // namespace zmf
