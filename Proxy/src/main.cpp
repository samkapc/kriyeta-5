#include <algorithm>
#include <atomic>
#include <chrono>
#include <cctype>
#include <cstdlib>
#include <filesystem>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <thread>

#include <httplib.h>
#include <nlohmann/json.hpp>

#include "log_store.h"
#include "privacy_engine.h"

namespace
{
    bool parseOnOffString(const std::string &value, bool &enabled)
    {
        std::string lower;
        lower.reserve(value.size());
        for (unsigned char ch : value)
        {
            lower.push_back(static_cast<char>(std::tolower(ch)));
        }

        if (lower == "on" || lower == "true" || lower == "1")
        {
            enabled = true;
            return true;
        }
        if (lower == "off" || lower == "false" || lower == "0")
        {
            enabled = false;
            return true;
        }
        return false;
    }

    bool parseFilterToggle(const nlohmann::json &input, bool &enabled)
    {
        auto parse_value = [&](const nlohmann::json &value) -> bool
        {
            if (value.is_boolean())
            {
                enabled = value.get<bool>();
                return true;
            }

            if (value.is_string())
            {
                return parseOnOffString(value.get<std::string>(), enabled);
            }

            if (value.is_number_integer())
            {
                const auto num = value.get<int>();
                if (num == 1 || num == 0)
                {
                    enabled = (num == 1);
                    return true;
                }
            }

            return false;
        };

        if (input.is_boolean() || input.is_string() || input.is_number_integer())
        {
            return parse_value(input);
        }

        if (!input.is_object())
        {
            return false;
        }

        auto enabled_it = input.find("enabled");
        if (enabled_it != input.end() && parse_value(*enabled_it))
        {
            return true;
        }

        auto status_it = input.find("status");
        if (status_it != input.end() && parse_value(*status_it))
        {
            return true;
        }

        auto mode_it = input.find("mode");
        if (mode_it != input.end() && parse_value(*mode_it))
        {
            return true;
        }

        return false;
    }

    bool parseBulbStatus(const nlohmann::json &input, bool &is_on)
    {
        auto parse_value = [&](const nlohmann::json &value) -> bool
        {
            if (value.is_boolean())
            {
                is_on = value.get<bool>();
                return true;
            }

            if (value.is_string())
            {
                return parseOnOffString(value.get<std::string>(), is_on);
            }

            if (value.is_number_integer())
            {
                const auto num = value.get<int>();
                if (num == 1 || num == 0)
                {
                    is_on = (num == 1);
                    return true;
                }
            }

            return false;
        };

        if (input.is_boolean() || input.is_string() || input.is_number_integer())
        {
            return parse_value(input);
        }

        if (!input.is_object())
        {
            return false;
        }

        auto status_it = input.find("status");
        if (status_it != input.end() && parse_value(*status_it))
        {
            return true;
        }

        auto mode_it = input.find("mode");
        if (mode_it != input.end() && parse_value(*mode_it))
        {
            return true;
        }

        return false;
    }

    int readLatencyMs()
    {
#ifdef _WIN32
        char *env_raw = nullptr;
        size_t len = 0;
        if (_dupenv_s(&env_raw, &len, "LATENCY_MS") != 0 || !env_raw)
            return 0;
        std::string env(env_raw);
        free(env_raw);
#else
        const char *env_c = std::getenv("LATENCY_MS");
        if (!env_c)
            return 0;
        std::string env(env_c);
#endif
        try
        {
            return std::max(0, std::stoi(env));
        }
        catch (...)
        {
            return 0;
        }
    }

    std::string nowIso8601()
    {
        using clock = std::chrono::system_clock;
        auto now = clock::now();
        auto t = clock::to_time_t(now);
        auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()) % 1000;
        std::tm utc{};
#ifdef _WIN32
        gmtime_s(&utc, &t);
#else
        gmtime_r(&t, &utc);
#endif
        std::ostringstream oss;
        oss << std::put_time(&utc, "%Y-%m-%dT%H:%M:%S") << '.' << std::setw(3) << std::setfill('0') << ms.count() << 'Z';
        return oss.str();
    }

    nlohmann::json simulateDevice(const nlohmann::json &payload)
    {
        nlohmann::json resp;
        resp["mode"] = "offline";
        resp["ack"] = payload.value("command", "noop");
        resp["deviceId"] = payload.value("deviceId", "unknown");
        return resp;
    }

    std::string deriveCommand(const nlohmann::json &input)
    {
        auto it = input.find("status");
        if (it == input.end() || !it->is_string())
            return {};

        const std::string raw = it->get<std::string>();
        std::string lower;
        lower.reserve(raw.size());
        for (unsigned char ch : raw)
        {
            lower.push_back(static_cast<char>(std::tolower(ch)));
        }

        if (lower == "on")
            return "turn_on";
        if (lower == "off")
            return "turn_off";
        return {};
    }

}

int main()
{
    const int latency_ms = readLatencyMs();

    std::atomic<bool> cloud_online{true};
    std::atomic<bool> filtering_enabled{false};
    std::atomic<bool> manual_bulb_on{false};

    std::filesystem::create_directories("data");
    LogStore log_store("data/logs.jsonl");
    PrivacyEngine engine;

    httplib::Server server;

    server.set_default_headers({
        {"Access-Control-Allow-Origin", "*"},
        {"Access-Control-Allow-Headers", "*"},
        {"Access-Control-Allow-Methods", "GET, POST, OPTIONS"},
    });

    auto handle_options = [](const httplib::Request &, httplib::Response &res)
    {
        res.status = 204;
    };

    server.Options("/proxy", handle_options);
    server.Options("/device/control", handle_options);
    server.Options("/proxy/filter", handle_options);
    server.Options("/bulb/force", handle_options);
    server.Options("/logs", handle_options);
    server.Options("/stats", handle_options);
    server.Options("/status", handle_options);

    auto process_payload = [&](const std::string &body, bool is_device_control, httplib::Response &res)
    {
        nlohmann::json input;
        try
        {
            input = nlohmann::json::parse(body);
        }
        catch (...)
        {
            res.status = 400;
            res.set_content("{\"error\":\"invalid json\"}", "application/json");
            return;
        }

        PrivacyResult result;
        if (filtering_enabled.load(std::memory_order_relaxed))
        {
            result = engine.process(input);
        }
        else
        {
            result.cleaned_payload = input;
        }

        if (is_device_control)
        {
            const std::string cmd = deriveCommand(input);
            if (!cmd.empty())
            {
                result.cleaned_payload["command"] = cmd;
            }
        }

        LogEntry entry;
        entry.timestamp = nowIso8601();
        entry.original_payload = input;
        entry.cleaned_payload = result.cleaned_payload;
        entry.removed_keys = result.removed_keys;
        log_store.append(entry);

        if (latency_ms > 0)
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(latency_ms));
        }

        httplib::Client client("192.168.29.194", 3005);
        client.set_connection_timeout(std::chrono::seconds(2));
        client.set_read_timeout(std::chrono::seconds(5));
        auto upstream_res = client.Post("/ingest", result.cleaned_payload.dump(), "application/json");

        if (upstream_res)
        {
            const bool upstream_ok = upstream_res->status >= 200 && upstream_res->status < 300;
            cloud_online.store(upstream_ok, std::memory_order_relaxed);

            const std::string content_type = upstream_res->has_header("Content-Type")
                                                 ? upstream_res->get_header_value("Content-Type")
                                                 : "application/json";
            res.status = upstream_res->status;
            res.set_content(upstream_res->body, content_type);
            return;
        }

        cloud_online.store(false, std::memory_order_relaxed);
        nlohmann::json fallback;
        fallback["status"] = manual_bulb_on.load(std::memory_order_relaxed) ? "on" : "off";
        res.status = 200;
        res.set_content(fallback.dump(), "application/json");
    };

    server.Post("/proxy", [&](const httplib::Request &req, httplib::Response &res)
                { process_payload(req.body, false, res); });

    server.Post("/device/control", [&](const httplib::Request &req, httplib::Response &res)
                { process_payload(req.body, true, res); });

    server.Post("/proxy/filter", [&](const httplib::Request &req, httplib::Response &res)
                {
        nlohmann::json input;
        try
        {
            input = nlohmann::json::parse(req.body);
        }
        catch (...)
        {
            res.status = 400;
            res.set_content("{\"error\":\"invalid json\"}", "application/json");
            return;
        }

        bool enabled = true;
        if (!parseFilterToggle(input, enabled))
        {
            res.status = 400;
            res.set_content("{\"error\":\"expected mode/enabled/status as on|off, true|false, or 1|0\"}", "application/json");
            return;
        }

        filtering_enabled.store(enabled, std::memory_order_relaxed);

        nlohmann::json out;
        out["mode"] = enabled ? "on" : "off";
        res.status = 200;
        res.set_content(out.dump(), "application/json"); });

    server.Get("/proxy/filter", [&](const httplib::Request &, httplib::Response &res)
               {
        nlohmann::json out;
        const bool enabled = filtering_enabled.load(std::memory_order_relaxed);
        out["mode"] = enabled ? "on" : "off";
        res.status = 200;
        res.set_content(out.dump(), "application/json"); });

    server.Post("/bulb/force", [&](const httplib::Request &req, httplib::Response &res)
                {
        nlohmann::json input;
        try
        {
            input = nlohmann::json::parse(req.body);
        }
        catch (...)
        {
            res.status = 400;
            res.set_content("{\"error\":\"invalid json\"}", "application/json");
            return;
        }

        bool is_on = false;
        if (!parseBulbStatus(input, is_on))
        {
            res.status = 400;
            res.set_content("{\"error\":\"expected status/mode as on|off, true|false, or 1|0\"}", "application/json");
            return;
        }

        manual_bulb_on.store(is_on, std::memory_order_relaxed);

        nlohmann::json out;
        out["status"] = is_on ? "on" : "off";
        res.status = 200;
        res.set_content(out.dump(), "application/json"); });

    server.Get("/bulb/force", [&](const httplib::Request &, httplib::Response &res)
               {
        nlohmann::json out;
        out["status"] = manual_bulb_on.load(std::memory_order_relaxed) ? "on" : "off";
        res.status = 200;
        res.set_content(out.dump(), "application/json"); });

    server.Get("/logs", [&](const httplib::Request &req, httplib::Response &res)
               {
        std::size_t limit = LogStore::kMaxStoredLogs;
        if (req.has_param("limit"))
        {
            try
            {
                limit = std::stoul(req.get_param_value("limit"));
                limit = std::max<std::size_t>(1, std::min<std::size_t>(limit, LogStore::kMaxStoredLogs));
            }
            catch (...)
            {
            }
        }
        auto rows = log_store.readRecent(limit);
        nlohmann::json out = rows;
        res.status = 200;
        res.set_content(out.dump(), "application/json"); });

    server.Get("/stats", [&](const httplib::Request &, httplib::Response &res)
               {
        auto stats = log_store.stats();
        const bool online = cloud_online.load(std::memory_order_relaxed);
        stats["status"] = online;
        res.status = 200;
        res.set_content(stats.dump(), "application/json"); });

    server.Get("/status", [&](const httplib::Request &, httplib::Response &res)
               {
    nlohmann::json status;
    status["status"] = "ok";
    status["mode"] = filtering_enabled.load(std::memory_order_relaxed) ? "on" : "off";
    res.status = 200;
    res.set_content(status.dump(), "application/json"); });

    const char *bind_host = "0.0.0.0";
    const int port = 3002;
    std::cout << "Proxy listening on " << bind_host << ":" << port << "\n";
    server.listen(bind_host, port);
    return 0;
}
