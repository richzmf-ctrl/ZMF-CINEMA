// WorldFamilyTree RTV - JARVIS Episode Editor.
// Builds an episode from events that actually happened in the simulation:
// scenes are cut from the recorded program feed (DVR). Moments that were not
// recorded are shown as clearly labelled "RECONSTRUCTED SUMMARY" cards with
// synthesized narration - never as fake footage.
#pragma once
#include "sim/World.h"
#include "video/Ffmpeg.h"
#include <functional>

namespace zmf {

struct DvrSegment { std::string file; double start = 0, end = 0; };
struct DvrSample { double streamT = 0, simT = 0; float scale = 1; int camera = 0; };
struct DvrSession {
    std::string dir;
    std::vector<DvrSegment> segments;
    std::vector<DvrSample> timeline;
    static std::vector<DvrSession> scan(const std::string& dvrRoot);
    // stream time where the program feed showed sim time t (-1 if not recorded)
    double streamTimeFor(double simT) const;
};

struct EpisodeScene {
    double simStart = 0, simEnd = 0;
    std::string title, room, type;
    std::vector<int> eventIds;
    float importance = 0;
    bool footage = false;          // true: real recorded program feed
    double streamStart = 0, streamEnd = 0; int session = -1;
    bool accelerated = false;
};

struct EpisodeRecord {
    std::string id, title, summary, kind, file, thumbnail, subtitles, status;
    int season = 1, number = 1;
    double duration = 0, created = 0, simStart = 0, simEnd = 0;
    int scenesWithFootage = 0, reconstructedScenes = 0;
    bool published = false;
    std::vector<std::string> highlights;
    Json toJson() const;
    static EpisodeRecord fromJson(const Json& j);
};

struct EpisodeInput {
    std::string seasonTitle; int season = 1, number = 1;
    std::string kind = "weekly";   // premiere, weekly, hoh, veto, eviction, finale, reunion, highlights
    double simStart = 0, simEnd = 0;
    double targetSeconds = 600;
    int width = 854, height = 480, fps = 24;
    std::vector<GameEvent> events;
    std::vector<DialogueLine> lines;
    std::vector<std::string> names, firstNames, labels;  // per houseguest
    std::vector<std::string> previously;                 // recap bullets from the previous episode
    std::string nextTime;                                // teaser for the next episode
    VoiceParams hostVoice;
    uint64_t seed = 1;
};

class EpisodeProducer {
public:
    EpisodeProducer(const FfmpegInfo& ff, const std::string& outDir, const std::string& dvrRoot, const std::string& workDir);
    bool produce(const EpisodeInput& in, EpisodeRecord& rec, std::string& log, std::function<void(float, const std::string&)> progress = nullptr);
    // Outline only (used by the producer UI before encoding).
    std::vector<EpisodeScene> outline(const EpisodeInput& in, const std::vector<DvrSession>& dvr, std::string& title, std::string& summary) const;
private:
    bool card(const std::string& name, const std::vector<std::string>& lines, const std::string& headline, const std::string& tag,
              const std::vector<float>& audio, double seconds, const EpisodeInput& in, std::string& piece, std::string& log);
    FfmpegInfo ff_;
    std::string out_, dvr_, work_;
};

} // namespace zmf
