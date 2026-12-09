#include "Json.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>

namespace zmf {

std::string jsonEscape(const std::string& s) {
    std::string o;
    o.reserve(s.size() + 2);
    for (unsigned char c : s) {
        switch (c) {
            case '"': o += "\\\""; break;
            case '\\': o += "\\\\"; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) { char b[8]; snprintf(b, sizeof b, "\\u%04x", c); o += b; }
                else o += char(c);
        }
    }
    return o;
}

std::string Json::dump(bool pretty) const { std::string s; dumpTo(s, pretty, 0); return s; }

void Json::dumpTo(std::string& out, bool pretty, int indent) const {
    auto nl = [&](int ind) { if (pretty) { out += '\n'; out.append(ind * 2, ' '); } };
    switch (type_) {
        case Type::Null: out += "null"; break;
        case Type::Bool: out += b_ ? "true" : "false"; break;
        case Type::Number: {
            if (!std::isfinite(n_)) { out += "0"; break; }
            char b[40];
            if (n_ == std::floor(n_) && std::fabs(n_) < 1e15) snprintf(b, sizeof b, "%lld", (long long)n_);
            else snprintf(b, sizeof b, "%.6g", n_);
            out += b; break;
        }
        case Type::String: out += '"'; out += jsonEscape(s_); out += '"'; break;
        case Type::Array: {
            out += '[';
            for (size_t i = 0; i < arr_.size(); i++) {
                if (i) out += ',';
                nl(indent + 1);
                arr_[i].dumpTo(out, pretty, indent + 1);
            }
            if (!arr_.empty()) nl(indent);
            out += ']'; break;
        }
        case Type::Object: {
            out += '{';
            bool first = true;
            for (auto& kv : obj_) {
                if (!first) out += ',';
                first = false;
                nl(indent + 1);
                out += '"'; out += jsonEscape(kv.first); out += pretty ? "\": " : "\":";
                kv.second.dumpTo(out, pretty, indent + 1);
            }
            if (!obj_.empty()) nl(indent);
            out += '}'; break;
        }
    }
}

namespace {
struct Parser {
    const std::string& s; size_t p = 0; std::string err;
    explicit Parser(const std::string& str) : s(str) {}
    void ws() {
        while (p < s.size()) {
            if (isspace((unsigned char)s[p])) p++;
            else if (s[p] == '/' && p + 1 < s.size() && s[p + 1] == '/') { while (p < s.size() && s[p] != '\n') p++; } // allow // comments in scene files
            else break;
        }
    }
    bool fail(const char* m) { if (err.empty()) err = std::string(m) + " at offset " + std::to_string(p); return false; }
    static void utf8(std::string& o, unsigned cp) {
        if (cp < 0x80) o += char(cp);
        else if (cp < 0x800) { o += char(0xC0 | (cp >> 6)); o += char(0x80 | (cp & 63)); }
        else { o += char(0xE0 | (cp >> 12)); o += char(0x80 | ((cp >> 6) & 63)); o += char(0x80 | (cp & 63)); }
    }
    bool str(std::string& o) {
        if (s[p] != '"') return fail("expected string");
        p++;
        while (p < s.size() && s[p] != '"') {
            char c = s[p++];
            if (c == '\\' && p < s.size()) {
                char e = s[p++];
                switch (e) {
                    case 'n': o += '\n'; break; case 't': o += '\t'; break; case 'r': o += '\r'; break;
                    case 'b': o += '\b'; break; case 'f': o += '\f'; break;
                    case 'u': { if (p + 4 > s.size()) return fail("bad escape"); unsigned cp = strtoul(s.substr(p, 4).c_str(), nullptr, 16); p += 4; utf8(o, cp); break; }
                    default: o += e;
                }
            } else o += c;
        }
        if (p >= s.size()) return fail("unterminated string");
        p++;
        return true;
    }
    bool val(Json& out) {
        ws();
        if (p >= s.size()) return fail("unexpected end");
        char c = s[p];
        if (c == '{') {
            p++; out = Json::object(); ws();
            if (p < s.size() && s[p] == '}') { p++; return true; }
            while (true) {
                ws(); std::string k; if (!str(k)) return false;
                ws(); if (p >= s.size() || s[p] != ':') return fail("expected ':'"); p++;
                if (!val(out[k])) return false;
                ws();
                if (p < s.size() && s[p] == ',') { p++; ws(); if (p < s.size() && s[p] == '}') { p++; return true; } continue; }
                if (p < s.size() && s[p] == '}') { p++; return true; }
                return fail("expected ',' or '}'");
            }
        }
        if (c == '[') {
            p++; out = Json::array(); ws();
            if (p < s.size() && s[p] == ']') { p++; return true; }
            while (true) {
                Json v; if (!val(v)) return false; out.push(v);
                ws();
                if (p < s.size() && s[p] == ',') { p++; ws(); if (p < s.size() && s[p] == ']') { p++; return true; } continue; }
                if (p < s.size() && s[p] == ']') { p++; return true; }
                return fail("expected ',' or ']'");
            }
        }
        if (c == '"') { std::string v; if (!str(v)) return false; out = Json(v); return true; }
        if (s.compare(p, 4, "true") == 0) { p += 4; out = Json(true); return true; }
        if (s.compare(p, 5, "false") == 0) { p += 5; out = Json(false); return true; }
        if (s.compare(p, 4, "null") == 0) { p += 4; out = Json(); return true; }
        char* end = nullptr;
        double d = strtod(s.c_str() + p, &end);
        if (end == s.c_str() + p) return fail("unexpected character");
        p = end - s.c_str();
        out = Json(d);
        return true;
    }
};
} // namespace

Json Json::parse(const std::string& text, std::string* err) {
    Parser ps(text);
    Json out;
    if (!ps.val(out)) { if (err) *err = ps.err; return Json(); }
    if (err) err->clear();
    return out;
}

} // namespace zmf
