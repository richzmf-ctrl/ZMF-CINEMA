// ZMF Reality Engine - operating system abstraction (Windows + POSIX).
#pragma once
#include <string>
#include <vector>
#include <cstdint>
#include <memory>

namespace zmf {

double nowSeconds();               // monotonic clock
int64_t unixTime();                // wall clock seconds
std::string isoTimestamp();        // local time "YYYY-MM-DD HH:MM:SS"
std::string isoTimestampOf(int64_t unixSeconds);   // local time "YYYY-MM-DD HH:MM"
void sleepMs(int ms);

bool readFile(const std::string& path, std::string& out);
bool writeFile(const std::string& path, const std::string& data);
bool fileExists(const std::string& path);
bool makeDirs(const std::string& path);
bool removeFile(const std::string& path);
int64_t fileSize(const std::string& path);
std::vector<std::string> listDir(const std::string& path);
int64_t dirSize(const std::string& path);
std::string joinPath(const std::string& a, const std::string& b);
std::string exeDirectory();
std::string findExecutable(const std::string& name, const std::vector<std::string>& extraDirs = {});

// Child process with stdin/stdout pipes (used for ffmpeg, llama-server, piper).
class Process {
public:
    ~Process();
    static std::unique_ptr<Process> spawn(const std::string& exe, const std::vector<std::string>& args,
                                          bool pipeStdin, bool pipeStdout, const std::string& stderrFile = "");
    bool writeAll(const void* data, size_t n);
    int readSome(void* buf, size_t n);   // blocking; returns 0 at EOF
    std::string readAll();
    void closeStdin();
    int wait();                           // returns exit code
    bool running();
    void kill();
private:
    Process() = default;
#ifdef _WIN32
    void* hProc_ = nullptr; void* hIn_ = nullptr; void* hOut_ = nullptr;
#else
    int pid_ = -1; int in_ = -1; int out_ = -1;
#endif
    bool exited_ = false; int code_ = -1;
};

// Run a command to completion capturing stdout; returns exit code.
int runCommand(const std::string& exe, const std::vector<std::string>& args, std::string* out = nullptr);

struct SystemStats {
    double cpuPercent = 0;       // process CPU usage across all cores (0..100)
    double ramUsedMB = 0, ramTotalMB = 0, procRamMB = 0;
    double diskFreeGB = 0, diskTotalGB = 0;
    int cpuCores = 1;
    std::string cpuName, gpuName;
};
SystemStats querySystemStats(const std::string& diskPath);

std::vector<std::string> localIPv4Addresses();

} // namespace zmf
