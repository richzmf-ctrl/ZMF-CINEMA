// ZMF Reality Engine - Windows audio output (waveOut, 16-bit mono at AUDIO_RATE).
#pragma once
#ifdef _WIN32
#include <atomic>
#include <functional>
#include <thread>

namespace zmf {

class WaveOutPlayer {
public:
    using Pull = std::function<void(float* dst, size_t n)>;
    ~WaveOutPlayer() { stop(); }
    bool start(Pull pull, int rate);
    void stop();
    bool running() const { return running_; }
private:
    void loop();
    Pull pull_;
    int rate_ = 22050;
    std::atomic<bool> running_{false};
    std::thread th_;
    void* wave_ = nullptr;
};

} // namespace zmf
#endif
