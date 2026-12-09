#include "Runtime.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <sstream>

namespace zmf {

const char* timeModeName(TimeMode m) { static const char* n[] = {"reality", "accelerated", "broadcast", "pause"}; return n[int(m)]; }
const char* qualityName(Quality q) { static const char* n[] = {"eco", "standard", "ultra"}; return n[int(q)]; }

std::string defaultDataDir() {
    std::string e = exeDirectory();
    for (auto c : {joinPath(e, "data"), joinPath(e, "../data"), joinPath(e, "../../data"), std::string("data")})
        if (fileExists(joinPath(c, "houses/generations_house.json"))) return c;
    return joinPath(e, "data");
}
std::string defaultRuntimeDir() {
#ifdef _WIN32
    const char* la = getenv("LOCALAPPDATA");
    if (la) return joinPath(la, "WorldFamilyTreeRTV");
#endif
    return joinPath(exeDirectory(), "runtime");
}

Runtime::Runtime() {}
Runtime::~Runtime() { stop(); }

void Runtime::note(const std::string& s) {
    ZLOG_I("%s", s.c_str());
    std::lock_guard<std::mutex> lk(logM_);
    log_.push_back(isoTimestamp() + "  " + s);
    while (log_.size() > 300) log_.pop_front();
}
std::vector<std::string> Runtime::log() const { std::lock_guard<std::mutex> lk(logM_); return {log_.begin(), log_.end()}; }

// ---------------------------------------------------------------- startup
bool Runtime::loadContent(std::string& err) {
    std::string hj;
    std::string custom = db.value("house_json");
    if (!custom.empty()) hj = custom;
    else if (!readFile(joinPath(cfg.dataDir, "houses/generations_house.json"), hj)) { err = "missing data/houses/generations_house.json"; return false; }
    std::string perr;
    Json j = Json::parse(hj, &perr);
    if (!HouseDef::fromJson(j, house, err)) return false;
    std::string themeJson = db.value("theme_json");
    theme = themeJson.empty() ? Theme::defaultTheme() : Theme::fromJson(Json::parse(themeJson));
    // Genealogy (separate store) -> VoiceDNA -> registry.
    Json t = db.familyTree();
    if (t.isObject() && cfg.gedcomPath.empty()) tree.fromJson(t);
    else {
        std::string path = cfg.gedcomPath.empty() ? joinPath(cfg.dataDir, "sample/demo_family.ged") : cfg.gedcomPath;
        std::string ged;
        if (!readFile(path, ged)) { err = "cannot read GEDCOM " + path; return false; }
        tree = FamilyTree();
        if (!tree.importGedcom(ged, gedcomReport)) { err = "GEDCOM import failed: " + gedcomReport; return false; }
        db.saveFamilyTree(tree.toJson());
        note("Imported GEDCOM " + path + ": " + gedcomReport);
    }
    Json v = db.voiceDNA();
    if (v.isObject() && cfg.gedcomPath.empty()) voices.fromJson(v);
    else { voices.regenerate(tree); db.saveVoiceDNA(voices.toJson()); }
    Json all = db.contestants();
    if (all.isArray() && all.size()) registry.fromJson(all);
    return true;
}

bool Runtime::newSeason(std::string& err) {
    int number = (int)db.seasons().size() + 1;
    uint64_t seed = cfg.seed ? cfg.seed + number : (uint64_t)unixTime() * 2654435761ull;
    CastingRequest req; req.slots = std::max(8, std::min(24, cfg.castSize)); req.seed = seed;
    req.seasonType = number > 1 ? "standard" : "standard";
    auto choices = CastingDirector().cast(req, tree, voices, registry, 2026, castingReport);
    std::vector<Contestant> cast;
    for (auto& c : choices) if (auto* ct = registry.get(c.contestantId)) cast.push_back(*ct);
    if (cast.size() < 4) { err = "casting produced too few houseguests"; return false; }
    for (auto& c : cast) db.upsertContestant(c.id, c.toJson());
    WorldConfig wc; wc.seed = seed; wc.synthesizeSpeech = cfg.synthesizeSpeech; wc.useLLM = cfg.useLLM;
    world.season = nullptr;
    season.reset();
    if (!world.init(house, theme, cast, wc, err)) return false;
    SeasonConfig sc; sc.seed = seed ^ 0x5eedull; sc.seasonNumber = number;
    if (number > 1) sc.title = strf("WORLDFAMILYTREE BIG BROTHER - SEASON %d", number);
    season = std::make_unique<Season>(world, sc);
    world.season = season.get();
    season->start();
    Json castJson = Json::array(); for (auto& c : cast) castJson.push(c.toJson());
    Json conf = Json::object(); conf["seed"] = strf("%llu", (unsigned long long)seed); conf["castSize"] = (int)cast.size();
    seasonId = db.createSeason(sc.title, conf, house.toJson(), castJson);
    episodeNumber_ = 1; phaseMark_ = world.time; recap_.clear(); archivedEvents_ = 0; archivedLine_ = 0;
    note(strf("Season %d started (%s): %s", number, sc.title.c_str(), castingReport.c_str()));
    return true;
}

static Json checkpointJson(Runtime& r, int episodeNumber, double phaseMark, const std::vector<std::string>& recap) {
    Json j = Json::object();
    j["version"] = 1; j["seasonId"] = r.seasonId;
    Json cast = Json::array();
    for (auto& h : r.world.hgs) { Contestant* c = r.registry.get(h.contestantId); if (c) cast.push(c->toJson()); }
    j["cast"] = cast;
    j["seed"] = strf("%llu", (unsigned long long)r.world.cfg.seed);
    j["seasonNumber"] = r.season->cfg.seasonNumber; j["title"] = r.season->cfg.title;
    j["world"] = r.world.saveState();
    j["episodeNumber"] = episodeNumber; j["phaseMark"] = phaseMark;
    Json rc = Json::array(); for (auto& s : recap) rc.push(s); j["recap"] = rc;
    return j;
}

bool Runtime::start(const RuntimeConfig& c, std::string& err) {
    cfg = c;
    if (cfg.dataDir.empty()) cfg.dataDir = defaultDataDir();
    if (cfg.runtimeDir.empty()) cfg.runtimeDir = defaultRuntimeDir();
    for (auto d : {"", "hls", "dvr", "episodes", "work", "logs", "previews"}) makeDirs(joinPath(cfg.runtimeDir, d));
    logSetFile(joinPath(cfg.runtimeDir, "logs/rtv.log"));
    if (!db.open(joinPath(cfg.runtimeDir, "network.db"), err)) return false;
    ffmpeg = probeFfmpeg(joinPath(cfg.dataDir, "../tools"));
    note(ffmpeg.exe.empty() ? "FFmpeg not found: live streaming and MP4 export disabled until it is installed." : "FFmpeg: " + ffmpeg.exe + " (" + ffmpeg.h264Encoder + ")");
    if (!loadContent(err)) return false;
    if (cfg.useLLM) {
        LLMConfig lc; lc.port = cfg.llmPort;
        llm = std::make_unique<LocalLLM>(lc);
        if (llm->probe()) note("Local LLM (llama-server) available on 127.0.0.1:" + std::to_string(cfg.llmPort));
        else note("Local LLM not reachable; using the built-in JARVIS dialogue grammar.");
    }
    // Crash/shutdown recovery from the latest checkpoint.
    bool resumed = false;
    int sid; double st; std::string state;
    if (cfg.resume && db.latestCheckpoint(sid, st, state)) {
        Json j = Json::parse(state);
        std::vector<Contestant> cast;
        for (auto& cj : j.get("cast").items()) { cast.push_back(Contestant::fromJson(cj)); if (!registry.get(cast.back().id)) registry.create(cast.back()); }
        WorldConfig wc; wc.seed = strtoull(j.get("seed").str().c_str(), nullptr, 10); wc.synthesizeSpeech = cfg.synthesizeSpeech; wc.useLLM = cfg.useLLM;
        std::string e2;
        if (!cast.empty() && world.init(house, theme, cast, wc, e2)) {
            SeasonConfig sc; sc.seed = wc.seed ^ 0x5eedull; sc.seasonNumber = j.get("seasonNumber").i(1); sc.title = j.get("title").str(sc.title);
            season = std::make_unique<Season>(world, sc);
            world.season = season.get();
            if (world.loadState(j.get("world"), e2)) {
                seasonId = sid; episodeNumber_ = j.get("episodeNumber").i(1); phaseMark_ = j.get("phaseMark").num();
                for (auto& r : j.get("recap").items()) recap_.push_back(r.str());
                archivedEvents_ = world.events.size();
                resumed = true;
                note(strf("Recovered season %d from checkpoint at %s (the house was offline while the program was closed; no footage exists for that time).", sid, world.clockString().c_str()));
                world.addEvent("recovery", "The live feeds resume after the network was offline.", {}, 0.2f);
            } else note("Checkpoint could not be loaded (" + e2 + "); starting a new season.");
        } else note("Latest checkpoint has no usable cast (" + e2 + "); starting a new season.");
    }
    if (!resumed && !newSeason(err)) return false;
    lastPhase_ = season->phase();
    world.llm = llm.get();
    broadcast = std::make_unique<Broadcast>(world);
    broadcast->initCameras();
    pool_ = std::make_unique<ThreadPool>();
    renderer_ = std::make_unique<SoftwareRenderer>(pool_.get());
    if (cfg.autoQuality) {
        double ms = benchmark(8);
        Quality q = ms < 35 ? Quality::Ultra : ms < 70 ? Quality::Standard : Quality::Eco;
        note(strf("Benchmark: %.1f ms per 640x360 frame -> %s mode", ms, qualityName(q)));
        cfg.quality = q;
    }
    applyQuality(cfg.quality);
    mode_ = cfg.timeMode;
    running_ = true;
    lastCheckpointWall_ = nowSeconds();
    simThread_ = std::thread([this] { simLoop(); });
    feedThread_ = std::thread([this] { feedLoop(); });
    epThread_ = std::thread([this] { episodeLoop(); });
    if (cfg.server) {
        http_ = std::make_unique<HttpServer>();
        std::string herr;
        if (!http_->start(cfg.bindAddress, cfg.port, [this](const HttpRequest& rq) { return handle(rq); }, herr)) { note("Streaming server not started: " + herr); http_.reset(); }
        else note("RTV+ server: " + lanUrl() + "  (pair a device with code " + pairingCode() + ")");
    }
    return true;
}

void Runtime::stop() {
    if (!running_) return;
    std::string err;
    checkpointNow(err);
    running_ = false;
    if (simThread_.joinable()) simThread_.join();
    if (feedThread_.joinable()) feedThread_.join();
    { std::lock_guard<std::mutex> lk(epM_); epJobs_.clear(); }
    if (epThread_.joinable()) epThread_.join();
    if (http_) http_->stop();
    streaming_ = false;
    if (encoder_) encoder_->stop();
    if (timelineFile_) { fclose(timelineFile_); timelineFile_ = nullptr; }
    note("Runtime stopped cleanly; state checkpointed.");
    db.close();
}

void Runtime::applyQuality(Quality q) {
    cfg.quality = q;
    switch (q) {
        case Quality::Eco: feedW_ = 640; feedH_ = 360; feedFps_ = 12; lodBias_ = 1; previewEvery_ = 6; break;
        case Quality::Standard: feedW_ = 854; feedH_ = 480; feedFps_ = 15; lodBias_ = 0; previewEvery_ = 4; break;
        case Quality::Ultra: feedW_ = 1280; feedH_ = 720; feedFps_ = 20; lodBias_ = 0; previewEvery_ = 3; break;
    }
}

double Runtime::benchmark(int frames) {
    Broadcast::Snapshot s;
    std::lock_guard<std::mutex> rk(renderM_);   // the renderer is shared with the feed thread
    { std::lock_guard<std::recursive_mutex> lk(worldMutex); broadcast->buildSnapshot(s, 1, 1); }
    Image img(640, 360);
    double t0 = nowSeconds();
    for (int i = 0; i < frames; i++) broadcast->renderFrame(*renderer_, s, img);
    double ms = (nowSeconds() - t0) * 1000 / frames;
    std::lock_guard<std::mutex> lk(perfM_); perf_.benchmarkMs = ms;
    return ms;
}

// ---------------------------------------------------------------- controls
void Runtime::setTimeMode(TimeMode m) { mode_ = m; note(std::string("Time mode: ") + timeModeName(m)); }
void Runtime::setProgramCamera(int n) {
    std::lock_guard<std::recursive_mutex> lk(worldMutex);
    if (n == 0 || broadcast->camera(n) || n == 16) { broadcast->viewMode = ViewMode::Camera; broadcast->director.programCamera = n ? n : 16; }
}
void Runtime::setListen(const ListenTarget& t) { std::lock_guard<std::mutex> lk(audioM_); listen_ = t; }
ListenTarget Runtime::listen() const { std::lock_guard<std::mutex> lk(audioM_); return listen_; }

bool Runtime::checkpointNow(std::string& err) {
    if (!season) return false;
    std::string state; double t;
    {
        std::lock_guard<std::recursive_mutex> lk(worldMutex);
        state = checkpointJson(*this, episodeNumber_, phaseMark_, recap_).dump();
        t = world.time;
    }
    if (!db.saveCheckpoint(seasonId, t, state)) { err = "checkpoint write failed"; return false; }
    lastCheckpointWall_ = nowSeconds();
    return true;
}

// ---------------------------------------------------------------- simulation thread
void Runtime::archiveNew() {
    std::vector<Json> evs;
    std::vector<std::string> names; for (auto& h : world.hgs) names.push_back(h.name);
    while (archivedEvents_ < world.events.size()) evs.push_back(world.events[archivedEvents_++].toJson(names, false));
    if (!evs.empty()) db.appendEvents(seasonId, evs);
}

void Runtime::simLoop() {
    double last = nowSeconds(), lastSecond = 0, simAcc = 0, wallAcc = 0;
    bool startNextSeason = false;
    while (running_) {
        double now = nowSeconds();
        double dt = std::min(0.5, now - last); last = now;
        TimeMode m = mode_;
        float scale = m == TimeMode::Pause ? 0.f : m == TimeMode::Accelerated ? cfg.accelerated : 1.f;
        {
            std::lock_guard<std::recursive_mutex> lk(worldMutex);
            bool bigMoment = season && (season->inCeremony() || season->competition());
            if (m == TimeMode::Accelerated && cfg.autoSlowForEvents && bigMoment) scale = 1.f;
            scaleNow_ = scale;
            broadcast->timeScale = scale; broadcast->paused = scale == 0;
            if (m == TimeMode::Broadcast) broadcast->director.programCamera = 16;
            world.cfg.synthesizeSpeech = cfg.synthesizeSpeech && scale <= 1.01f;
            double rem = dt * scale, t0 = nowSeconds();
            while (rem > 1e-6 && nowSeconds() - t0 < 0.04) { double s = std::min(0.25, rem); world.update(s); rem -= s; simAcc += s; }
            wallAcc += dt;
            {
                std::lock_guard<std::mutex> pk(perfM_);
                perf_.simStepMs = (nowSeconds() - t0) * 1000;
                if (wallAcc > 2) { perf_.simSpeed = simAcc / wallAcc; simAcc = wallAcc = 0; }
            }
            if (now - lastSecond > 1.0) {
                lastSecond = now;
                broadcast->updateDirector();
                world.mixer.updateMeters(world.time, world);
                archiveNew();
                // Real fan-favourite votes feed the finale.
                if (season) { season->fanVotes.clear(); for (auto& v : db.fanVotes(seasonId)) season->fanVotes[v.first] = v.second; }
                // Episode boundaries follow the weekly broadcast structure.
                Phase p = season->phase();
                if (p != lastPhase_) {
                    Phase was = lastPhase_; lastPhase_ = p;
                    std::string kind;
                    if (was == Phase::Nominations) kind = season->week == 1 && episodeNumber_ == 1 ? "premiere" : "hoh";
                    else if (was == Phase::VetoMeeting) kind = "veto";
                    else if (was == Phase::Eviction) kind = "eviction";
                    else if (was == Phase::Reunion) kind = "finale";
                    if (!kind.empty()) { if (cfg.autoEpisodes) queueEpisode(kind, phaseMark_, world.time); phaseMark_ = world.time; }
                    std::string e; checkpointNow(e);
                }
                // Season complete: archive results, update careers, cast the next season.
                if (p == Phase::Complete && world.time - phaseMark_ > 3600) {
                    Json res = season->toJson(false);
                    db.finishSeason(seasonId, res);
                    for (auto& h : world.hgs) {
                        Contestant* c = registry.get(h.contestantId);
                        if (!c) continue;
                        c->career.seasons.push_back(season->cfg.title);
                        c->career.placements.push_back(h.placement ? h.placement : 1);
                        if (season->winner == h.idx) c->career.wins++;
                        if (h.finalist) c->career.finalist++;
                        c->career.hohWins += h.hohWins; c->career.vetoWins += h.vetoWins; c->career.compWins += h.compWins;
                        c->career.nominations += h.nominations; c->career.votesAgainst += h.votesAgainst;
                        for (auto& jv : season->juryVotes) if (jv.second == h.idx) c->career.juryVotes++;
                        if (season->americasFavorite == h.idx) c->career.fanFavoriteVotes++;
                        for (auto& o : world.hgs) if (o.idx != h.idx) {
                            c->career.pastFriendship[o.contestantId] = h.rel[o.idx].friendship;
                            if (h.rel[o.idx].betrayal > 0.4f) c->career.betrayedBy[o.contestantId]++;
                        }
                        db.upsertContestant(c->id, c->toJson());
                    }
                    startNextSeason = true;
                }
            }
        }
        if (startNextSeason) {
            // Lock order everywhere: render gate, then world. No frame may still be drawing
            // meshes of the old cast while the world is rebuilt.
            startNextSeason = false;
            std::lock_guard<std::mutex> rk(renderM_);
            std::lock_guard<std::recursive_mutex> lk(worldMutex);
            std::string err;
            if (!newSeason(err)) { note("Could not start the next season: " + err); mode_ = TimeMode::Pause; }
            else { broadcast = std::make_unique<Broadcast>(world); broadcast->initCameras(); lastPhase_ = season->phase(); }
        }
        if (nowSeconds() - lastCheckpointWall_ > 30) { std::string e; checkpointNow(e); }
        sleepMs(m == TimeMode::Accelerated ? 2 : 10);
    }
}

// ---------------------------------------------------------------- live feed thread
void Runtime::enforceDvrLimit() {
    std::string root = joinPath(cfg.runtimeDir, "dvr");
    int64_t limit = int64_t(cfg.dvrLimitMB) * 1024 * 1024;
    int64_t total = dirSize(root);
    if (total <= limit) return;
    auto sessions = listDir(root);
    std::sort(sessions.begin(), sessions.end());
    for (auto& s : sessions) {
        std::string dir = joinPath(root, s);
        auto files = listDir(dir); std::sort(files.begin(), files.end());
        for (auto& f : files) {
            if (f.rfind("seg_", 0) != 0) continue;
            if (dir == dvrSession_ && files.size() < 40) continue;   // keep the newest material of the live session
            total -= fileSize(joinPath(dir, f));
            removeFile(joinPath(dir, f));
            if (total <= limit) return;
        }
    }
}

void Runtime::feedLoop() {
    Image frame(feedW_, feedH_), prev(320, 180);
    std::vector<float> audio;
    double next = nowSeconds();
    int frameNo = 0, previewIdx = 0;
    double lastEncoderTry = -1e9, lastTimeline = -1, lastDvrCheck = nowSeconds(), lastStats = 0;
    while (running_) {
        if (restartEncoder_.exchange(false) && encoder_) {
            note(strf("Quality changed: restarting live encoder at %dx%d@%d", feedW_, feedH_, feedFps_));
            streaming_ = false; encoder_->stop(); encoder_.reset(); lastEncoderTry = -1e9;
        }
        // (Re)start the encoder when streaming is wanted.
        if (encoder_ && !encoder_->running()) streaming_ = false;
        if (cfg.stream && !ffmpeg.exe.empty() && (!encoder_ || !encoder_->running()) && nowSeconds() - lastEncoderTry > 60) {
            lastEncoderTry = nowSeconds();
            if (encoder_) { streaming_ = false; note("Live encoder stopped: " + encoder_->lastError()); encoder_.reset(); }
            LiveEncoderConfig ec; ec.width = feedW_; ec.height = feedH_; ec.fps = feedFps_; ec.hlsDir = joinPath(cfg.runtimeDir, "hls");
            for (auto& f : listDir(ec.hlsDir)) removeFile(joinPath(ec.hlsDir, f));   // never serve stale segments as live
            if (cfg.dvr) { dvrSession_ = joinPath(joinPath(cfg.runtimeDir, "dvr"), strf("%lld", (long long)unixTime())); ec.dvrDir = dvrSession_; }
            ec.videoKbps = feedH_ >= 720 ? 2500 : feedH_ >= 480 ? 1400 : 900;
            auto enc = std::make_unique<LiveEncoder>();
            std::string err;
            if (enc->start(ffmpeg, ec, err)) {
                encoder_ = std::move(enc);
                streaming_ = true;
                if (timelineFile_) fclose(timelineFile_);
                timelineFile_ = cfg.dvr ? fopen(joinPath(dvrSession_, "timeline.csv").c_str(), "w") : nullptr;
                frame.resize(feedW_, feedH_);
                note(strf("Live feed encoding %dx%d@%d", feedW_, feedH_, feedFps_));
            } else note("Live encoder failed: " + err);
        }
        double frameDur = 1.0 / feedFps_;
        Broadcast::Snapshot snap, psnap;
        bool doPreview = false; int previewCam = 0;
        double simT;
        int n = AUDIO_RATE / feedFps_;
        audio.assign(n, 0.f);
        // Snapshots point at meshes owned by the world: hold the render gate from building the
        // snapshot until the frame is drawn (lock order: render gate, then world).
        std::unique_lock<std::mutex> rk(renderM_);
        {
            std::lock_guard<std::recursive_mutex> lk(worldMutex);
            broadcast->buildSnapshot(snap, 0, lodBias_);
            simT = world.time;
            float scale = scaleNow_;
            if (scale > 0.99f && scale < 1.01f && world.cfg.synthesizeSpeech) {
                if (audioClock_ < 0 || std::fabs(audioClock_ - (simT - 0.25)) > 1.0) audioClock_ = simT - 0.25;
                ListenTarget lt = broadcast->programListen(listen());
                world.mixer.render(audioClock_, n, lt, world, audio);
                audioClock_ += double(n) / AUDIO_RATE;
            } else audioClock_ = -1;
            if (++frameNo % previewEvery_ == 0 && !broadcast->cams.empty()) {
                previewIdx = (previewIdx + 1) % (int)broadcast->cams.size();
                previewCam = broadcast->cams[previewIdx].number;
                if (previewCam == 16) { previewIdx = (previewIdx + 1) % (int)broadcast->cams.size(); previewCam = broadcast->cams[previewIdx].number; }
                broadcast->buildSnapshot(psnap, previewCam, 2);
                doPreview = true;
            }
        }
        double r0 = nowSeconds();
        if (frame.w != feedW_) frame.resize(feedW_, feedH_);
        broadcast->renderFrame(*renderer_, snap, frame);
        double renderMs = (nowSeconds() - r0) * 1000;
        { std::lock_guard<std::mutex> lk(frameM_); program_ = frame; programSim_ = simT; }
        if (doPreview) {
            broadcast->renderFrame(*renderer_, psnap, prev);
        }
        rk.unlock();
        if (doPreview) {
            std::lock_guard<std::mutex> lk(frameM_);
            auto& p = previews_[previewCam]; p.img = prev; p.simTime = simT; p.wall = nowSeconds();
        }
        if (encoder_ && encoder_->running()) {
            encoder_->push(frame, audio);
            if (timelineFile_ && (lastTimeline < 0 || encoder_->streamSeconds() - lastTimeline >= 0.5)) {
                lastTimeline = encoder_->streamSeconds();
                fprintf(timelineFile_, "%.3f,%.3f,%.1f,%d\n", lastTimeline, simT, scaleNow_.load(), broadcast->effectiveCamera());
                fflush(timelineFile_);
            }
        }
        if (monitorAudio) {
            std::lock_guard<std::mutex> lk(audioM_);
            for (float s : audio) monitor_.push_back(s);
            while (monitor_.size() > size_t(AUDIO_RATE)) monitor_.pop_front();
        }
        {
            std::lock_guard<std::mutex> lk(perfM_);
            perf_.renderMs = renderMs;
            perf_.framesEncoded = encoder_ ? encoder_->framesWritten() : 0;
            perf_.frameMs = perf_.frameMs * 0.9 + (nowSeconds() - r0) * 1000 * 0.1;
            perf_.feedFps = std::min<double>(feedFps_, 1000.0 / std::max(1.0, perf_.frameMs));
        }
        if (nowSeconds() - lastDvrCheck > 300) { lastDvrCheck = nowSeconds(); enforceDvrLimit(); }
        if (nowSeconds() - lastStats > 5) { lastStats = nowSeconds(); SystemStats st = querySystemStats(cfg.runtimeDir); std::lock_guard<std::mutex> lk(perfM_); perf_.sys = st; }
        next += frameDur;
        double wait = next - nowSeconds();
        if (wait > 0) sleepMs(int(wait * 1000));
        else if (wait < -1.0) next = nowSeconds();   // renderer cannot keep up: frames repeat in the encoder's timeline
    }
}

size_t Runtime::pullMonitorAudio(float* dst, size_t n) {
    std::lock_guard<std::mutex> lk(audioM_);
    size_t k = std::min(n, monitor_.size());
    for (size_t i = 0; i < k; i++) { dst[i] = monitor_.front(); monitor_.pop_front(); }
    for (size_t i = k; i < n; i++) dst[i] = 0;
    // Mix a pending VoiceDNA preview on top of the program monitor.
    for (size_t i = 0; i < n && !preview_.empty(); i++) { dst[i] = clampf(dst[i] * 0.3f + preview_.front(), -1.f, 1.f); preview_.pop_front(); }
    return n;
}

bool Runtime::latestProgram(Image& out, double& simTime) {
    std::lock_guard<std::mutex> lk(frameM_);
    if (program_.w == 0) return false;
    out = program_; simTime = programSim_;
    return true;
}
bool Runtime::previewFor(int cam, Image& out, double& simTime) {
    std::lock_guard<std::mutex> lk(frameM_);
    auto it = previews_.find(cam);
    if (it == previews_.end()) return false;
    out = it->second.img; simTime = it->second.simTime;
    return true;
}

// ---------------------------------------------------------------- episodes
void Runtime::queueEpisode(const std::string& kind, double a, double b) {
    std::lock_guard<std::mutex> lk(epM_);
    epJobs_.push_back({kind, a, b});
    episodeStatus_ = "queued: " + kind;
}

bool Runtime::produceEpisodeNow(const std::string& kind, std::string& msg) {
    double a, b;
    { std::lock_guard<std::recursive_mutex> lk(worldMutex); a = phaseMark_; b = world.time; if (b - a < 60) a = std::max(0.0, b - 86400); }
    queueEpisode(kind.empty() ? "highlights" : kind, a, b);
    msg = "episode queued";
    return true;
}

EpisodeInput Runtime::buildEpisodeInput(const std::string& kind, double a, double b) {
    std::lock_guard<std::recursive_mutex> lk(worldMutex);
    EpisodeInput in;
    in.seasonTitle = season->cfg.title; in.season = season->cfg.seasonNumber; in.number = episodeNumber_++;
    in.kind = kind; in.simStart = a; in.simEnd = b; in.targetSeconds = cfg.episodeMinutes * 60;
    in.width = 854; in.height = 480; in.fps = 24;
    for (auto& e : world.events) if (e.time >= a - 600 && e.time <= b + 60) in.events.push_back(e);
    for (auto& l : world.transcript) if (l.start >= a - 600) in.lines.push_back(l);
    for (auto& h : world.hgs) { in.names.push_back(h.name); in.firstNames.push_back(h.first); in.labels.push_back(h.sourceLabel); }
    in.previously = recap_;
    in.nextTime = kind == "hoh" || kind == "premiere" ? "The Power of Veto is up for grabs." : kind == "veto" ? "Live eviction night." : kind == "eviction" ? "A new Head of Household takes power." : "";
    in.hostVoice.pitchHz = 98; in.hostVoice.formantScale = 0.95f; in.hostVoice.rate = 0.95f; in.hostVoice.brightness = 0.6f; in.hostVoice.pitchRange = 0.8f;
    in.seed = world.cfg.seed + in.number;
    return in;
}

void Runtime::episodeLoop() {
    while (running_) {
        EpJob job;
        { std::lock_guard<std::mutex> lk(epM_); if (epJobs_.empty()) job.kind.clear(); else { job = epJobs_.front(); epJobs_.pop_front(); } }
        if (job.kind.empty()) { sleepMs(500); continue; }
        // Give the DVR a moment to finish the segment containing the last scene.
        double waitUntil = nowSeconds() + (streaming_ ? 70 : 0);
        while (running_ && nowSeconds() < waitUntil) sleepMs(250);
        if (!running_) break;
        EpisodeInput in = buildEpisodeInput(job.kind, job.a, job.b);
        EpisodeProducer prod(ffmpeg, joinPath(cfg.runtimeDir, "episodes"), joinPath(cfg.runtimeDir, "dvr"), joinPath(cfg.runtimeDir, "work"));
        EpisodeRecord rec; std::string log;
        { std::lock_guard<std::mutex> lk(epM_); episodeStatus_ = "producing " + job.kind; }
        bool ok = prod.produce(in, rec, log, [this](float f, const std::string& s) { std::lock_guard<std::mutex> lk(epM_); episodeStatus_ = strf("producing %.0f%% (%s)", f * 100, s.c_str()); });
        if (!ok && rec.status == "skipped") {
            { std::lock_guard<std::recursive_mutex> lk(worldMutex); episodeNumber_--; }
            { std::lock_guard<std::mutex> lk(epM_); episodeStatus_ = "skipped: nothing has happened in this window yet"; }
            note("Episode skipped: no qualifying events in the window yet.");
            continue;
        }
        rec.published = ok && !cfg.requireEpisodeApproval;
        if (ok && cfg.requireEpisodeApproval) rec.status = "awaiting approval";
        db.upsertEpisode(rec.id, rec.season, rec.toJson());
        { std::lock_guard<std::recursive_mutex> lk(worldMutex); recap_.clear(); for (size_t i = 0; i < rec.highlights.size() && i < 4; i++) recap_.push_back(rec.highlights[i]); }
        { std::lock_guard<std::mutex> lk(epM_); episodeStatus_ = ok ? "last: " + rec.id + " " + rec.title : "failed: " + log.substr(0, 200); }
        note(log);
    }
}

bool Runtime::approveEpisode(const std::string& id) {
    Json eps_ = db.episodes(); for (auto& e : eps_.items()) if (e.get("id").str() == id) {
        EpisodeRecord r = EpisodeRecord::fromJson(e); r.published = true; r.status = "ready";
        return db.upsertEpisode(r.id, r.season, r.toJson());
    }
    return false;
}

// ---------------------------------------------------------------- producer tools
Json Runtime::storageJson() {
    Json j = Json::object();
    std::string dvr = joinPath(cfg.runtimeDir, "dvr"), eps = joinPath(cfg.runtimeDir, "episodes");
    j["dvrMB"] = dirSize(dvr) / 1048576.0; j["dvrLimitMB"] = cfg.dvrLimitMB;
    j["episodesMB"] = dirSize(eps) / 1048576.0;
    j["dvrSessions"] = (int)listDir(dvr).size();
    j["databaseMB"] = fileSize(joinPath(cfg.runtimeDir, "network.db")) / 1048576.0;
    SystemStats st = querySystemStats(cfg.runtimeDir);
    j["diskFreeGB"] = st.diskFreeGB; j["diskTotalGB"] = st.diskTotalGB;
    j["runtimeDir"] = cfg.runtimeDir;
    return j;
}

int Runtime::purgeOldDvr() {
    std::string root = joinPath(cfg.runtimeDir, "dvr");
    int n = 0;
    for (auto& s : listDir(root)) {
        std::string dir = joinPath(root, s);
        if (dir == dvrSession_) continue;
        for (auto& f : listDir(dir)) if (removeFile(joinPath(dir, f))) n++;
        removeFile(dir);
    }
    note(strf("Storage: removed %d files from old DVR sessions (episodes already produced are kept).", n));
    return n;
}

bool Runtime::exportGedcom(std::string& path, std::string& err) {
    std::string dir = joinPath(cfg.runtimeDir, "exports");
    makeDirs(dir);
    path = joinPath(dir, strf("worldfamilytree_%lld.ged", (long long)unixTime()));
    std::string text;
    { std::lock_guard<std::recursive_mutex> lk(worldMutex); text = tree.exportGedcom(); }
    if (!writeFile(path, text)) { err = "cannot write " + path; return false; }
    note("Exported genealogy (documented records only, no simulated events) to " + path);
    return true;
}

bool Runtime::previewVoice(int hg, std::string& err) {
    SpeechRequest rq;
    {
        std::lock_guard<std::recursive_mutex> lk(worldMutex);
        if (hg < 0 || hg >= (int)world.hgs.size()) { err = "no such houseguest"; return false; }
        rq.voice = world.hgs[hg].voice;
        rq.text = "Hi, I'm " + world.hgs[hg].first + ". This is my VoiceDNA sample.";
    }
    FormantSynth synth;
    AudioClipPtr clip = synth.synthesize(rq);
    if (!clip) { err = "synthesis failed"; return false; }
    std::lock_guard<std::mutex> lk(audioM_);
    preview_.assign(clip->samples.begin(), clip->samples.end());
    return true;
}

// ---------------------------------------------------------------- JSON views
Json Runtime::statusJson(bool spoilerFree) {
    std::lock_guard<std::recursive_mutex> lk(worldMutex);
    Json j = season->toJson(spoilerFree);
    j["clock"] = world.clockString(); j["simTime"] = world.time;
    j["timeMode"] = timeModeName(mode_); j["timeScale"] = scaleNow_.load();
    j["liveLabel"] = scaleNow_ == 0 ? "PAUSED" : scaleNow_ > 1.01f ? strf("ACCELERATED x%.0f", scaleNow_.load()) : "LIVE";
    j["programCamera"] = broadcast->director.programCamera; j["directorPick"] = broadcast->director.directorPick; j["directorReason"] = broadcast->director.reason;
    j["streaming"] = streaming_.load();
    j["ffmpeg"] = !ffmpeg.exe.empty();
    j["llm"] = llm && llm->available() ? "llama-server (local)" : "JARVIS grammar (built-in)";
    j["episodeStatus"] = episodeStatus();
    j["quality"] = qualityName(cfg.quality);
    j["feed"] = strf("%dx%d@%d", feedW_, feedH_, feedFps_);
    Json convs = Json::array();
    for (auto& c : world.convos->list()) {
        if (!c.active) continue;
        Json o = Json::object();
        Json m = Json::array(); for (int x : c.members) m.push(world.hgs[x].first); o["members"] = m;
        o["room"] = world.house.room(c.room) ? world.house.room(c.room)->name : c.room;
        if (!spoilerFree) { o["strategic"] = c.strategic; o["whisper"] = c.whisper; }
        convs.push(o);
    }
    j["conversations"] = convs;
    PerfStats p = perf();
    Json pj = Json::object();
    pj["renderMs"] = p.renderMs; pj["simSpeed"] = p.simSpeed; pj["feedFps"] = p.feedFps; pj["frames"] = (double)p.framesEncoded;
    pj["cpu"] = p.sys.cpuPercent; pj["ramMB"] = p.sys.procRamMB; pj["diskFreeGB"] = p.sys.diskFreeGB; pj["benchmarkMs"] = p.benchmarkMs;
    j["perf"] = pj;
    Json occ = Json::object();
    for (auto& cam : broadcast->cams) occ[std::to_string(cam.number)] = broadcast->occupancy(cam.room);
    j["occupancy"] = occ;
    return j;
}

Json Runtime::houseguestsJson(bool spoilerFree) {
    std::lock_guard<std::recursive_mutex> lk(worldMutex);
    Json a = Json::array();
    for (auto& h : world.hgs) {
        Json o = h.toJson(!spoilerFree);
        o["roomName"] = world.house.room(h.currentRoom) ? world.house.room(h.currentRoom)->name : h.currentRoom;
        o["first"] = h.first;
        auto* ch = world.mixer.channel(h.idx);
        o["micLevel"] = ch ? ch->level : 0.f; o["speaking"] = ch && ch->speaking;
        o["shirt"] = strf("#%06x", (int)(packColor(h.avatar.appearance().shirt) & 0xffffff));
        if (!spoilerFree) { Json al = Json::array(); for (auto& x : world.alliances) if (x.active && x.has(h.idx)) al.push(x.name); o["alliances"] = al; }
        a.push(o);
    }
    return a;
}

Json Runtime::relationshipsJson(bool spoilerFree) {
    std::lock_guard<std::recursive_mutex> lk(worldMutex);
    Json j = Json::object();
    Json names = Json::array(); for (auto& h : world.hgs) names.push(h.first);
    j["names"] = names;
    Json m = Json::array();
    for (auto& h : world.hgs) {
        Json row = Json::array();
        for (auto& r : h.rel) {
            Json c = Json::object();
            c["friendship"] = r.friendship; c["familiarity"] = r.familiarity;
            if (!spoilerFree) { c["trust"] = r.trust; c["loyalty"] = r.loyalty; c["resentment"] = r.resentment; c["suspicion"] = r.suspicion; c["opinion"] = r.opinion(); }
            row.push(c);
        }
        m.push(row);
    }
    j["matrix"] = m;
    if (!spoilerFree) {
        Json al = Json::array();
        for (auto& x : world.alliances) { if (!x.active) continue; Json o = Json::object(); o["name"] = x.name; Json mm = Json::array(); for (int k : x.members) mm.push(world.hgs[k].first); o["members"] = mm; al.push(o); }
        j["alliances"] = al;
    }
    return j;
}

Json Runtime::episodesJson() {
    Json out = Json::array();
    Json eps_ = db.episodes(); for (auto& e : eps_.items()) {
        Json o = e;
        auto base = [](const std::string& p) { size_t s = p.find_last_of("/\\"); return s == std::string::npos ? p : p.substr(s + 1); };
        o["url"] = "/episodes/" + base(e.get("file").str());
        o["thumbUrl"] = e.get("thumbnail").str().empty() ? "" : "/episodes/" + base(e.get("thumbnail").str());
        o["subsUrl"] = "/episodes/" + base(e.get("subtitles").str());
        out.push(o);
    }
    return out;
}

// ---------------------------------------------------------------- pairing & web API
std::string Runtime::pairingCode() {
    std::lock_guard<std::mutex> lk(pairM_);
    if (pairCode_.empty() || nowSeconds() > pairCodeExpires_) {
        std::string t = randomToken(4);
        unsigned v = (unsigned)strtoul(t.c_str(), nullptr, 16) % 1000000;
        pairCode_ = strf("%06u", v);
        pairCodeExpires_ = nowSeconds() + 600;
    }
    return pairCode_;
}

std::string Runtime::pair(const std::string& code, const std::string& name, std::string& err) {
    std::lock_guard<std::mutex> lk(pairM_);
    if (nowSeconds() < pairLockUntil_) { err = "too many attempts; wait a minute"; return ""; }
    if (pairCode_.empty() || code != pairCode_ || nowSeconds() > pairCodeExpires_) {
        if (++pairFailures_ >= 5) { pairLockUntil_ = nowSeconds() + 60; pairFailures_ = 0; }
        err = "invalid or expired pairing code"; return "";
    }
    pairFailures_ = 0;
    pairCode_.clear();   // single use
    std::string token = randomToken(24);
    DeviceRecord d; d.id = "DEV-" + randomToken(4); d.name = name.empty() ? "iPhone" : name.substr(0, 60); d.tokenHash = sha256Hex(token); d.paired = unixTime(); d.lastSeen = d.paired;
    db.addDevice(d);
    note("Paired device '" + d.name + "' (" + d.id + ")");
    return token;
}

static bool privateAddress(const std::string& ip) {
    unsigned a = 0, b = 0, c = 0, d = 0;
    if (sscanf(ip.c_str(), "%u.%u.%u.%u", &a, &b, &c, &d) != 4) return false;
    return a == 10 || a == 127 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168) || (a == 100 && b >= 64 && b <= 127) || (a == 169 && b == 254);
}

bool Runtime::authorize(const HttpRequest& rq, DeviceRecord* dev) {
    std::string tok = rq.param("t");
    std::string auth = rq.header("authorization");
    if (auth.rfind("Bearer ", 0) == 0) tok = auth.substr(7);
    if (tok.size() < 16) return false;
    return db.touchDevice(sha256Hex(tok), dev);
}

std::string Runtime::lanUrl() const {
    std::string ip = "127.0.0.1";
    for (auto& a : localIPv4Addresses()) if (a != "127.0.0.1" && privateAddress(a)) { ip = a; break; }
    return strf("http://%s:%d/", ip.c_str(), http_ ? http_->port() : cfg.port);
}

HttpResponse Runtime::serveStatic(const std::string& path) {
    std::string p = path == "/" ? "/index.html" : path;
    if (p.find("..") != std::string::npos) return HttpResponse::text(400, "bad path");
    std::string file = joinPath(joinPath(cfg.dataDir, "web"), p.substr(1));
    if (!fileExists(file)) return HttpResponse::text(404, "not found");
    HttpResponse r; r.filePath = file; r.contentType = HttpServer::mimeFor(file);
    return r;
}

static HttpResponse bmpResponse(const Image& img) {
    std::string tmp;
    // Encode a 24-bit BMP in memory (Safari displays BMP natively).
    int w = img.w, h = img.h, rowBytes = (w * 3 + 3) & ~3;
    uint32_t size = 54 + rowBytes * h;
    tmp.resize(size, 0);
    auto put32 = [&](int off, uint32_t v) { memcpy(&tmp[off], &v, 4); };
    auto put16 = [&](int off, uint16_t v) { memcpy(&tmp[off], &v, 2); };
    tmp[0] = 'B'; tmp[1] = 'M'; put32(2, size); put32(10, 54); put32(14, 40); put32(18, w); put32(22, h); put16(26, 1); put16(28, 24); put32(34, rowBytes * h);
    for (int y = 0; y < h; y++) {
        const uint32_t* row = &img.px[size_t(h - 1 - y) * w];
        char* o = &tmp[54 + size_t(y) * rowBytes];
        for (int x = 0; x < w; x++) { uint32_t p = row[x]; o[x * 3] = char((p >> 16) & 255); o[x * 3 + 1] = char((p >> 8) & 255); o[x * 3 + 2] = char(p & 255); }
    }
    HttpResponse r; r.contentType = "image/bmp"; r.body = std::move(tmp);
    return r;
}

HttpResponse Runtime::handle(const HttpRequest& rq) {
    if (cfg.lanOnly && !privateAddress(rq.remote)) return HttpResponse::text(403, "RTV+ only serves the local network / VPN.");
    const std::string& p = rq.path;
    // Public: the web app shell and pairing. No simulation data without a token.
    if (p == "/api/pair" && rq.method == "POST") {
        Json j = Json::parse(rq.body);
        std::string err;
        std::string tok = pair(j.get("code").str(), j.get("name").str(), err);
        if (tok.empty()) { HttpResponse r = HttpResponse::json("{\"error\":\"" + jsonEscape(err) + "\"}"); r.status = 401; return r; }
        Json o = Json::object(); o["token"] = tok; return HttpResponse::json(o.dump());
    }
    if (p == "/api/info") { Json o = Json::object(); o["name"] = "WorldFamilyTree RTV+"; o["version"] = "0.1.0"; return HttpResponse::json(o.dump()); }
    if (p.rfind("/api/", 0) != 0 && p.rfind("/live/", 0) != 0 && p.rfind("/episodes/", 0) != 0) return serveStatic(p);
    DeviceRecord dev;
    if (!authorize(rq, &dev)) { HttpResponse r = HttpResponse::json("{\"error\":\"not paired\"}"); r.status = 401; return r; }
    bool sf = rq.param("spoilerFree") == "1";
    std::string token = rq.param("t");
    { std::string auth = rq.header("authorization"); if (auth.rfind("Bearer ", 0) == 0) token = auth.substr(7); }
    if (p == "/api/status") return HttpResponse::json(statusJson(sf).dump());
    if (p == "/api/houseguests") return HttpResponse::json(houseguestsJson(sf).dump());
    if (p == "/api/relationships") return HttpResponse::json(relationshipsJson(sf).dump());
    if (p == "/api/episodes") return HttpResponse::json(episodesJson().dump());
    if (p == "/api/events") {
        int since = atoi(rq.param("since").c_str());
        std::lock_guard<std::recursive_mutex> lk(worldMutex);
        std::vector<std::string> names; for (auto& h : world.hgs) names.push_back(h.name);
        Json a = Json::array(); int n = 0;
        for (auto it = world.events.rbegin(); it != world.events.rend() && n < 80; ++it) if (it->id > since && it->importance >= 0.3f) { a.push(it->toJson(names, sf)); n++; }
        return HttpResponse::json(a.dump());
    }
    if (p == "/api/transcript") {
        int since = atoi(rq.param("since").c_str());
        std::lock_guard<std::recursive_mutex> lk(worldMutex);
        Json a = Json::array();
        for (auto& l : world.transcript) {
            if (l.id <= since || l.start > world.time) continue;
            if (sf && l.whisper) continue;
            Json o = Json::object(); o["id"] = l.id; o["time"] = l.start; o["text"] = l.text; o["whisper"] = l.whisper; o["llm"] = l.llm;
            o["speaker"] = l.speaker == world.hostSpeakerId() ? "HOST" : world.hgs[l.speaker].first;
            o["room"] = world.house.room(l.room) ? world.house.room(l.room)->name : l.room;
            a.push(o);
        }
        return HttpResponse::json(a.dump());
    }
    if (p == "/api/cameras") {
        std::lock_guard<std::recursive_mutex> lk(worldMutex);
        Json a = Json::array();
        for (auto& c : broadcast->cams) {
            Json o = Json::object(); o["number"] = c.number; o["name"] = c.name; o["room"] = c.room; o["occupancy"] = broadcast->occupancy(c.room);
            std::lock_guard<std::mutex> fk(frameM_);
            auto it = previews_.find(c.number);
            o["previewAge"] = it == previews_.end() ? -1.0 : nowSeconds() - it->second.wall;
            a.push(o);
        }
        return HttpResponse::json(a.dump());
    }
    if (p == "/api/camera" && rq.method == "POST") { setProgramCamera(Json::parse(rq.body).get("camera").i()); return HttpResponse::json("{\"ok\":true}"); }
    if (p == "/api/listen" && rq.method == "POST") {
        Json j = Json::parse(rq.body); ListenTarget t;
        std::string m = j.get("mode").str();
        t.mode = m == "mic" ? ListenMode::Mic : m == "room" ? ListenMode::Room : m == "mute" ? ListenMode::Mute : ListenMode::Auto;
        t.speaker = j.get("speaker").i(-1); t.room = j.get("room").str();
        setListen(t);
        return HttpResponse::json("{\"ok\":true}");
    }
    if (p == "/api/vote" && rq.method == "POST") {
        int hg = Json::parse(rq.body).get("houseguest").i(-1);
        { std::lock_guard<std::recursive_mutex> lk(worldMutex); if (hg < 0 || hg >= (int)world.hgs.size()) return HttpResponse::text(400, "bad houseguest"); }
        db.castFanVote(seasonId, dev.id, hg);
        return HttpResponse::json("{\"ok\":true,\"note\":\"Real viewer vote recorded (one per paired device per season).\"}");
    }
    if (p == "/api/control" && rq.method == "POST") {
        Json j = Json::parse(rq.body);
        std::string a = j.get("action").str(), msg = "ok";
        if (a == "timemode") { std::string m = j.get("value").str(); setTimeMode(m == "accelerated" ? TimeMode::Accelerated : m == "broadcast" ? TimeMode::Broadcast : m == "pause" ? TimeMode::Pause : TimeMode::Reality); }
        else if (a == "episode") produceEpisodeNow(j.get("value").str(), msg);
        else if (a == "checkpoint") { std::string e; if (!checkpointNow(e)) msg = e; }
        else if (a == "publish") { if (!approveEpisode(j.get("value").str())) msg = "no such episode"; }
        else return HttpResponse::text(400, "unknown action");
        Json o = Json::object(); o["ok"] = true; o["message"] = msg; return HttpResponse::json(o.dump());
    }
    if (p.rfind("/api/preview/", 0) == 0 || p == "/api/program.bmp") {
        Image img; double st;
        bool ok = p == "/api/program.bmp" ? latestProgram(img, st) : previewFor(atoi(p.c_str() + 13), img, st);
        if (!ok) return HttpResponse::text(404, "no frame yet");
        if (p == "/api/program.bmp") { Image small(480, 270); small.downscaleFrom(img); img = small; }
        HttpResponse r = bmpResponse(img);
        r.headers["X-Sim-Time"] = strf("%.1f", st);
        return r;
    }
    if (p.rfind("/live/", 0) == 0) {
        std::string name = p.substr(6);
        if (name.find("..") != std::string::npos || name.find('/') != std::string::npos) return HttpResponse::text(400, "bad");
        std::string file = joinPath(joinPath(cfg.runtimeDir, "hls"), name);
        if (name == "live.m3u8") {
            std::string pl;
            if (!streaming_ || !readFile(file, pl)) return HttpResponse::text(503, "live feed is not running");
            // Media requests cannot carry headers on iOS: append the token to every segment URI.
            std::stringstream in(pl); std::string line, out;
            while (std::getline(in, line)) { if (!line.empty() && line[0] != '#') line += "?t=" + token; out += line + "\n"; }
            HttpResponse r; r.contentType = "application/vnd.apple.mpegurl"; r.body = out; return r;
        }
        HttpResponse r; r.filePath = file; r.contentType = HttpServer::mimeFor(file); return r;
    }
    if (p.rfind("/episodes/", 0) == 0) {
        std::string name = p.substr(10);
        if (name.find("..") != std::string::npos || name.find('/') != std::string::npos) return HttpResponse::text(400, "bad");
        bool published = false;
        Json eps_ = db.episodes(); for (auto& e : eps_.items()) {
            std::string f = e.get("file").str();
            std::string stem = f.substr(f.find_last_of("/\\") + 1); stem = stem.substr(0, stem.rfind('.'));
            if (name.rfind(stem, 0) == 0 && e.get("published").boolean()) published = true;
        }
        if (!published) return HttpResponse::text(404, "not published");
        HttpResponse r; r.filePath = joinPath(joinPath(cfg.runtimeDir, "episodes"), name); r.contentType = HttpServer::mimeFor(name);
        return r;
    }
    return HttpResponse::text(404, "unknown endpoint");
}

} // namespace zmf
