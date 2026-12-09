// ZMF Reality Engine - fixed thread pool with parallel-for.
#pragma once
#include <thread>
#include <vector>
#include <functional>
#include <mutex>
#include <condition_variable>
#include <atomic>

namespace zmf {

class ThreadPool {
public:
    explicit ThreadPool(int threads = 0) {
        int n = threads > 0 ? threads : std::max(1, (int)std::thread::hardware_concurrency() - 1);
        for (int i = 0; i < n; i++) workers_.emplace_back([this] { loop(); });
    }
    ~ThreadPool() {
        { std::lock_guard<std::mutex> lk(m_); stop_ = true; }
        cv_.notify_all();
        for (auto& t : workers_) t.join();
    }
    int size() const { return (int)workers_.size() + 1; }
    // Runs fn(i) for i in [0,count) across workers + calling thread; blocks until done.
    void parallelFor(int count, const std::function<void(int)>& fn) {
        if (count <= 1 || workers_.empty()) { for (int i = 0; i < count; i++) fn(i); return; }
        std::atomic<int> next{0}, done{0};
        auto job = [&] { int i; while ((i = next.fetch_add(1)) < count) { fn(i); done.fetch_add(1); } };
        {
            std::lock_guard<std::mutex> lk(m_);
            for (size_t w = 0; w < workers_.size(); w++) tasks_.push_back(job);
        }
        cv_.notify_all();
        job();
        while (done.load() < count) std::this_thread::yield();
        // Ensure no worker still references 'job' before returning.
        std::unique_lock<std::mutex> lk(m_);
        tasks_.clear();
        idleCv_.wait(lk, [&] { return active_ == 0; });
    }
private:
    void loop() {
        while (true) {
            std::function<void()> t;
            {
                std::unique_lock<std::mutex> lk(m_);
                cv_.wait(lk, [&] { return stop_ || !tasks_.empty(); });
                if (stop_) return;
                t = std::move(tasks_.back()); tasks_.pop_back();
                active_++;
            }
            t();
            { std::lock_guard<std::mutex> lk(m_); active_--; }
            idleCv_.notify_all();
        }
    }
    std::vector<std::thread> workers_;
    std::vector<std::function<void()>> tasks_;
    std::mutex m_;
    std::condition_variable cv_, idleCv_;
    int active_ = 0;
    bool stop_ = false;
};

} // namespace zmf
