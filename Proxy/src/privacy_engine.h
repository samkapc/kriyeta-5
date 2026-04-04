#pragma once

#include <string>
#include <vector>
#include <unordered_set>
#include <nlohmann/json.hpp>

struct PrivacyResult
{
    nlohmann::json cleaned_payload;
    std::vector<std::string> allowed_keys;
    std::vector<std::string> removed_keys;
};

class PrivacyEngine
{
public:
    struct Policy
    {
        std::vector<std::string> allowed_keys;
        std::vector<std::string> blocked_keys;
    };

    PrivacyEngine(Policy policy = defaultPolicy());
    PrivacyResult process(const nlohmann::json &input) const;
    static Policy defaultPolicy();

private:
    Policy policy_;
    std::unordered_set<std::string> allowed_set_;
    std::unordered_set<std::string> blocked_set_;
};
