#include "Log.h"
#include <cstdio>
#include <mutex>
#include <ctime>
#include <vector>

namespace zmf {
static std::mutex g_logMutex;
static FILE* g_logFile = nullptr;
static LogLevel g_level = LogLevel::Info;

void logSetFile(const std::string& path) {
    std::lock_guard<std::mutex> lk(g_logMutex);
    if (g_logFile) fclose(g_logFile);
    g_logFile = fopen(path.c_str(), "a");
}
void logSetLevel(LogLevel lvl) { g_level = lvl; }

std::string strf(const char* fmt, ...) {
    va_list ap; va_start(ap, fmt);
    va_list ap2; va_copy(ap2, ap);
    int n = vsnprintf(nullptr, 0, fmt, ap);
    va_end(ap);
    std::string s(n > 0 ? n : 0, '\0');
    if (n > 0) vsnprintf(&s[0], n + 1, fmt, ap2);
    va_end(ap2);
    return s;
}

void logWrite(LogLevel lvl, const char* fmt, ...) {
    if (lvl < g_level) return;
    va_list ap; va_start(ap, fmt);
    char buf[2048];
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    static const char* names[] = {"DBG", "INF", "WRN", "ERR"};
    time_t t = time(nullptr);
    char ts[32];
    strftime(ts, sizeof(ts), "%H:%M:%S", localtime(&t));
    std::lock_guard<std::mutex> lk(g_logMutex);
    fprintf(stderr, "[%s %s] %s\n", ts, names[int(lvl)], buf);
    if (g_logFile) { fprintf(g_logFile, "[%s %s] %s\n", ts, names[int(lvl)], buf); fflush(g_logFile); }
}
} // namespace zmf
