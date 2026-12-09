// ZMF Reality Engine - deterministic random number generation.
// Every simulation system draws from seeded streams so seasons are reproducible
// given the same seed and inputs (useful for testing and bug reports).
#pragma once
#include <cstdint>
#include <string>
#include <vector>
#include <cmath>

namespace zmf {

inline uint64_t splitmix64(uint64_t& x) {
    uint64_t z = (x += 0x9E3779B97F4A7C15ull);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
    return z ^ (z >> 31);
}

inline uint64_t hashString(const std::string& s, uint64_t seed = 1469598103934665603ull) {
    uint64_t h = seed;
    for (unsigned char c : s) { h ^= c; h *= 1099511628211ull; }
    return h;
}

class Rng {
public:
    explicit Rng(uint64_t seed = 0x5EED) { reseed(seed); }
    void reseed(uint64_t seed) { uint64_t s = seed; a_ = splitmix64(s); b_ = splitmix64(s); if (!a_ && !b_) a_ = 1; }
    uint64_t next() { // xorshift128+
        uint64_t s1 = a_; const uint64_t s0 = b_;
        a_ = s0; s1 ^= s1 << 23; b_ = s1 ^ s0 ^ (s1 >> 17) ^ (s0 >> 26);
        return b_ + s0;
    }
    float uniform() { return (next() >> 40) * (1.0f / 16777216.0f); }
    float range(float lo, float hi) { return lo + (hi - lo) * uniform(); }
    int irange(int lo, int hiInclusive) { return lo + int(next() % uint64_t(hiInclusive - lo + 1)); }
    bool chance(float p) { return uniform() < p; }
    float normal(float mean = 0.f, float sd = 1.f) {
        float u1 = std::max(uniform(), 1e-7f), u2 = uniform();
        return mean + sd * std::sqrt(-2.f * std::log(u1)) * std::cos(6.2831853f * u2);
    }
    template <class T> const T& pick(const std::vector<T>& v) { return v[next() % v.size()]; }
    template <class T> void shuffle(std::vector<T>& v) {
        for (size_t i = v.size(); i > 1; i--) std::swap(v[i - 1], v[next() % i]);
    }
    uint64_t stateA() const { return a_; }
    uint64_t stateB() const { return b_; }
    void setState(uint64_t a, uint64_t b) { a_ = a; b_ = b; }
private:
    uint64_t a_, b_;
};

} // namespace zmf
