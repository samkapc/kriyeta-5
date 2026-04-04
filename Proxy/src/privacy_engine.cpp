#include "privacy_engine.h"

PrivacyEngine::PrivacyEngine(Policy policy) : policy_(std::move(policy))
{
    allowed_set_.insert(policy_.allowed_keys.begin(), policy_.allowed_keys.end());
    blocked_set_.insert(policy_.blocked_keys.begin(), policy_.blocked_keys.end());
}

PrivacyEngine::Policy PrivacyEngine::defaultPolicy()
{
    return Policy{
        {"deviceId", "command", "status"},
        {"location", "usage_pattern", "analytics", "timestamp"},
    };
}

PrivacyResult PrivacyEngine::process(const nlohmann::json &input) const
{
    PrivacyResult result;

    if (!input.is_object())
    {
        return result;
    }

    for (const auto &item : input.items())
    {
        const std::string &key = item.key();
        if (allowed_set_.count(key) > 0)
        {
            result.allowed_keys.push_back(key);
            result.cleaned_payload[key] = item.value();
        }
        else
        {
            result.removed_keys.push_back(key);
        }
    }

    return result;
}
