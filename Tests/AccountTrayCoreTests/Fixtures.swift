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

    // Claude GET /api/oauth/usage, Max 5x (shape captured 2026-09-25, values synthetic): the
    // Fable weekly quota exists only as a `weekly_scoped` entry in `limits[]` (#31).
    static let claudeUsageMax = #"""
    {"five_hour":{"utilization":42.0,"resets_at":"2026-09-25T17:00:00.027719+00:00","limit_dollars":null},
     "seven_day":{"utilization":75.0,"resets_at":"2026-09-27T20:00:00.027748+00:00","limit_dollars":null},
     "seven_day_opus":null,"seven_day_sonnet":null,"seven_day_omelette":null,"tangelo":null,
     "iguana_necktie":{"utilization":3.0,"resets_at":"2026-10-01T00:00:00+00:00","limit_dollars":50,
                       "used_dollars":1.5,"remaining_dollars":48.5,"locked_reason":null},
     "limits":[
      {"kind":"session","group":"session","percent":42,"severity":"normal",
       "resets_at":"2026-09-25T17:00:00.027719+00:00","scope":null,"is_active":false},
      {"kind":"weekly_all","group":"weekly","percent":75,"severity":"warning",
       "resets_at":"2026-09-27T20:00:00.027748+00:00","scope":null,"is_active":true},
      {"kind":"weekly_scoped","group":"weekly","percent":19,"severity":"normal",
       "resets_at":"2026-09-27T20:00:00.027990+00:00",
       "scope":{"model":{"id":null,"display_name":"Fable"},"surface":null},"is_active":false}],
     "extra_usage":{"is_enabled":false,"monthly_limit":0,"used_credits":0,"utilization":0,
                    "currency":"USD","disabled_reason":"out_of_credits"}}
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

    // Codex rate_limits in the current shape — NOT captured: synthesized from the upstream
    // `RateLimitSnapshot` / `RateLimitWindow` structs (openai/codex codex-rs/protocol), which
    // spell the reset instant `resets_at` and carry no `allowed` / `limit_reached`.
    static let codexRateLimitsCurrent = #"""
    {"limit_id":"codex","limit_name":null,
     "primary":{"used_percent":12.0,"window_minutes":300,"resets_at":1781437426},
     "secondary":{"used_percent":61.0,"window_minutes":10080,"resets_at":1781889292},
     "credits":null,"individual_limit":null,"spend_control_reached":null,
     "plan_type":"plus","rate_limit_reached_type":null}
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

    // Codex GET /wham/usage with banked usage-limit resets — NOT captured: the one live GET made
    // for #11 answered 401 token_expired (the token was deliberately not refreshed). Synthesized
    // from `RateLimitStatusPayload` (codex-backend-openapi-models) plus the reference client's
    // `rate_limit_reset_credits: { available_count }`. `credits` is the unrelated purchased
    // balance and must not be read as the reset count.
    static let codexUsageWithResetCredits = #"""
    {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,
     "primary_window":{"used_percent":42,"limit_window_seconds":18000,"reset_after_seconds":9000,"reset_at":1781437426},
     "secondary_window":{"used_percent":84,"limit_window_seconds":604800,"reset_after_seconds":469700,"reset_at":1781889292}},
     "credits":{"has_credits":false,"unlimited":false,"balance":"0"},
     "rate_limit_reset_credits":{"available_count":2},
     "spend_control":null,"additional_rate_limits":null,"rate_limit_reached_type":null}
    """#

    // Codex GET /wham/rate-limit-reset-credits — NOT captured, same reason as above. Shape per the
    // reference client: RFC 3339 `granted_at` / `expires_at` strings, `expires_at` nullable.
    static let codexResetCreditsDetails = #"""
    {"available_count":2,"credits":[
      {"id":"rc_1","reset_type":"usage_limit","status":"available","granted_at":"2026-09-03T10:00:00Z",
       "expires_at":"2026-10-03T10:00:00Z","title":"Usage limit reset","description":null},
      {"id":"rc_2","reset_type":"usage_limit","status":"consumed","granted_at":"2026-08-01T10:00:00Z",
       "expires_at":"2026-08-31T10:00:00Z","title":"Usage limit reset","description":null},
      {"id":"rc_3","reset_type":"usage_limit","status":"available","granted_at":"2026-09-10T10:00:00Z",
       "expires_at":"2026-10-10T10:00:00.123Z","title":null,"description":null},
      {"id":"rc_4","reset_type":"usage_limit","status":"available","granted_at":"2026-09-11T10:00:00Z",
       "expires_at":null,"title":null,"description":null}]}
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

    // Antigravity :retrieveUserQuotaSummary, values redacted/synthesized from the documented
    // four stable bucket ids. The parser also accepts the local server's `response` envelope.
    static let antigravityQuotaSummary = #"""
    {"groups":[
      {"displayName":"Gemini","buckets":[
        {"bucketId":"gemini-5h","remainingFraction":0.75,"resetTime":"2026-09-15T20:00:00Z"},
        {"bucketId":"gemini-weekly","remainingFraction":0.5,"resetTime":"2026-09-20T00:00:00Z"}]},
      {"displayName":"Claude + GPT","buckets":[
        {"bucketId":"3p-5h","remainingFraction":0.25,"resetTime":"2026-09-15T21:00:00Z"},
        {"bucketId":"3p-weekly","remainingFraction":1.0,"resetTime":"2026-09-21T00:00:00Z"}]}
    ]}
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

    // ── API-key providers ────────────────────────────────────────────────────
    // Every body below is transcribed from the provider's own published response shape.

    // Anthropic GET /v1/organizations/cost_report — `amount` is a decimal STRING in the
    // currency's LOWEST unit: the docs state "123.45" in "USD" represents $1.23.
    static let anthropicCostReport = #"""
    {"data":[
      {"starting_at":"2026-09-01T00:00:00Z","ending_at":"2026-09-02T00:00:00Z","results":[
        {"amount":"123.78912","context_window":"0-200k","cost_type":"tokens","currency":"USD",
         "description":"Claude Opus 5 Usage - Input Tokens","inference_geo":"global",
         "model":"claude-opus-5","service_tier":"standard","token_type":"uncached_input_tokens",
         "workspace_id":"wrkspc_01"},
        {"amount":"876.21088","context_window":"0-200k","cost_type":"tokens","currency":"USD",
         "description":"Claude Opus 5 Usage - Output Tokens","inference_geo":"global",
         "model":"claude-opus-5","service_tier":"standard","token_type":"output_tokens",
         "workspace_id":"wrkspc_01"}]},
      {"starting_at":"2026-09-02T00:00:00Z","ending_at":"2026-09-03T00:00:00Z","results":[
        {"amount":"1000.00","cost_type":"web_search","currency":"USD",
         "description":"Web Search","model":null,"service_tier":"standard","workspace_id":"wrkspc_01"}]}],
     "has_more":false,"next_page":null}
    """#

    // The same endpoint when the month does not fit one page: `has_more` + a cursor. The docs'
    // own example carries exactly this, so a first-page-only sum would silently under-report.
    static let anthropicCostReportPage1 = #"""
    {"data":[
      {"starting_at":"2026-09-01T00:00:00Z","ending_at":"2026-09-02T00:00:00Z","results":[
        {"amount":"123.78912","cost_type":"tokens","currency":"USD",
         "description":"Claude Opus 5 Usage - Input Tokens","model":"claude-opus-5"},
        {"amount":"876.21088","cost_type":"tokens","currency":"USD",
         "description":"Claude Opus 5 Usage - Output Tokens","model":"claude-opus-5"}]}],
     "has_more":true,"next_page":"page_MjAyNS0wNS0xNFQwMDowMDowMFo="}
    """#

    static let anthropicCostReportPage2 = #"""
    {"data":[
      {"starting_at":"2026-09-02T00:00:00Z","ending_at":"2026-09-03T00:00:00Z","results":[
        {"amount":"500.00","cost_type":"web_search","currency":"USD","description":"Web Search"}]}],
     "has_more":false,"next_page":null}
    """#

    // Anthropic GET /v1/models?limit=1
    static let anthropicModels = #"""
    {"data":[{"id":"claude-opus-5","created_at":"2026-07-24T00:00:00Z","display_name":"Claude Opus 5",
              "max_input_tokens":0,"max_tokens":0,"type":"model"}],
     "first_id":"claude-opus-5","has_more":true,"last_id":"claude-opus-5"}
    """#

    // Anthropic Admin-API refusal for a workspace-scoped key.
    static let anthropicAdminRefused = #"""
    {"type":"error","error":{"type":"permission_error","message":"This API key is scoped to a workspace"}}
    """#

    // The same endpoint paged: `has_more` with a cursor, then the last page.
    static let openaiCostsPage1 = #"""
    {"object":"page","data":[
      {"object":"bucket","start_time":1730419200,"end_time":1730505600,"results":[
        {"object":"organization.costs.result","amount":{"value":1.50,"currency":"usd"},
         "line_item":null,"project_id":null,"api_key_id":null}]}],
     "has_more":true,"next_page":"page_AAAAAGdGxdEiJdKOAAAAAGcqsYA="}
    """#

    static let openaiCostsPage2 = #"""
    {"object":"page","data":[
      {"object":"bucket","start_time":1730505600,"end_time":1730592000,"results":[
        {"object":"organization.costs.result","amount":{"value":2.25,"currency":"usd"},
         "line_item":null,"project_id":null,"api_key_id":null}]}],
     "has_more":false,"next_page":null}
    """#

    // OpenAI GET /v1/organization/costs — amount.value is in DOLLARS, currency lowercase.
    static let openaiCosts = #"""
    {"object":"page","data":[
      {"object":"bucket","start_time":1730419200,"end_time":1730505600,"results":[
        {"object":"organization.costs.result","amount":{"value":0.06,"currency":"usd"},
         "line_item":null,"project_id":null,"api_key_id":null,"quantity":null,"quantity_unit":null}]},
      {"object":"bucket","start_time":1730505600,"end_time":1730592000,"results":[
        {"object":"organization.costs.result","amount":{"value":12.34,"currency":"usd"},
         "line_item":null,"project_id":null,"api_key_id":null,"quantity":null,"quantity_unit":null}]}],
     "has_more":false,"next_page":null}
    """#

    // OpenAI GET /v1/organization/spend_limit — threshold_amount is an integer in CENTS.
    static let openaiSpendLimit = #"""
    {"object":"organization.spend_limit","threshold_amount":10000,"currency":"USD",
     "interval":"month","enforcement":{"status":"enforcing"}}
    """#

    static let openaiSpendLimitNotEnforcing = #"""
    {"object":"organization.spend_limit","threshold_amount":10000,"currency":"USD",
     "interval":"month","enforcement":{"status":"not_enforcing"}}
    """#

    static let openaiModels = #"""
    {"object":"list","data":[{"id":"gpt-5","object":"model","created":1730419200,"owned_by":"openai"}]}
    """#

    // OpenRouter GET /api/v1/key — an ordinary inference key with a monthly cap.
    static let openrouterKey = #"""
    {"data":{"label":"work key","limit":50,"limit_reset":"monthly","limit_remaining":30,
             "include_byok_in_limit":false,"usage":41.25,"usage_daily":1.5,"usage_weekly":7.25,
             "usage_monthly":12.5,"byok_usage":0,"byok_usage_daily":0,"byok_usage_weekly":0,
             "byok_usage_monthly":0,"is_free_tier":false,"is_management_key":false,
             "expires_at":null,"creator_user_id":"user_01"}}
    """#

    // OpenRouter GET /api/v1/key — an uncapped free-tier key that has spent nothing.
    static let openrouterKeyUncapped = #"""
    {"data":{"label":"scratch","limit":null,"limit_reset":null,"limit_remaining":null,
             "include_byok_in_limit":false,"usage":0,"usage_daily":0,"usage_weekly":0,
             "usage_monthly":0,"byok_usage":0,"is_free_tier":true,"is_management_key":false,
             "expires_at":null,"creator_user_id":"user_01"}}
    """#

    // OpenRouter GET /api/v1/key — a management (provisioning) key.
    static let openrouterManagementKey = #"""
    {"data":{"label":"provisioning","limit":null,"limit_reset":null,"limit_remaining":null,
             "include_byok_in_limit":false,"usage":0,"usage_daily":0,"usage_weekly":0,
             "usage_monthly":0,"byok_usage":0,"is_free_tier":false,"is_management_key":true,
             "expires_at":null,"creator_user_id":"user_01"}}
    """#

    // OpenRouter GET /api/v1/credits — management key only.
    static let openrouterCredits = #"""
    {"data":{"total_credits":100.5,"total_usage":41.25}}
    """#

    // OpenRouter refusing a management endpoint to an inference key.
    static let openrouterManagementRequired = #"""
    {"error":{"code":403,"message":"Only management keys can perform this operation"}}
    """#

    // Vercel AI Gateway GET /v1/credits — both values are USD STRINGS.
    static let vercelCredits = #"""
    {"balance":"95.50","total_used":"4.50"}
    """#
}
