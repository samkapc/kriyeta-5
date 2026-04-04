#include "log_store.h"

#include <algorithm>
#include <filesystem>
#include <fstream>

namespace
{
    std::string buildStatsPath(const std::string &log_path)
    {
        const std::filesystem::path p(log_path);
        return (p.parent_path() / (p.stem().string() + ".stats.json")).string();
    }

    std::size_t removedKeyCount(const nlohmann::json &row)
    {
        if (row.contains("removed_keys") && row["removed_keys"].is_array())
        {
            return row["removed_keys"].size();
        }
        return 0;
    }
}

LogStore::LogStore(std::string path)
    : path_(std::move(path)),
      stats_path_(buildStatsPath(path_))
{
    loadFromDisk();
}

void LogStore::loadFromDisk()
{
    bool loaded_stats = false;

    std::ifstream stats_in(stats_path_);
    if (stats_in.is_open())
    {
        try
        {
            const auto parsed = nlohmann::json::parse(stats_in);
            const bool has_total_requests = parsed.contains("total_requests") && parsed["total_requests"].is_number_unsigned();
            const bool has_total_blocked_keys = parsed.contains("total_blocked_keys") && parsed["total_blocked_keys"].is_number_unsigned();

            if (has_total_requests && has_total_blocked_keys)
            {
                total_requests_ = parsed["total_requests"].get<std::size_t>();
                total_blocked_keys_ = parsed["total_blocked_keys"].get<std::size_t>();
                loaded_stats = true;
            }
        }
        catch (...)
        {
        }
    }

    std::ifstream in(path_);
    std::string line;
    while (std::getline(in, line))
    {
        try
        {
            auto row = nlohmann::json::parse(line);
            recent_rows_.push_back(row);
            while (recent_rows_.size() > kMaxStoredLogs)
            {
                recent_rows_.pop_front();
            }

            if (!loaded_stats)
            {
                total_requests_++;
                total_blocked_keys_ += removedKeyCount(row);
            }
        }
        catch (...)
        {
        }
    }

    flushLogsToDisk();
    flushStatsToDisk();
}

void LogStore::flushLogsToDisk() const
{
    std::ofstream out(path_, std::ios::trunc);
    if (!out.is_open())
    {
        return;
    }

    for (const auto &row : recent_rows_)
    {
        out << row.dump() << "\n";
    }
}

void LogStore::flushStatsToDisk() const
{
    nlohmann::json stats_row;
    stats_row["total_requests"] = total_requests_;
    stats_row["total_blocked_keys"] = total_blocked_keys_;

    std::ofstream out(stats_path_, std::ios::trunc);
    if (!out.is_open())
    {
        return;
    }

    out << stats_row.dump() << "\n";
}

void LogStore::append(const LogEntry &entry)
{
    nlohmann::json row;
    row["timestamp"] = entry.timestamp;
    row["original_payload"] = entry.original_payload;
    row["cleaned_payload"] = entry.cleaned_payload;
    row["removed_keys"] = entry.removed_keys;

    recent_rows_.push_back(row);
    while (recent_rows_.size() > kMaxStoredLogs)
    {
        recent_rows_.pop_front();
    }

    total_requests_++;
    total_blocked_keys_ += entry.removed_keys.size();

    flushLogsToDisk();
    flushStatsToDisk();
}

std::vector<nlohmann::json> LogStore::readRecent(std::size_t limit) const
{
    std::vector<nlohmann::json> rows;
    if (limit == 0 || recent_rows_.empty())
    {
        return rows;
    }

    const std::size_t requested = std::min(limit, kMaxStoredLogs);
    const std::size_t count = std::min(requested, recent_rows_.size());

    rows.reserve(count);
    auto it = recent_rows_.rbegin();
    for (std::size_t i = 0; i < count; ++i, ++it)
    {
        rows.push_back(*it);
    }
    return rows;
}

nlohmann::json LogStore::stats() const
{
    nlohmann::json result;
    result["total_requests"] = total_requests_;
    result["total_blocked_keys"] = total_blocked_keys_;
    return result;
}
