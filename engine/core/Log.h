// ZMF Reality Engine - logging.
#pragma once
#include <string>
#include <cstdarg>

namespace zmf {
enum class LogLevel { Debug, Info, Warn, Error };
void logSetFile(const std::string& path);
void logSetLevel(LogLevel lvl);
void logWrite(LogLevel lvl, const char* fmt, ...);
std::string strf(const char* fmt, ...);
} // namespace zmf

#define ZLOG_D(...) ::zmf::logWrite(::zmf::LogLevel::Debug, __VA_ARGS__)
#define ZLOG_I(...) ::zmf::logWrite(::zmf::LogLevel::Info, __VA_ARGS__)
#define ZLOG_W(...) ::zmf::logWrite(::zmf::LogLevel::Warn, __VA_ARGS__)
#define ZLOG_E(...) ::zmf::logWrite(::zmf::LogLevel::Error, __VA_ARGS__)
