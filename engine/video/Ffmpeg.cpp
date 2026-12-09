#include "Ffmpeg.h"
#include "../core/Log.h"
#include <cstring>
#include <fstream>

namespace zmf {

FfmpegInfo probeFfmpeg(const std::string& preferredDir) {
    FfmpegInfo f;
#ifdef _WIN32
    const char* name = "ffmpeg.exe";
#else
    const char* name = "ffmpeg";
#endif
    std::vector<std::string> cands;
    if (!preferredDir.empty()) cands.push_back(joinPath(preferredDir, name));
    cands.push_back(joinPath(joinPath(exeDirectory(), "tools"), name));
    cands.push_back(joinPath(joinPath(joinPath(exeDirectory(), "tools"), "ffmpeg"), name));
    cands.push_back(joinPath(exeDirectory(), name));
    for (auto& c : cands) if (fileExists(c)) { f.exe = c; break; }
    if (f.exe.empty()) f.exe = findExecutable("ffmpeg");
    if (f.exe.empty()) return f;
    std::string out;
    runCommand(f.exe, {"-hide_banner", "-encoders"}, &out);
    for (const char* enc : {"libx264", "h264_mf", "libopenh264", "h264_qsv", "h264_nvenc"}) {
        if (out.find(std::string(" ") + enc + " ") != std::string::npos) { f.h264Encoder = enc; break; }
    }
    f.aac = out.find(" aac ") != std::string::npos;
    std::string ver; runCommand(f.exe, {"-hide_banner", "-version"}, &ver);
    f.version = ver.substr(0, ver.find('\n'));
    return f;
}

std::vector<std::string> h264Args(const FfmpegInfo& f, int fps, int kbps, bool live) {
    std::vector<std::string> a = {"-c:v", f.h264Encoder.empty() ? "mpeg4" : f.h264Encoder};
    if (f.h264Encoder == "libx264") {
        a.insert(a.end(), {"-preset", live ? "veryfast" : "faster", "-profile:v", "main"});
        if (live) a.insert(a.end(), {"-tune", "zerolatency"});
    }
    a.insert(a.end(), {"-pix_fmt", "yuv420p", "-b:v", std::to_string(kbps) + "k", "-maxrate", std::to_string(kbps * 3 / 2) + "k", "-bufsize", std::to_string(kbps * 2) + "k",
                       "-g", std::to_string(fps * 2), "-keyint_min", std::to_string(fps * 2), "-r", std::to_string(fps)});
    if (f.h264Encoder == "libx264") a.insert(a.end(), {"-sc_threshold", "0"});
    return a;
}

LiveEncoder::~LiveEncoder() { stop(); }

std::string LiveEncoder::lastError() const {
    std::string log;
    if (!logFile_.empty()) readFile(logFile_, log);
    if (log.size() > 600) log = log.substr(log.size() - 600);
    return err_ + (log.empty() ? "" : " | ffmpeg: " + log);
}

bool LiveEncoder::start(const FfmpegInfo& ff, const LiveEncoderConfig& cfg, std::string& err) {
    cfg_ = cfg;
    if (ff.exe.empty()) { err = "FFmpeg not found (run the dependency installer or place ffmpeg in tools/)"; return false; }
    makeDirs(cfg.hlsDir);
    if (!cfg.dvrDir.empty()) makeDirs(cfg.dvrDir);
    int port = 0;
    if (!audioPipe_.listenLoopback(port, err)) return false;
    std::vector<std::string> a = {"-hide_banner", "-loglevel", "error", "-y",
        "-probesize", "32", "-analyzeduration", "0", "-fflags", "nobuffer",
        "-thread_queue_size", "2048", "-f", "s16le", "-ar", std::to_string(cfg.audioRate), "-ac", "1", "-i", strf("tcp://127.0.0.1:%d", port),
        "-probesize", "32", "-analyzeduration", "0", "-thread_queue_size", "64", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", strf("%dx%d", cfg.width, cfg.height), "-r", std::to_string(cfg.fps), "-i", "pipe:0",
        "-map", "1:v", "-map", "0:a"};
    auto v = h264Args(ff, cfg.fps, cfg.videoKbps, true);
    a.insert(a.end(), v.begin(), v.end());
    a.insert(a.end(), {"-c:a", "aac", "-b:a", "96k", "-ar", "44100", "-ac", "2"});
    std::string hls = strf("[f=hls:hls_time=%d:hls_list_size=%d:hls_flags=delete_segments+independent_segments+omit_endlist:hls_segment_filename=%s]%s",
                           cfg.hlsSegmentSeconds, cfg.hlsListSize, joinPath(cfg.hlsDir, "live_%05d.ts").c_str(), joinPath(cfg.hlsDir, "live.m3u8").c_str());
    std::string target = hls;
    if (!cfg.dvrDir.empty())
        target += strf("|[f=segment:segment_time=%d:segment_format=mpegts:segment_list=%s:segment_list_type=csv]%s", cfg.dvrSegmentSeconds,
                       joinPath(cfg.dvrDir, "index.csv").c_str(), joinPath(cfg.dvrDir, "seg_%05d.ts").c_str());
    // tee option values must escape ':' in Windows drive paths
#ifdef _WIN32
    { std::string t; for (size_t i = 0; i < target.size(); i++) { if (target[i] == ':' && i + 1 < target.size() && (target[i + 1] == '\\' || target[i + 1] == '/')) t += "\\:"; else t += target[i]; } target = t; }
#endif
    a.insert(a.end(), {"-f", "tee", target});
    logFile_ = joinPath(cfg.hlsDir, "ffmpeg_live.log");
    proc_ = Process::spawn(ff.exe, a, true, false, logFile_);
    if (!proc_) { err = "could not start ffmpeg"; return false; }
    if (!audioPipe_.acceptClient(15)) { err = "ffmpeg did not connect to the audio pipe"; proc_->kill(); proc_.reset(); err_ = err; err = lastError(); return false; }
    running_ = true;
    vt_ = std::thread([this] { videoLoop(); });
    at_ = std::thread([this] { audioLoop(); });
    ZLOG_I("Live encoder started: %dx%d@%d, %s, HLS %s%s", cfg.width, cfg.height, cfg.fps, ff.h264Encoder.c_str(), cfg.hlsDir.c_str(), cfg.dvrDir.empty() ? "" : (", DVR " + cfg.dvrDir).c_str());
    return true;
}

bool LiveEncoder::push(const Image& frame, const std::vector<float>& audio) {
    if (!running_) return false;
    std::vector<uint8_t> vbuf(size_t(cfg_.width) * cfg_.height * 4);
    if (frame.w == cfg_.width && frame.h == cfg_.height) memcpy(vbuf.data(), frame.px.data(), vbuf.size());
    else { Image tmp(cfg_.width, cfg_.height); tmp.downscaleFrom(frame); memcpy(vbuf.data(), tmp.px.data(), vbuf.size()); }
    std::vector<uint8_t> abuf(audio.size() * 2);
    for (size_t i = 0; i < audio.size(); i++) { int v = int(clampf(audio[i], -1, 1) * 32767); abuf[i * 2] = uint8_t(v & 255); abuf[i * 2 + 1] = uint8_t((v >> 8) & 255); }
    std::unique_lock<std::mutex> lk(m_);
    // Back-pressure keeps audio and video in lockstep instead of dropping frames.
    cv_.wait_for(lk, std::chrono::seconds(5), [&] { return vq_.size() < 8 || !running_; });
    if (!running_) return false;
    vq_.push_back(std::move(vbuf));
    aq_.push_back(std::move(abuf));
    cv_.notify_all();
    frames_++;
    return true;
}

void LiveEncoder::videoLoop() {
    while (running_) {
        std::vector<uint8_t> b;
        { std::unique_lock<std::mutex> lk(m_); cv_.wait(lk, [&] { return !vq_.empty() || !running_; }); if (vq_.empty()) break; b = std::move(vq_.front()); vq_.pop_front(); cv_.notify_all(); }
        if (!proc_->writeAll(b.data(), b.size())) { err_ = "ffmpeg video pipe closed"; running_ = false; cv_.notify_all(); break; }
    }
}

void LiveEncoder::audioLoop() {
    while (running_) {
        std::vector<uint8_t> b;
        { std::unique_lock<std::mutex> lk(m_); cv_.wait(lk, [&] { return !aq_.empty() || !running_; }); if (aq_.empty()) break; b = std::move(aq_.front()); aq_.pop_front(); cv_.notify_all(); }
        if (!b.empty() && !audioPipe_.write(b.data(), b.size())) { err_ = "ffmpeg audio pipe closed"; running_ = false; cv_.notify_all(); break; }
    }
}

void LiveEncoder::stop() {
    if (!proc_) return;
    running_ = false;
    cv_.notify_all();
    if (vt_.joinable()) vt_.join();
    if (at_.joinable()) at_.join();
    audioPipe_.close();
    proc_->closeStdin();
    double t0 = nowSeconds();
    while (proc_->running() && nowSeconds() - t0 < 10) sleepMs(50);
    if (proc_->running()) proc_->kill();
    proc_->wait();
    proc_.reset();
    vq_.clear(); aq_.clear();
}

static bool runFf(const FfmpegInfo& ff, std::vector<std::string> a, std::string& err) {
    a.insert(a.begin(), {"-hide_banner", "-loglevel", "error", "-y"});
    std::string out;
    int code = runCommand(ff.exe, a, &out);
    if (code != 0) { err = strf("ffmpeg exited with %d", code); return false; }
    return true;
}

bool encodeStill(const FfmpegInfo& ff, const std::string& image, const std::string& wav, double seconds, int w, int h, int fps, const std::string& out, std::string& err) {
    std::vector<std::string> a = {"-loop", "1", "-framerate", std::to_string(fps), "-t", strf("%.3f", seconds), "-i", image};
    if (!wav.empty()) a.insert(a.end(), {"-i", wav});
    else a.insert(a.end(), {"-f", "lavfi", "-t", strf("%.3f", seconds), "-i", "anullsrc=r=44100:cl=stereo"});
    a.insert(a.end(), {"-map", "0:v", "-map", "1:a", "-vf", strf("scale=%d:%d,format=yuv420p", w, h)});
    auto v = h264Args(ff, fps, 1500, false); a.insert(a.end(), v.begin(), v.end());
    a.insert(a.end(), {"-c:a", "aac", "-b:a", "128k", "-ar", "44100", "-ac", "2", "-t", strf("%.3f", seconds), "-movflags", "+faststart", out});
    return runFf(ff, a, err);
}

bool encodeClip(const FfmpegInfo& ff, const std::vector<SegmentRef>& segs, int w, int h, int fps, const std::string& out, std::string& err) {
    std::string list = out + ".txt";
    std::string s = "ffconcat version 1.0\n";
    for (auto& g : segs) {
        std::string p = g.file; for (auto& ch : p) if (ch == '\\') ch = '/';
        s += "file '" + p + "'\n";
        if (g.inpoint >= 0) s += strf("inpoint %.3f\n", g.inpoint);
        if (g.outpoint >= 0) s += strf("outpoint %.3f\n", g.outpoint);
    }
    writeFile(list, s);
    std::vector<std::string> a = {"-f", "concat", "-safe", "0", "-i", list, "-vf", strf("scale=%d:%d,fps=%d,format=yuv420p", w, h, fps)};
    auto v = h264Args(ff, fps, 1500, false); a.insert(a.end(), v.begin(), v.end());
    a.insert(a.end(), {"-af", "aresample=44100", "-c:a", "aac", "-b:a", "128k", "-ar", "44100", "-ac", "2", "-movflags", "+faststart", out});
    bool ok = runFf(ff, a, err);
    removeFile(list);
    return ok;
}

bool concatPieces(const FfmpegInfo& ff, const std::vector<std::string>& pieces, const std::string& srt, const std::string& out, std::string& err) {
    std::string list = out + ".txt", s = "ffconcat version 1.0\n";
    for (auto& p : pieces) { std::string q = p; for (auto& ch : q) if (ch == '\\') ch = '/'; s += "file '" + q + "'\n"; }
    writeFile(list, s);
    std::vector<std::string> a = {"-f", "concat", "-safe", "0", "-i", list};
    if (!srt.empty()) a.insert(a.end(), {"-i", srt, "-map", "0:v", "-map", "0:a", "-map", "1:s", "-c:s", "mov_text", "-metadata:s:s:0", "language=eng"});
    a.insert(a.end(), {"-c:v", "copy", "-c:a", "copy", "-movflags", "+faststart", out});
    bool ok = runFf(ff, a, err);
    removeFile(list);
    return ok;
}

double probeDuration(const FfmpegInfo& ff, const std::string& file) {
    std::string probe = ff.exe;
    size_t p = probe.rfind("ffmpeg");
    if (p != std::string::npos) probe.replace(p, 6, "ffprobe");
    std::string out;
    if (fileExists(probe) || probe.find('/') == std::string::npos) {
        if (runCommand(probe, {"-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", file}, &out) == 0) return atof(out.c_str());
    }
    // Fallback: ffmpeg -i prints "Duration: hh:mm:ss.xx"
    runCommand(ff.exe, {"-hide_banner", "-i", file}, &out);
    size_t d = out.find("Duration: ");
    if (d == std::string::npos) return -1;
    int hh = 0, mm = 0; float ss = 0;
    sscanf(out.c_str() + d + 10, "%d:%d:%f", &hh, &mm, &ss);
    return hh * 3600 + mm * 60 + ss;
}

bool extractThumbnail(const FfmpegInfo& ff, const std::string& video, double at, const std::string& jpg) {
    std::string err;
    return runFf(ff, {"-ss", strf("%.2f", at), "-i", video, "-frames:v", "1", "-vf", "scale=480:-2", "-q:v", "4", jpg}, err);
}

} // namespace zmf
