import Foundation

enum Fixtures {
    // Claude GET /api/oauth/usage (captured 2026-06-14, values trimmed)
    static let claudeUsage = #"""
    {"five_hour":{"utilization":37.0,"resets_at":"2026-06-14T19:49:59.642023+00:00"},
     "seven_day":{"utilization":12.5,"resets_at":"2026-06-20T00:00:00+00:00"},
     "seven_day_sonnet":{"utilization":4.0,"resets_at":"2026-06-20T00:00:00+00:00"},
     "seven_day_opus":null,"seven_day_cowork":null,"tangelo":null,
     "extra_usage":{"is_enabled":false,"monthly_limit":null,"used_credits":null,
                    "utilization":null,"currency":null,"disabled_reason":"org_level_disabled"}}
    """#

    // Claude GET /api/oauth/profile (captured shape, ids anonymized)
    static let claudeProfile = #"""
    {"account":{"uuid":"acc-uuid","full_name":"A","display_name":"A","email":"artm.ua@gmail.com",
                "has_claude_max":true,"has_claude_pro":false,"created_at":"2026-02-01T00:00:00Z"},
     "organization":{"uuid":"org-uuid","name":"Personal","organization_type":"personal",
                     "billing_type":"stripe","rate_limit_tier":"default_claude_max_5x",
                     "has_extra_usage_enabled":false,"subscription_status":"active",
                     "subscription_created_at":"2026-02-27T15:37:01+00:00"},
     "application":{"uuid":"app","name":"Claude Code","slug":"claude-code"},"enabled_plugins":[]}
    """#

    // Codex rate_limits fragment (captured verbatim from ~/.codex/logs_2.sqlite)
    static let codexRateLimits = #"""
    {"allowed":true,"limit_reached":false,
     "primary":{"used_percent":18,"window_minutes":300,"reset_after_seconds":17833,"reset_at":1781437426},
     "secondary":{"used_percent":77,"window_minutes":10080,"reset_after_seconds":469700,"reset_at":1781889292}}
    """#

    // A log body wrapping the rate_limits object (as stored in feedback_log_body)
    static let codexLogBody = #"""
    {"event":"token_count","other":"x","rate_limits":\#(codexRateLimits),"code_review_rate_limits":null,"credits":null}
    """#

    // Codex GET /wham/usage (live fallback; shape per codex-backend-openapi-models —
    // snake_case, rate_limit.{primary,secondary}_window, distinct from codexRateLimits above)
    static let codexUsageResponse = #"""
    {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,
     "primary_window":{"used_percent":42,"limit_window_seconds":18000,"reset_after_seconds":9000,"reset_at":1781437426},
     "secondary_window":{"used_percent":84,"limit_window_seconds":604800,"reset_after_seconds":469700,"reset_at":1781889292}}}
    """#

    // Gemini :loadCodeAssist (tier)
    static let geminiLoad = #"""
    {"currentTier":{"id":"free-tier","name":"Free"},"cloudaicompanionProject":"gen-lang-client-123"}
    """#

    // Gemini :retrieveUserQuota (buckets; one omits remainingAmount at 100%)
    static let geminiQuota = #"""
    {"buckets":[
      {"remainingFraction":0.62,"resetTime":"2026-06-14T20:00:00Z","tokenType":"REQUESTS","modelId":"gemini-3.1-pro-preview"},
      {"remainingFraction":1.0,"resetTime":"2026-06-14T20:00:00Z","tokenType":"REQUESTS","modelId":"gemini-3.1-flash"}]}
    """#

    // serviceusage.googleapis.com consumerQuotaMetrics (one page; effectiveLimit is a STRING,
    // Google's int64-as-string JSON convention). A zero-limit bucket must be dropped.
    static let geminiServiceUsage = #"""
    {"metrics":[
      {"metric":"generativelanguage.googleapis.com/generate_content_requests",
       "consumerQuotaLimits":[
         {"unit":"1/min/{project}","quotaBuckets":[
           {"effectiveLimit":"1000","dimensions":{"model":"gemini-1.5-pro"}}]},
         {"unit":"1/d/{project}","quotaBuckets":[
           {"effectiveLimit":"50000","dimensions":{"model":"gemini-1.5-pro"}}]}]},
      {"metric":"generativelanguage.googleapis.com/generate_content_input_token_count",
       "consumerQuotaLimits":[
         {"unit":"1/min/{project}","quotaBuckets":[
           {"effectiveLimit":"4000000","dimensions":{"model":"gemini-1.5-pro"}}]}]},
      {"metric":"generativelanguage.googleapis.com/disabled_requests",
       "consumerQuotaLimits":[
         {"unit":"1/min/{project}","quotaBuckets":[
           {"effectiveLimit":"0","dimensions":{"model":"gemini-1.5-flash"}}]}]}]}
    """#

    // DeepSeek GET /user/balance (amounts are STRINGS)
    static let deepseekBalance = #"""
    {"is_available":true,"balance_infos":[
      {"currency":"USD","total_balance":"110.00","granted_balance":"10.00","topped_up_balance":"100.00"}]}
    """#
}
