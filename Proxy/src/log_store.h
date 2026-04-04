#pragma once

#include <cstddef>
#include <deque>
#include <string>
#include <vector>
#include <nlohmann/json.hpp>

struct LogEntry
{
    std::string timestamp;
    nlohmann::json original_payload;
    nlohmann::json cleaned_payload;
    std::vector<std::string> removed_keys;
};

class LogStore
{
public:
    static constexpr std::size_t kMaxStoredLogs = 1;

    explicit LogStore(std::string path);
    void append(const LogEntry &entry);
    std::vector<nlohmann::json> readRecent(std::size_t limit) const;
    nlohmann::json stats() const;

private:
    void loadFromDisk();
    void flushLogsToDisk() const;
    void flushStatsToDisk() const;

    std::string path_;
    std::string stats_path_;
    std::deque<nlohmann::json> recent_rows_;
    std::size_t total_requests_ = 0;
    std::size_t total_blocked_keys_ = 0;
};
