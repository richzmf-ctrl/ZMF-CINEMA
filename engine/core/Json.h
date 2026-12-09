// ZMF Reality Engine - minimal JSON value, parser and serializer.
// Used for scene description files, save states, network API and settings.
#pragma once
#include <string>
#include <vector>
#include <map>
#include <memory>
#include <cstdint>

namespace zmf {

class Json {
public:
    enum class Type { Null, Bool, Number, String, Array, Object };
    Json() = default;
    Json(std::nullptr_t) {}
    Json(bool b) : type_(Type::Bool), b_(b) {}
    Json(int v) : type_(Type::Number), n_(v) {}
    Json(int64_t v) : type_(Type::Number), n_(double(v)) {}
    Json(uint64_t v) : type_(Type::Number), n_(double(v)) {}
    Json(unsigned v) : type_(Type::Number), n_(v) {}
    Json(float v) : type_(Type::Number), n_(v) {}
    Json(double v) : type_(Type::Number), n_(v) {}
    Json(const char* s) : type_(Type::String), s_(s) {}
    Json(const std::string& s) : type_(Type::String), s_(s) {}
    static Json array() { Json j; j.type_ = Type::Array; return j; }
    static Json object() { Json j; j.type_ = Type::Object; return j; }

    Type type() const { return type_; }
    bool isNull() const { return type_ == Type::Null; }
    bool isObject() const { return type_ == Type::Object; }
    bool isArray() const { return type_ == Type::Array; }
    bool isString() const { return type_ == Type::String; }
    bool isNumber() const { return type_ == Type::Number; }

    double num(double def = 0) const { return type_ == Type::Number ? n_ : (type_ == Type::Bool ? (b_ ? 1 : 0) : def); }
    float f(float def = 0) const { return float(num(def)); }
    int i(int def = 0) const { return int(num(def)); }
    int64_t i64(int64_t def = 0) const { return type_ == Type::Number ? int64_t(n_) : def; }
    bool boolean(bool def = false) const { return type_ == Type::Bool ? b_ : (type_ == Type::Number ? n_ != 0 : def); }
    const std::string& str() const { static const std::string empty; return type_ == Type::String ? s_ : empty; }
    std::string str(const std::string& def) const { return type_ == Type::String ? s_ : def; }

    // Array
    size_t size() const { return type_ == Type::Array ? arr_.size() : (type_ == Type::Object ? obj_.size() : 0); }
    void push(const Json& v) { if (type_ != Type::Array) { type_ = Type::Array; arr_.clear(); } arr_.push_back(v); }
    const Json& operator[](size_t i) const { static const Json nul; return (type_ == Type::Array && i < arr_.size()) ? arr_[i] : nul; }
    Json& at(size_t i) { return arr_[i]; }
    const std::vector<Json>& items() const { return arr_; }

    // Object
    Json& operator[](const std::string& k) { if (type_ != Type::Object) { type_ = Type::Object; obj_.clear(); } return obj_[k]; }
    Json& operator[](const char* k) { return (*this)[std::string(k)]; }
    const Json& get(const std::string& k) const {
        static const Json nul;
        if (type_ != Type::Object) return nul;
        auto it = obj_.find(k);
        return it == obj_.end() ? nul : it->second;
    }
    bool has(const std::string& k) const { return type_ == Type::Object && obj_.count(k); }
    const std::map<std::string, Json>& fields() const { return obj_; }

    std::string dump(bool pretty = false) const;
    static Json parse(const std::string& text, std::string* err = nullptr);

private:
    void dumpTo(std::string& out, bool pretty, int indent) const;
    Type type_ = Type::Null;
    bool b_ = false;
    double n_ = 0;
    std::string s_;
    std::vector<Json> arr_;
    std::map<std::string, Json> obj_;
};

std::string jsonEscape(const std::string& s);

} // namespace zmf
