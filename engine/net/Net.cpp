#include "Net.h"
#include "../core/Log.h"
#include "../platform/Platform.h"
#include <algorithm>
#include <cstring>
#include <sstream>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
typedef int socklen_t;
#define CLOSESOCK closesocket
typedef SOCKET SOCKT;
#define SOCKERR_AGAIN (WSAGetLastError() == WSAEWOULDBLOCK)
#else
#include <arpa/inet.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
#define CLOSESOCK ::close
typedef int SOCKT;
#endif

namespace zmf {

bool netInit() {
    static bool done = false;
    if (done) return true;
#ifdef _WIN32
    WSADATA d;
    if (WSAStartup(MAKEWORD(2, 2), &d) != 0) return false;
#else
    signal(SIGPIPE, SIG_IGN);
#endif
    done = true;
    return true;
}

static void setTimeouts(intptr_t s, double seconds) {
#ifdef _WIN32
    DWORD ms = DWORD(seconds * 1000);
    setsockopt((SOCKET)s, SOL_SOCKET, SO_RCVTIMEO, (const char*)&ms, sizeof ms);
    setsockopt((SOCKET)s, SOL_SOCKET, SO_SNDTIMEO, (const char*)&ms, sizeof ms);
#else
    timeval tv; tv.tv_sec = long(seconds); tv.tv_usec = long((seconds - long(seconds)) * 1e6);
    setsockopt((int)s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
    setsockopt((int)s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
#endif
}

bool HttpConnection::sendAll(const void* data, size_t n) {
    const char* p = (const char*)data;
    while (n > 0 && alive_) {
        int k = ::send((SOCKT)sock_, p, (int)std::min<size_t>(n, 1 << 20), 0);
        if (k <= 0) { alive_ = false; return false; }
        p += k; n -= k;
    }
    return alive_;
}

std::string HttpServer::urlDecode(const std::string& s) {
    std::string o;
    for (size_t i = 0; i < s.size(); i++) {
        if (s[i] == '+') o += ' ';
        else if (s[i] == '%' && i + 2 < s.size()) { o += (char)strtol(s.substr(i + 1, 2).c_str(), nullptr, 16); i += 2; }
        else o += s[i];
    }
    return o;
}

std::string HttpServer::mimeFor(const std::string& p) {
    auto ends = [&](const char* e) { size_t n = strlen(e); return p.size() >= n && p.compare(p.size() - n, n, e) == 0; };
    if (ends(".html")) return "text/html; charset=utf-8";
    if (ends(".js")) return "application/javascript";
    if (ends(".css")) return "text/css";
    if (ends(".json") || ends(".webmanifest")) return "application/json";
    if (ends(".m3u8")) return "application/vnd.apple.mpegurl";
    if (ends(".ts")) return "video/mp2t";
    if (ends(".mp4") || ends(".m4s")) return "video/mp4";
    if (ends(".png")) return "image/png";
    if (ends(".jpg") || ends(".jpeg")) return "image/jpeg";
    if (ends(".svg")) return "image/svg+xml";
    if (ends(".wav")) return "audio/wav";
    if (ends(".vtt")) return "text/vtt";
    if (ends(".srt")) return "text/plain; charset=utf-8";
    return "application/octet-stream";
}

HttpServer::~HttpServer() { stop(); }

bool HttpServer::start(const std::string& bindAddr, int port, Handler h, std::string& err) {
    netInit();
    handler_ = std::move(h);
    auto s = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if ((intptr_t)s < 0) { err = "socket() failed"; return false; }
    int yes = 1;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char*)&yes, sizeof yes);
    sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons((uint16_t)port);
    inet_pton(AF_INET, bindAddr.c_str(), &a.sin_addr);
    if (::bind(s, (sockaddr*)&a, sizeof a) != 0) { err = strf("cannot bind %s:%d (port in use?)", bindAddr.c_str(), port); CLOSESOCK(s); return false; }
    if (::listen(s, 32) != 0) { err = "listen() failed"; CLOSESOCK(s); return false; }
    socklen_t len = sizeof a; getsockname(s, (sockaddr*)&a, &len);
    port_ = ntohs(a.sin_port);
    listen_ = (intptr_t)s;
    running_ = true;
    thread_ = std::thread([this] { acceptLoop(); });
    return true;
}

void HttpServer::stop() {
    if (!running_) return;
    running_ = false;
    if (thread_.joinable()) thread_.join();
    if (listen_ >= 0) { CLOSESOCK((SOCKT)listen_); listen_ = -1; }
}

void HttpServer::acceptLoop() {
    while (running_) {
        // Wait with a timeout so stop() never hangs on a blocking accept().
#ifdef _WIN32
        fd_set fs; FD_ZERO(&fs); FD_SET((SOCKT)listen_, &fs); timeval tv{0, 250000};
        if (select(0, &fs, nullptr, nullptr, &tv) <= 0) continue;
#else
        pollfd pf{(int)listen_, POLLIN, 0};
        if (poll(&pf, 1, 250) <= 0) continue;
#endif
        if (!running_) break;
        sockaddr_in ca{}; socklen_t cl = sizeof ca;
        auto c = ::accept((SOCKT)listen_, (sockaddr*)&ca, &cl);
        if ((intptr_t)c < 0 || !running_) { if (!running_) break; sleepMs(5); continue; }
        char ip[64] = {0}; inet_ntop(AF_INET, &ca.sin_addr, ip, sizeof ip);
        int one = 1; setsockopt(c, IPPROTO_TCP, TCP_NODELAY, (const char*)&one, sizeof one);
        std::thread([this, c, r = std::string(ip)] { serve((intptr_t)c, r); }).detach();
    }
}

static bool recvRequest(intptr_t s, HttpRequest& rq) {
    std::string buf;
    char tmp[8192];
    size_t hdrEnd = std::string::npos;
    while ((hdrEnd = buf.find("\r\n\r\n")) == std::string::npos) {
        int k = ::recv((SOCKT)s, tmp, sizeof tmp, 0);
        if (k <= 0) return false;
        buf.append(tmp, k);
        if (buf.size() > 64 * 1024) return false;
    }
    std::istringstream hs(buf.substr(0, hdrEnd));
    std::string line;
    std::getline(hs, line);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    std::istringstream ls(line);
    std::string target;
    ls >> rq.method >> target >> rq.version;
    size_t q = target.find('?');
    rq.path = HttpServer::urlDecode(target.substr(0, q));
    if (q != std::string::npos) {
        rq.query = target.substr(q + 1);
        std::istringstream qs(rq.query); std::string kv;
        while (std::getline(qs, kv, '&')) { size_t e = kv.find('='); rq.params[HttpServer::urlDecode(kv.substr(0, e))] = e == std::string::npos ? "" : HttpServer::urlDecode(kv.substr(e + 1)); }
    }
    while (std::getline(hs, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        size_t c = line.find(':'); if (c == std::string::npos) continue;
        std::string k = line.substr(0, c), v = line.substr(c + 1);
        std::transform(k.begin(), k.end(), k.begin(), ::tolower);
        while (!v.empty() && v[0] == ' ') v.erase(v.begin());
        rq.headers[k] = v;
    }
    size_t clen = (size_t)atol(rq.header("content-length").c_str());
    if (clen > 4 * 1024 * 1024) return false;
    rq.body = buf.substr(hdrEnd + 4);
    while (rq.body.size() < clen) {
        int k = ::recv((SOCKT)s, tmp, sizeof tmp, 0);
        if (k <= 0) return false;
        rq.body.append(tmp, k);
    }
    return true;
}

static const char* statusText(int s) {
    switch (s) { case 200: return "OK"; case 206: return "Partial Content"; case 204: return "No Content"; case 302: return "Found"; case 304: return "Not Modified";
        case 400: return "Bad Request"; case 401: return "Unauthorized"; case 403: return "Forbidden"; case 404: return "Not Found"; case 416: return "Range Not Satisfiable";
        case 429: return "Too Many Requests"; case 500: return "Internal Server Error"; case 503: return "Service Unavailable"; default: return "OK"; }
}

void HttpServer::serve(intptr_t s, std::string remote) {
    active_++;
    setTimeouts(s, 30);
    HttpConnection conn(s);
    for (int keep = 0; keep < 100 && running_; keep++) {
        HttpRequest rq; rq.remote = remote;
        if (!recvRequest(s, rq)) break;
        HttpResponse rs;
        try { rs = handler_(rq); } catch (std::exception& e) { rs = HttpResponse::text(500, e.what()); }
        std::string hdr;
        bool head = rq.method == "HEAD";
        auto common = [&](std::string& h) {
            h += "Server: ZMF-RTV/0.1\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n";
            for (auto& kv : rs.headers) h += kv.first + ": " + kv.second + "\r\n";
        };
        if (rs.stream) {
            hdr = strf("HTTP/1.1 %d %s\r\nContent-Type: %s\r\nConnection: close\r\n", rs.status, statusText(rs.status), rs.contentType.c_str());
            common(hdr); hdr += "\r\n";
            if (!conn.sendAll(hdr)) break;
            setTimeouts(s, 10);
            while (running_ && conn.alive() && rs.stream(conn)) {}
            break;
        }
        if (!rs.filePath.empty()) {
            int64_t size = fileSize(rs.filePath);
            FILE* f = size >= 0 ? fopen(rs.filePath.c_str(), "rb") : nullptr;
            if (!f) {
                std::string b = "not found";
                hdr = strf("HTTP/1.1 404 Not Found\r\nContent-Length: %zu\r\nContent-Type: text/plain\r\n\r\n", b.size());
                conn.sendAll(hdr + b);
                continue;
            }
            int64_t start = 0, end = size - 1; int status = 200;
            std::string range = rq.header("range");
            if (range.rfind("bytes=", 0) == 0 && size > 0) {
                std::string r = range.substr(6); size_t d = r.find('-');
                std::string a = r.substr(0, d), b = d == std::string::npos ? "" : r.substr(d + 1);
                if (a.empty()) { start = std::max<int64_t>(0, size - atoll(b.c_str())); }
                else { start = atoll(a.c_str()); if (!b.empty()) end = std::min<int64_t>(size - 1, atoll(b.c_str())); }
                if (start > end || start >= size) {
                    hdr = strf("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */%lld\r\nContent-Length: 0\r\n\r\n", (long long)size);
                    conn.sendAll(hdr); fclose(f); continue;
                }
                status = 206;
            }
            int64_t len = size > 0 ? end - start + 1 : 0;
            std::string ct = rs.contentType.rfind("text/plain", 0) == 0 ? mimeFor(rs.filePath) : rs.contentType;
            hdr = strf("HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %lld\r\nAccept-Ranges: bytes\r\n", status, statusText(status), ct.c_str(), (long long)len);
            if (status == 206) hdr += strf("Content-Range: bytes %lld-%lld/%lld\r\n", (long long)start, (long long)end, (long long)size);
            common(hdr); hdr += "\r\n";
            bool ok = conn.sendAll(hdr);
            if (ok && !head && len > 0) {
                fseek(f, (long)start, SEEK_SET);
                std::vector<char> buf(256 * 1024);
                int64_t left = len;
                while (left > 0 && ok) {
                    size_t k = fread(buf.data(), 1, (size_t)std::min<int64_t>(left, (int64_t)buf.size()), f);
                    if (k == 0) break;
                    ok = conn.sendAll(buf.data(), k); left -= k;
                }
            }
            fclose(f);
            if (!ok) break;
            continue;
        }
        hdr = strf("HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\n", rs.status, statusText(rs.status), rs.contentType.c_str(), rs.body.size());
        common(hdr); hdr += "\r\n";
        if (!conn.sendAll(hdr) || (!head && !conn.sendAll(rs.body))) break;
        if (rq.header("connection") == "close") break;
    }
    CLOSESOCK((SOCKT)s);
    active_--;
}

int httpRequest(const std::string& host, int port, const std::string& method, const std::string& path, const std::string& body,
                const std::string& contentType, std::string& response, double timeoutSeconds) {
    netInit();
    addrinfo hints{}, *res = nullptr;
    hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &res) != 0 || !res) return -1;
    auto s = ::socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if ((intptr_t)s < 0) { freeaddrinfo(res); return -1; }
    setTimeouts((intptr_t)s, timeoutSeconds);
    if (::connect(s, res->ai_addr, (int)res->ai_addrlen) != 0) { freeaddrinfo(res); CLOSESOCK(s); return -1; }
    freeaddrinfo(res);
    std::string req = strf("%s %s HTTP/1.1\r\nHost: %s:%d\r\nConnection: close\r\nContent-Type: %s\r\nContent-Length: %zu\r\n\r\n", method.c_str(), path.c_str(), host.c_str(), port, contentType.c_str(), body.size()) + body;
    HttpConnection c((intptr_t)s);
    if (!c.sendAll(req)) { CLOSESOCK(s); return -1; }
    std::string all; char tmp[16384];
    double deadline = nowSeconds() + timeoutSeconds;
    for (;;) {
        int k = ::recv(s, tmp, sizeof tmp, 0);
        if (k <= 0) break;
        all.append(tmp, k);
        if (nowSeconds() > deadline) break;
    }
    CLOSESOCK(s);
    size_t he = all.find("\r\n\r\n");
    if (he == std::string::npos) return -1;
    int status = atoi(all.c_str() + all.find(' ') + 1);
    std::string headers = all.substr(0, he);
    std::string b = all.substr(he + 4);
    std::string lower = headers; std::transform(lower.begin(), lower.end(), lower.begin(), ::tolower);
    if (lower.find("transfer-encoding: chunked") != std::string::npos) {
        std::string out; size_t p = 0;
        while (p < b.size()) {
            size_t e = b.find("\r\n", p); if (e == std::string::npos) break;
            long n = strtol(b.substr(p, e - p).c_str(), nullptr, 16);
            if (n <= 0) break;
            out += b.substr(e + 2, n); p = e + 2 + n + 2;
        }
        b = out;
    }
    response = b;
    return status;
}

TcpPipeServer::~TcpPipeServer() { close(); }

bool TcpPipeServer::listenLoopback(int& portOut, std::string& err) {
    netInit();
    auto s = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = 0; inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
    if (::bind(s, (sockaddr*)&a, sizeof a) != 0 || ::listen(s, 1) != 0) { err = "loopback listen failed"; CLOSESOCK(s); return false; }
    socklen_t len = sizeof a; getsockname(s, (sockaddr*)&a, &len);
    portOut = ntohs(a.sin_port);
    listen_ = (intptr_t)s;
    return true;
}

bool TcpPipeServer::acceptClient(double timeoutSeconds) {
    if (listen_ < 0) return false;
#ifdef _WIN32
    fd_set fs; FD_ZERO(&fs); FD_SET((SOCKET)listen_, &fs);
    timeval tv; tv.tv_sec = long(timeoutSeconds); tv.tv_usec = 0;
    if (select(0, &fs, nullptr, nullptr, &tv) <= 0) return false;
#else
    pollfd p{(int)listen_, POLLIN, 0};
    if (poll(&p, 1, int(timeoutSeconds * 1000)) <= 0) return false;
#endif
    auto c = ::accept((SOCKT)listen_, nullptr, nullptr);
    if ((intptr_t)c < 0) return false;
    client_ = (intptr_t)c;
    int big = 4 << 20; setsockopt(c, SOL_SOCKET, SO_SNDBUF, (const char*)&big, sizeof big);
    return true;
}

bool TcpPipeServer::write(const void* data, size_t n) {
    if (client_ < 0) return false;
    HttpConnection c(client_);
    return c.sendAll(data, n);
}

void TcpPipeServer::close() {
    if (client_ >= 0) { CLOSESOCK((SOCKT)client_); client_ = -1; }
    if (listen_ >= 0) { CLOSESOCK((SOCKT)listen_); listen_ = -1; }
}

} // namespace zmf
