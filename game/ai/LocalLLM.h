// WorldFamilyTree RTV - optional local language model (JARVIS).
// Talks to a llama.cpp `llama-server` process running on THIS computer
// (default http://127.0.0.1:8080) using its /completion endpoint. No cloud API
// is ever contacted: the host is restricted to loopback addresses.
// When no server is reachable the game uses the built-in grammar realiser.
#pragma once
#include <atomic>
#include <future>
#include <string>
#include <vector>

namespace zmf {

struct LLMConfig {
    std::string host = "127.0.0.1";
    int port = 8080;
    int maxTokens = 60;
    float temperature = 0.8f;
    double timeoutSeconds = 8.0;
    std::string serverExe;      // optional: path to llama-server to launch
    std::string modelPath;      // optional: GGUF model for the launched server
};

class LocalLLM {
public:
    explicit LocalLLM(const LLMConfig& cfg = LLMConfig());
    bool probe();                                   // checks /health; sets available()
    bool available() const { return available_; }
    std::future<std::string> complete(const std::string& prompt, int maxTokens = -1, const std::vector<std::string>& stop = {"\n"});
    std::string completeSync(const std::string& prompt, int maxTokens = -1);
    const LLMConfig& config() const { return cfg_; }
    int requests() const { return requests_; }
    int failures() const { return failures_; }
    static bool isLoopback(const std::string& host);
private:
    LLMConfig cfg_;
    std::atomic<bool> available_{false};
    std::atomic<int> requests_{0}, failures_{0};
};

} // namespace zmf
