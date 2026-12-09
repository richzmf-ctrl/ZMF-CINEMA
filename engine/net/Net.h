// ZMF Reality Engine - minimal TCP/HTTP networking (LAN streaming server and
// loopback client for local services). No TLS: the server is meant for the
// home network/VPN only and every non-public route requires a paired device token.
#pragma once
#include <atomic>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace zmf {

bool netInit();

struct HttpRequest {
    std::string method, path, query, version;
    std::map<std::string, std::string> headers;   // lower-case keys
    std::map<std::string, std::string> params;    // decoded query parameters
    std::string body;
    std::string remote;
    std::string header(const std::string& k) const { auto it = headers.find(k); return it == headers.end() ? "" : it->second; }
    std::string param(const std::string& k) const { auto it = params.find(k); return it == params.end() ? "" : it->second; }
};

class HttpConnection;

struct HttpResponse {
    int status = 200;
    std::string contentType = "text/plain; charset=utf-8";
    std::map<std::string, std::string> headers;
    std::string body;
    std::string filePath;                            // serve a file (supports Range)
    // Streaming body: called repeatedly; return false to end. Used for live MJPEG/WAV/chunked streams.
    std::function<bool(HttpConnection&)> stream;
    static HttpResponse text(int status, const std::string& s) { HttpResponse r; r.status = status; r.body = s; return r; }
    static HttpResponse json(const std::string& s) { HttpResponse r; r.contentType = "application/json"; r.body = s; return r; }
};

class HttpConnection {
public:
    explicit HttpConnection(intptr_t s) : sock_(s) {}
    bool sendAll(const void* data, size_t n);
    bool sendAll(const std::string& s) { return sendAll(s.data(), s.size()); }
    bool alive() const { return alive_; }
    intptr_t socket() const { return sock_; }
private:
    intptr_t sock_;
    bool alive_ = true;
};

class HttpServer {
public:
    using Handler = std::function<HttpResponse(const HttpRequest&)>;
    ~HttpServer();
    bool start(const std::string& bindAddr, int port, Handler h, std::string& err);
    void stop();
    int port() const { return port_; }
    int activeConnections() const { return active_; }
    static std::string mimeFor(const std::string& path);
    static std::string urlDecode(const std::string& s);
private:
    void acceptLoop();
    void serve(intptr_t s, std::string remote);
    intptr_t listen_ = -1;
    int port_ = 0;
    Handler handler_;
    std::thread thread_;
    std::atomic<bool> running_{false};
    std::atomic<int> active_{0};
};

// Blocking HTTP/1.1 client for loopback services (llama-server). Returns status, -1 on failure.
int httpRequest(const std::string& host, int port, const std::string& method, const std::string& path, const std::string& body,
                const std::string& contentType, std::string& response, double timeoutSeconds);

// Listening socket that accepts exactly one TCP client (used to feed FFmpeg via tcp:// URLs).
class TcpPipeServer {
public:
    ~TcpPipeServer();
    bool listenLoopback(int& portOut, std::string& err);
    bool acceptClient(double timeoutSeconds);
    bool write(const void* data, size_t n);
    void close();
private:
    intptr_t listen_ = -1, client_ = -1;
};

} // namespace zmf
