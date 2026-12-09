#include "Platform.h"
#include "../core/Log.h"
#include <chrono>
#include <thread>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <ctime>
#include <cstring>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <psapi.h>
#include <iphlpapi.h>
#else
#include <unistd.h>
#include <sys/wait.h>
#include <sys/types.h>
#include <sys/statvfs.h>
#include <sys/resource.h>
#include <signal.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#endif

namespace fs = std::filesystem;
namespace zmf {

double nowSeconds() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}
int64_t unixTime() { return (int64_t)time(nullptr); }
std::string isoTimestamp() {
    time_t t = time(nullptr);
    char b[32];
    strftime(b, sizeof b, "%Y-%m-%d %H:%M:%S", localtime(&t));
    return b;
}
std::string isoTimestampOf(int64_t unixSeconds) {
    if (unixSeconds <= 0) return "-";
    time_t t = (time_t)unixSeconds;
    char b[32];
    strftime(b, sizeof b, "%Y-%m-%d %H:%M", localtime(&t));
    return b;
}
void sleepMs(int ms) { std::this_thread::sleep_for(std::chrono::milliseconds(ms)); }

bool readFile(const std::string& path, std::string& out) {
    std::ifstream f(fs::u8path(path), std::ios::binary);
    if (!f) return false;
    std::ostringstream ss; ss << f.rdbuf(); out = ss.str();
    return true;
}
bool writeFile(const std::string& path, const std::string& data) {
    std::error_code ec;
    auto parent = fs::u8path(path).parent_path();
    if (!parent.empty()) fs::create_directories(parent, ec);
    std::string tmp = path + ".tmp";
    {
        std::ofstream f(fs::u8path(tmp), std::ios::binary | std::ios::trunc);
        if (!f) return false;
        f.write(data.data(), data.size());
        if (!f) return false;
    }
    fs::rename(fs::u8path(tmp), fs::u8path(path), ec); // atomic replace for crash safety
    return !ec;
}
bool fileExists(const std::string& path) { std::error_code ec; return fs::exists(fs::u8path(path), ec); }
bool makeDirs(const std::string& path) { std::error_code ec; fs::create_directories(fs::u8path(path), ec); return !ec; }
bool removeFile(const std::string& path) { std::error_code ec; return fs::remove(fs::u8path(path), ec); }
int64_t fileSize(const std::string& path) { std::error_code ec; auto s = fs::file_size(fs::u8path(path), ec); return ec ? -1 : (int64_t)s; }
std::vector<std::string> listDir(const std::string& path) {
    std::vector<std::string> r; std::error_code ec;
    for (auto& e : fs::directory_iterator(fs::u8path(path), ec)) r.push_back(e.path().filename().u8string());
    return r;
}
int64_t dirSize(const std::string& path) {
    int64_t total = 0; std::error_code ec;
    for (auto& e : fs::recursive_directory_iterator(fs::u8path(path), ec))
        if (e.is_regular_file(ec)) total += (int64_t)e.file_size(ec);
    return total;
}
std::string joinPath(const std::string& a, const std::string& b) {
    if (a.empty()) return b;
    char last = a.back();
    if (last == '/' || last == '\\') return a + b;
    return a + "/" + b;
}

std::string exeDirectory() {
#ifdef _WIN32
    wchar_t buf[MAX_PATH]; GetModuleFileNameW(nullptr, buf, MAX_PATH);
    return fs::path(buf).parent_path().u8string();
#else
    char buf[4096]; ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n <= 0) return ".";
    buf[n] = 0;
    return fs::path(buf).parent_path().u8string();
#endif
}

std::string findExecutable(const std::string& name, const std::vector<std::string>& extraDirs) {
#ifdef _WIN32
    std::string exe = name + ".exe"; const char sep = ';';
#else
    std::string exe = name; const char sep = ':';
#endif
    for (auto& d : extraDirs) { std::string p = joinPath(d, exe); if (fileExists(p)) return p; }
    const char* path = getenv("PATH");
    if (!path) return "";
    std::string ps(path); size_t start = 0;
    while (start <= ps.size()) {
        size_t e = ps.find(sep, start); if (e == std::string::npos) e = ps.size();
        std::string p = joinPath(ps.substr(start, e - start), exe);
        if (!ps.substr(start, e - start).empty() && fileExists(p)) return p;
        start = e + 1;
    }
    return "";
}

// ---------------------------------------------------------------- Process
#ifdef _WIN32
static std::wstring widen(const std::string& s) {
    int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
    std::wstring w(n, 0); MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, &w[0], n);
    if (!w.empty() && w.back() == 0) w.pop_back();
    return w;
}
static std::wstring quoteArg(const std::wstring& a) {
    if (!a.empty() && a.find_first_of(L" \t\"") == std::wstring::npos) return a;
    std::wstring r = L"\"";
    for (size_t i = 0; i < a.size(); i++) { if (a[i] == L'"') r += L'\\'; r += a[i]; }
    return r + L"\"";
}
#endif

Process::~Process() {
    closeStdin();
#ifdef _WIN32
    if (hOut_) CloseHandle(hOut_);
    if (hProc_) { if (!exited_) WaitForSingleObject(hProc_, 3000); CloseHandle(hProc_); }
#else
    if (out_ >= 0) close(out_);
    if (pid_ > 0 && !exited_) { int st; waitpid(pid_, &st, 0); }
#endif
}

std::unique_ptr<Process> Process::spawn(const std::string& exe, const std::vector<std::string>& args,
                                        bool pipeStdin, bool pipeStdout, const std::string& stderrFile) {
    std::unique_ptr<Process> p(new Process());
#ifdef _WIN32
    SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
    HANDLE inR = nullptr, inW = nullptr, outR = nullptr, outW = nullptr, errH = nullptr;
    if (pipeStdin) { CreatePipe(&inR, &inW, &sa, 1 << 20); SetHandleInformation(inW, HANDLE_FLAG_INHERIT, 0); }
    if (pipeStdout) { CreatePipe(&outR, &outW, &sa, 1 << 20); SetHandleInformation(outR, HANDLE_FLAG_INHERIT, 0); }
    std::wstring errPath = widen(stderrFile.empty() ? std::string("NUL") : stderrFile);
    errH = CreateFileW(errPath.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_ALWAYS, 0, nullptr);
    HANDLE nul = CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, nullptr);
    STARTUPINFOW si{}; si.cb = sizeof(si); si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = pipeStdin ? inR : nul; si.hStdOutput = pipeStdout ? outW : nul; si.hStdError = errH;
    std::wstring cmd = quoteArg(widen(exe));
    for (auto& a : args) { cmd += L" "; cmd += quoteArg(widen(a)); }
    PROCESS_INFORMATION pi{};
    BOOL ok = CreateProcessW(nullptr, &cmd[0], nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi);
    if (inR) CloseHandle(inR);
    if (outW) CloseHandle(outW);
    if (errH && errH != INVALID_HANDLE_VALUE) CloseHandle(errH);
    if (nul && nul != INVALID_HANDLE_VALUE) CloseHandle(nul);
    if (!ok) { if (inW) CloseHandle(inW); if (outR) CloseHandle(outR); ZLOG_E("spawn failed: %s", exe.c_str()); return nullptr; }
    CloseHandle(pi.hThread);
    p->hProc_ = pi.hProcess; p->hIn_ = inW; p->hOut_ = outR;
#else
    int inP[2] = {-1, -1}, outP[2] = {-1, -1};
    if (pipeStdin && pipe(inP) != 0) return nullptr;
    if (pipeStdout && pipe(outP) != 0) return nullptr;
    // Everything the child needs is prepared before fork(): only async-signal-safe calls follow.
    std::vector<char*> av; av.push_back(const_cast<char*>(exe.c_str()));
    for (auto& a : args) av.push_back(const_cast<char*>(a.c_str()));
    av.push_back(nullptr);
    const char* errPath = stderrFile.empty() ? "/dev/null" : stderrFile.c_str();
    pid_t pid = fork();
    if (pid < 0) return nullptr;
    if (pid == 0) {
        if (pipeStdin) { dup2(inP[0], 0); close(inP[0]); close(inP[1]); }
        else { int n = open("/dev/null", O_RDONLY); dup2(n, 0); close(n); }
        if (pipeStdout) { dup2(outP[1], 1); close(outP[0]); close(outP[1]); }
        else { int n = open("/dev/null", O_WRONLY); dup2(n, 1); close(n); }
        int e = open(errPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (e >= 0) { dup2(e, 2); close(e); }
        execvp(exe.c_str(), av.data());
        _exit(127);
    }
    if (pipeStdin) { close(inP[0]); p->in_ = inP[1]; }
    if (pipeStdout) { close(outP[1]); p->out_ = outP[0]; }
    p->pid_ = pid;
    signal(SIGPIPE, SIG_IGN);
#endif
    return p;
}

bool Process::writeAll(const void* data, size_t n) {
    const char* d = (const char*)data;
#ifdef _WIN32
    if (!hIn_) return false;
    while (n) { DWORD w = 0; if (!WriteFile(hIn_, d, (DWORD)std::min<size_t>(n, 1 << 20), &w, nullptr)) return false; d += w; n -= w; }
#else
    if (in_ < 0) return false;
    while (n) { ssize_t w = write(in_, d, n); if (w <= 0) return false; d += w; n -= w; }
#endif
    return true;
}
int Process::readSome(void* buf, size_t n) {
#ifdef _WIN32
    if (!hOut_) return 0; DWORD r = 0;
    if (!ReadFile(hOut_, buf, (DWORD)n, &r, nullptr)) return 0;
    return (int)r;
#else
    if (out_ < 0) return 0; ssize_t r = read(out_, buf, n);
    return r > 0 ? (int)r : 0;
#endif
}
std::string Process::readAll() {
    std::string s; char b[8192]; int r;
    while ((r = readSome(b, sizeof b)) > 0) s.append(b, r);
    return s;
}
void Process::closeStdin() {
#ifdef _WIN32
    if (hIn_) { CloseHandle(hIn_); hIn_ = nullptr; }
#else
    if (in_ >= 0) { close(in_); in_ = -1; }
#endif
}
int Process::wait() {
    if (exited_) return code_;
    closeStdin();
#ifdef _WIN32
    WaitForSingleObject(hProc_, INFINITE); DWORD c = 0; GetExitCodeProcess(hProc_, &c); code_ = (int)c;
#else
    int st = 0; waitpid(pid_, &st, 0); code_ = WIFEXITED(st) ? WEXITSTATUS(st) : -1;
#endif
    exited_ = true;
    return code_;
}
bool Process::running() {
    if (exited_) return false;
#ifdef _WIN32
    if (WaitForSingleObject(hProc_, 0) == WAIT_OBJECT_0) { DWORD c = 0; GetExitCodeProcess(hProc_, &c); code_ = (int)c; exited_ = true; }
#else
    int st = 0; if (waitpid(pid_, &st, WNOHANG) == pid_) { exited_ = true; code_ = WIFEXITED(st) ? WEXITSTATUS(st) : -1; }
#endif
    return !exited_;
}
void Process::kill() {
    if (exited_) return;
#ifdef _WIN32
    TerminateProcess(hProc_, 1);
#else
    ::kill(pid_, SIGTERM);
#endif
    wait();
}

int runCommand(const std::string& exe, const std::vector<std::string>& args, std::string* out) {
    auto p = Process::spawn(exe, args, false, out != nullptr);
    if (!p) return -1;
    if (out) *out = p->readAll();
    return p->wait();
}

// ---------------------------------------------------------------- System stats
SystemStats querySystemStats(const std::string& diskPath) {
    SystemStats s;
    s.cpuCores = (int)std::thread::hardware_concurrency();
    static double lastWall = 0, lastCpu = 0;
    double wall = nowSeconds(), cpu = 0;
#ifdef _WIN32
    FILETIME c, e, k, u;
    if (GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u)) {
        auto ft = [](FILETIME f) { return ((uint64_t(f.dwHighDateTime) << 32) | f.dwLowDateTime) / 1e7; };
        cpu = ft(k) + ft(u);
    }
    MEMORYSTATUSEX ms{}; ms.dwLength = sizeof(ms);
    if (GlobalMemoryStatusEx(&ms)) { s.ramTotalMB = ms.ullTotalPhys / 1048576.0; s.ramUsedMB = (ms.ullTotalPhys - ms.ullAvailPhys) / 1048576.0; }
    PROCESS_MEMORY_COUNTERS pmc{};
    if (GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc))) s.procRamMB = pmc.WorkingSetSize / 1048576.0;
    ULARGE_INTEGER fa, tot, fr;
    if (GetDiskFreeSpaceExA(diskPath.c_str(), &fa, &tot, &fr)) { s.diskFreeGB = fa.QuadPart / 1073741824.0; s.diskTotalGB = tot.QuadPart / 1073741824.0; }
    HKEY key;
    if (RegOpenKeyExA(HKEY_LOCAL_MACHINE, "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", 0, KEY_READ, &key) == ERROR_SUCCESS) {
        char buf[256]; DWORD sz = sizeof buf;
        if (RegQueryValueExA(key, "ProcessorNameString", nullptr, nullptr, (LPBYTE)buf, &sz) == ERROR_SUCCESS) s.cpuName = buf;
        RegCloseKey(key);
    }
#else
    struct rusage ru{};
    getrusage(RUSAGE_SELF, &ru);
    cpu = ru.ru_utime.tv_sec + ru.ru_utime.tv_usec / 1e6 + ru.ru_stime.tv_sec + ru.ru_stime.tv_usec / 1e6;
    s.procRamMB = ru.ru_maxrss / 1024.0;
    std::string mi;
    if (readFile("/proc/meminfo", mi)) {
        double total = 0, avail = 0;
        sscanf(strstr(mi.c_str(), "MemTotal:") ? strstr(mi.c_str(), "MemTotal:") : "", "MemTotal: %lf", &total);
        const char* a = strstr(mi.c_str(), "MemAvailable:");
        if (a) sscanf(a, "MemAvailable: %lf", &avail);
        s.ramTotalMB = total / 1024; s.ramUsedMB = (total - avail) / 1024;
    }
    std::string st;
    if (readFile("/proc/self/status", st)) { const char* r = strstr(st.c_str(), "VmRSS:"); if (r) { double kb = 0; sscanf(r, "VmRSS: %lf", &kb); s.procRamMB = kb / 1024; } }
    struct statvfs vfs{};
    if (statvfs(diskPath.c_str(), &vfs) == 0) { s.diskFreeGB = double(vfs.f_bavail) * vfs.f_frsize / 1073741824.0; s.diskTotalGB = double(vfs.f_blocks) * vfs.f_frsize / 1073741824.0; }
    std::string ci;
    if (readFile("/proc/cpuinfo", ci)) { auto p = ci.find("model name"); if (p != std::string::npos) { auto c2 = ci.find(':', p); auto e2 = ci.find('\n', p); s.cpuName = ci.substr(c2 + 2, e2 - c2 - 2); } }
#endif
    if (lastWall > 0 && wall > lastWall) s.cpuPercent = 100.0 * (cpu - lastCpu) / ((wall - lastWall) * std::max(1, s.cpuCores));
    lastWall = wall; lastCpu = cpu;
    return s;
}

std::vector<std::string> localIPv4Addresses() {
    std::vector<std::string> r;
#ifdef _WIN32
    char host[256];
    if (gethostname(host, sizeof host) == 0) {
        addrinfo hints{}, *res = nullptr; hints.ai_family = AF_INET;
        if (getaddrinfo(host, nullptr, &hints, &res) == 0) {
            for (auto* p = res; p; p = p->ai_next) {
                char b[64]; inet_ntop(AF_INET, &((sockaddr_in*)p->ai_addr)->sin_addr, b, sizeof b);
                if (std::string(b) != "127.0.0.1") r.push_back(b);
            }
            freeaddrinfo(res);
        }
    }
#else
    ifaddrs* ifs = nullptr;
    if (getifaddrs(&ifs) == 0) {
        for (auto* i = ifs; i; i = i->ifa_next) {
            if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET) continue;
            char b[64]; inet_ntop(AF_INET, &((sockaddr_in*)i->ifa_addr)->sin_addr, b, sizeof b);
            if (std::string(b) != "127.0.0.1") r.push_back(b);
        }
        freeifaddrs(ifs);
    }
#endif
    return r;
}

} // namespace zmf
