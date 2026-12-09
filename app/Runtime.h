// WorldFamilyTree RTV - application runtime shared by the Windows app and the
// headless server: owns the simulation, the live feed, the network database,
// the streaming server and the automatic episode production.
#pragma once
#include "sim/World.h"
#include "sim/Season.h"
#include "sim/Conversation.h"
#include "production/Broadcast.h"
#include "production/Episodes.h"
#include "family/FamilyTree.h"
#include "family/VoiceDNA.h"
#include "cast/Casting.h"
#include "net/Database.h"
#include "ai/LocalLLM.h"
#include "net/Net.h"
#include "video/Ffmpeg.h"
#include <atomic>
#include <deque>
#include <mutex>
#include <thread>

namespace zmf {

enum class TimeMode { Reality, Accelerated, Broadcast, Pause };
const char* timeModeName(TimeMode m);
enum class Quality { Eco, Standard, Ultra };
const char* qualityName(Quality q);

struct RuntimeConfig {
    std::string dataDir;          // read-only content (houses, sample gedcom, web app)
    std::string runtimeDir;       // writable state (db, hls, dvr, episodes, logs)
    std::string gedcomPath;       // optional user GEDCOM (otherwise the labelled demo family)
    int castSize = 12;
    uint64_t seed = 0;            // 0 = random per season
    TimeMode timeMode = TimeMode::Reality;
    float accelerated = 60;       // speed in accelerated mode
    bool autoSlowForEvents = true;// accelerated mode drops to real time for ceremonies/competitions
    Quality quality = Quality::Eco;
    bool autoQuality = true;      // benchmark at startup
    bool stream = true;           // live HLS + DVR via FFmpeg
    bool dvr = true;
    int dvrLimitMB = 4096;        // rolling DVR storage limit
    bool server = true;
    std::string bindAddress = "0.0.0.0";
    int port = 8642;
    bool lanOnly = true;          // refuse non-private client addresses
    bool useLLM = false;          // optional local llama-server
    int llmPort = 8080;
    bool autoEpisodes = true;
    bool requireEpisodeApproval = false;
    int episodeMinutes = 10;
    bool synthesizeSpeech = true;
    bool resume = true;           // recover from the latest checkpoint
};

struct PerfStats {
    double simStepMs = 0, renderMs = 0, frameMs = 0, feedFps = 0, simSpeed = 0;
    int64_t framesEncoded = 0;
    SystemStats sys;
    int linesSynth = 0;
    double benchmarkMs = 0;
};

struct PreviewFrame { Image img; double simTime = -1; double wall = 0; };

class Runtime {
public:
    Runtime();
    ~Runtime();
    bool start(const RuntimeConfig& cfg, std::string& err);
    void stop();
    bool running() const { return running_; }

    // Everything that touches the world must hold this lock.
    std::recursive_mutex worldMutex;
    World world;
    std::unique_ptr<Season> season;
    std::unique_ptr<Broadcast> broadcast;
    FamilyTree tree;
    VoiceDNA voices;
    ContestantRegistry registry;
    Database db;
    std::unique_ptr<LocalLLM> llm;
    FfmpegInfo ffmpeg;
    RuntimeConfig cfg;
    int seasonId = -1;
    HouseDef house;
    Theme theme;
    std::string castingReport, gedcomReport;

    // Controls (thread safe)
    void setTimeMode(TimeMode m);
    TimeMode timeMode() const { return mode_; }
    float currentTimeScale() const { return scaleNow_; }
    void setAcceleration(float x) { cfg.accelerated = std::max(1.f, std::min(600.f, x)); }
    void setProgramCamera(int n);
    void setListen(const ListenTarget& t);
    ListenTarget listen() const;
    bool checkpointNow(std::string& err);
    bool produceEpisodeNow(const std::string& kind, std::string& msg);
    bool approveEpisode(const std::string& id);
    double benchmark(int frames = 12);
    void applyQuality(Quality q);
    Json statusJson(bool spoilerFree);
    Json houseguestsJson(bool spoilerFree);
    Json relationshipsJson(bool spoilerFree);
    Json episodesJson();
    PerfStats perf() const { std::lock_guard<std::mutex> lk(perfM_); return perf_; }
    bool latestProgram(Image& out, double& simTime);
    bool previewFor(int cam, Image& out, double& simTime);
    // Local monitor audio (Windows window): pull mono samples at AUDIO_RATE.
    size_t pullMonitorAudio(float* dst, size_t n);
    bool monitorAudio = false;

    // Pairing for phones
    std::string pairingCode();
    std::string pair(const std::string& code, const std::string& deviceName, std::string& err);
    bool authorize(const HttpRequest& rq, DeviceRecord* dev);
    std::string lanUrl() const;
    std::string episodeStatus() const { std::lock_guard<std::mutex> lk(epM_); return episodeStatus_; }

    // Producer tools
    void setQuality(Quality q) { applyQuality(q); restartEncoder_ = true; }
    Json storageJson();
    int purgeOldDvr();                       // deletes DVR sessions other than the live one; returns files removed
    bool exportGedcom(std::string& path, std::string& err);
    bool previewVoice(int hg, std::string& err);   // plays a VoiceDNA sample on the local monitor
    int feedWidth() const { return feedW_; }
    int feedHeight() const { return feedH_; }
    int feedFps() const { return feedFps_; }

    std::vector<std::string> log() const;
    void note(const std::string& s);

private:
    bool loadContent(std::string& err);
    bool newSeason(std::string& err);
    void simLoop();
    void feedLoop();
    void episodeLoop();
    void archiveNew();
    void enforceDvrLimit();
    void queueEpisode(const std::string& kind, double simStart, double simEnd);
    EpisodeInput buildEpisodeInput(const std::string& kind, double simStart, double simEnd);
    HttpResponse handle(const HttpRequest& rq);
    HttpResponse serveStatic(const std::string& path);

    std::atomic<bool> running_{false};
    std::atomic<TimeMode> mode_{TimeMode::Reality};
    std::atomic<float> scaleNow_{1};
    std::atomic<bool> restartEncoder_{false}, streaming_{false};
    std::thread simThread_, feedThread_, epThread_;
    std::unique_ptr<HttpServer> http_;
public:
    bool serverRunning() const { return http_ != nullptr; }
private:
    std::unique_ptr<LiveEncoder> encoder_;
    std::unique_ptr<ThreadPool> pool_;
    std::unique_ptr<SoftwareRenderer> renderer_;
    std::string dvrSession_;
    FILE* timelineFile_ = nullptr;
    FILE* transcriptFile_ = nullptr;
    int feedW_ = 640, feedH_ = 360, feedFps_ = 12, lodBias_ = 1, previewEvery_ = 3;
    std::mutex renderM_;
    mutable std::mutex frameM_, perfM_, epM_, logM_, audioM_, pairM_;
    Image program_; double programSim_ = -1;
    std::map<int, PreviewFrame> previews_;
    PerfStats perf_;
    ListenTarget listen_;
    std::deque<float> monitor_, preview_;
    double audioClock_ = -1;
    size_t archivedEvents_ = 0; int archivedLine_ = 0;
    double lastCheckpointWall_ = 0;
    Phase lastPhase_ = Phase::MoveIn;
    double phaseMark_ = 0;          // sim time of the previous episode boundary
    int episodeNumber_ = 1;
    struct EpJob { std::string kind; double a, b; };
    std::deque<EpJob> epJobs_;
    std::string episodeStatus_ = "idle";
    std::vector<std::string> recap_;
    std::string pairCode_; double pairCodeExpires_ = 0; int pairFailures_ = 0; double pairLockUntil_ = 0;
    std::deque<std::string> log_;
};

std::string defaultDataDir();
std::string defaultRuntimeDir();

} // namespace zmf
