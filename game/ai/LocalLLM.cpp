#include "LocalLLM.h"
#include "core/Json.h"
#include "core/Log.h"
#include "net/Net.h"

namespace zmf {

LocalLLM::LocalLLM(const LLMConfig& c) : cfg_(c) {
    if (!isLoopback(cfg_.host)) {
        ZLOG_W("LocalLLM: host '%s' is not a loopback address; refusing (runtime AI must stay on this computer).", cfg_.host.c_str());
        cfg_.host = "127.0.0.1";
    }
}

bool LocalLLM::isLoopback(const std::string& h) { return h == "127.0.0.1" || h == "localhost" || h == "::1"; }

bool LocalLLM::probe() {
    std::string resp;
    int st = httpRequest(cfg_.host, cfg_.port, "GET", "/health", "", "text/plain", resp, 1.5);
    available_ = st == 200;
    return available_;
}

std::string LocalLLM::completeSync(const std::string& prompt, int maxTokens) {
    Json req = Json::object();
    req["prompt"] = prompt;
    req["n_predict"] = maxTokens > 0 ? maxTokens : cfg_.maxTokens;
    req["temperature"] = cfg_.temperature;
    req["cache_prompt"] = true;
    Json stop = Json::array(); stop.push("\n"); req["stop"] = stop;
    std::string resp;
    requests_++;
    int st = httpRequest(cfg_.host, cfg_.port, "POST", "/completion", req.dump(), "application/json", resp, cfg_.timeoutSeconds);
    if (st != 200) { failures_++; if (st < 0) available_ = false; return ""; }
    Json j = Json::parse(resp);
    return j.get("content").str();
}

std::future<std::string> LocalLLM::complete(const std::string& prompt, int maxTokens, const std::vector<std::string>&) {
    return std::async(std::launch::async, [this, prompt, maxTokens] { return completeSync(prompt, maxTokens); });
}

} // namespace zmf
