#ifdef _WIN32
#include "WaveOut.h"
#include "core/Log.h"
#include <windows.h>
#include <mmsystem.h>
#include <vector>

namespace zmf {

bool WaveOutPlayer::start(Pull pull, int rate) {
    pull_ = std::move(pull); rate_ = rate;
    WAVEFORMATEX wf = {};
    wf.wFormatTag = WAVE_FORMAT_PCM; wf.nChannels = 1; wf.nSamplesPerSec = rate; wf.wBitsPerSample = 16;
    wf.nBlockAlign = 2; wf.nAvgBytesPerSec = rate * 2;
    HWAVEOUT h = nullptr;
    if (waveOutOpen(&h, WAVE_MAPPER, &wf, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) { ZLOG_W("No audio output device; monitor audio disabled."); return false; }
    wave_ = h;
    running_ = true;
    th_ = std::thread([this] { loop(); });
    return true;
}

void WaveOutPlayer::stop() {
    if (!running_) return;
    running_ = false;
    if (th_.joinable()) th_.join();
    if (wave_) { waveOutReset((HWAVEOUT)wave_); waveOutClose((HWAVEOUT)wave_); wave_ = nullptr; }
}

void WaveOutPlayer::loop() {
    const int kBuffers = 4;
    const int n = rate_ / 20;   // 50 ms per buffer
    std::vector<std::vector<int16_t>> data(kBuffers, std::vector<int16_t>(n));
    std::vector<WAVEHDR> hdr(kBuffers);
    std::vector<float> tmp(n);
    HWAVEOUT h = (HWAVEOUT)wave_;
    for (int i = 0; i < kBuffers; i++) {
        hdr[i] = {}; hdr[i].lpData = (LPSTR)data[i].data(); hdr[i].dwBufferLength = n * 2;
        waveOutPrepareHeader(h, &hdr[i], sizeof(WAVEHDR));
        hdr[i].dwFlags |= WHDR_DONE;
    }
    int next = 0;
    while (running_) {
        WAVEHDR& wh = hdr[next];
        if (!(wh.dwFlags & WHDR_DONE)) { Sleep(5); continue; }
        pull_(tmp.data(), n);
        for (int i = 0; i < n; i++) { float v = tmp[i] < -1 ? -1 : tmp[i] > 1 ? 1 : tmp[i]; data[next][i] = int16_t(v * 32767); }
        wh.dwFlags &= ~WHDR_DONE;
        waveOutWrite(h, &wh, sizeof(WAVEHDR));
        next = (next + 1) % kBuffers;
    }
    waveOutReset(h);
    for (int i = 0; i < kBuffers; i++) waveOutUnprepareHeader(h, &hdr[i], sizeof(WAVEHDR));
}

} // namespace zmf
#endif
