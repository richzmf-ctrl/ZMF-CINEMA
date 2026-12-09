// ZMF Reality Engine - video output through a local FFmpeg executable.
// FFmpeg is an external encoder component (LGPL/GPL build supplied by the user's
// dependency installer); the engine pipes raw frames and audio into it.
#pragma once
#include "../render/Image.h"
#include "../platform/Platform.h"
#include "../net/Net.h"
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>

namespace zmf {

struct FfmpegInfo {
    std::string exe;            // empty if not found
    std::string h264Encoder;    // libx264, h264_mf, libopenh264 ... or empty
    bool aac = false;
    std::string version;
};
FfmpegInfo probeFfmpeg(const std::string& preferredDir = "");
std::vector<std::string> h264Args(const FfmpegInfo& f, int fps, int kbps, bool live);

struct LiveEncoderConfig {
    int width = 640, height = 360, fps = 15;
    int audioRate = 22050;
    int videoKbps = 1000;
    std::string hlsDir;          // live HLS output (playlist live.m3u8)
    std::string dvrDir;          // rolling DVR session dir (seg_%05d.ts + index.csv), empty = no DVR
    int dvrSegmentSeconds = 60;
    int hlsSegmentSeconds = 2;
    int hlsListSize = 8;
};

// Two writer threads (audio over loopback TCP, video over stdin) so neither input
// can starve the other; the producer is throttled if the encoder falls behind.
class LiveEncoder {
public:
    ~LiveEncoder();
    bool start(const FfmpegInfo& ff, const LiveEncoderConfig& cfg, std::string& err);
    // Push one video frame plus the audio that belongs to it (mono float, cfg.audioRate).
    bool push(const Image& frame, const std::vector<float>& audio);
    void stop();
    bool running() const { return running_; }
    int64_t framesWritten() const { return frames_; }
    double streamSeconds() const { return double(frames_) / cfg_.fps; }
    const LiveEncoderConfig& config() const { return cfg_; }
    std::string lastError() const;
private:
    void videoLoop();
    void audioLoop();
    LiveEncoderConfig cfg_;
    std::unique_ptr<Process> proc_;
    TcpPipeServer audioPipe_;
    std::thread vt_, at_;
    std::mutex m_;
    std::condition_variable cv_;
    std::deque<std::vector<uint8_t>> vq_, aq_;
    std::atomic<bool> running_{false};
    std::atomic<int64_t> frames_{0};
    std::string err_, logFile_;
};

// Encode a still image (BMP) + optional WAV into an MP4 piece with fixed parameters.
bool encodeStill(const FfmpegInfo& ff, const std::string& image, const std::string& wav, double seconds, int w, int h, int fps, const std::string& out, std::string& err);
// Cut [inSec, outSec) of a list of TS segments (concat) into a normalised MP4 piece.
struct SegmentRef { std::string file; double inpoint = -1, outpoint = -1; };
bool encodeClip(const FfmpegInfo& ff, const std::vector<SegmentRef>& segs, int w, int h, int fps, const std::string& out, std::string& err);
// Concatenate same-format MP4 pieces, optionally adding an SRT subtitle track.
bool concatPieces(const FfmpegInfo& ff, const std::vector<std::string>& pieces, const std::string& srt, const std::string& out, std::string& err);
double probeDuration(const FfmpegInfo& ff, const std::string& file);
bool extractThumbnail(const FfmpegInfo& ff, const std::string& video, double at, const std::string& jpg);

} // namespace zmf
