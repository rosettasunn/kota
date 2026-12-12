# Kota

A native macOS menu bar for AI quotas and local token usage. Connected providers stay in view; today's and this month's tokens expand into provider and model totals.

[中文说明](docs/README.zh-CN.md) · [中文界面预览](docs/kota-preview.zh-CN.png)

![Kota menu showing demo quotas and local token totals](docs/kota-preview.png)

## What it reads

| Source | Quota | Tokens |
| --- | --- | --- |
| Codex | Available 5-hour and weekly windows from signed-in Codex CLI | Local session events, grouped by recorded model ID |
| Claude Code | Optional official status-line snapshot | Local assistant logs when available |
| Antigravity | The Gemini Models pool from the signed-in agy CLI | Not collected |
| OpenCode Go | Optional: shared 5-hour, weekly, and billing-month quota | Not collected |
| DeepSeek API | Optional: account balance, with granted and topped-up amounts | Not collected |
| Gemini web and mobile | Not collected | Not collected |

Quota bars represent **remaining subscription usage**, not tokens or billing. Token totals cover **only locally recorded usage**, with today and calendar month based on the computer's local date and time. A dash or “未采集” means no data, not zero. The README screenshots were rendered with synthetic data by a separate developer build.

## Build

Requirements: Apple silicon, macOS 26+, Xcode 26+ with the macOS SDK. No third-party runtime or package dependencies.

```sh
git clone https://github.com/rosettasunn/kota.git
cd kota
./build.sh
open build/Kota.app
```

The script builds an ad hoc signed local app and runs quota and token tests. This is not a Developer ID-signed or notarized binary. Build from source on your own Mac; do not disable Gatekeeper. Select the two-bar icon in the menu bar to open Kota. Use the “中文 / EN” control at the bottom of the panel to change the interface language; the setting is remembered.

For optional Claude quota setup, follow [the Claude Code guide](docs/README.zh-CN.md#claude-code-额度可选配置). Kota does not edit other tools' settings. It has no telemetry or background polling; the configured Codex and agy CLIs may contact their own services on refresh. Kota reads local token metadata, stores only derived counts and quota snapshots, and never sends prompts, reads browser cookies, or retains transcript text. See [Privacy](docs/PRIVACY.md).

The code does not assume that Antigravity and Gemini web limits are interchangeable. Kota is independent and is not affiliated with any provider. Provider marks identify the corresponding data sources; they do not imply sponsorship or endorsement.

## Add an account

In the panel, open **Add account** and choose an available provider. Codex and Antigravity use their local sign-in; Claude Code connects through its status-line snapshot. Connect OpenCode Go and DeepSeek with their own API keys. Kota tests the key with the provider’s official read-only endpoint and saves it locally in macOS Keychain. You can disconnect or change the key from the account’s menu. OpenCode Go’s billing-month meter and DeepSeek’s balance breakdown are in each row’s details. This does not send model prompts or infer token use from money. See [OpenCode Go usage](https://opencode.ai/docs/console/go/#usage) and [DeepSeek balance](https://api-docs.deepseek.com/api/get-user-balance/).

## Development

`App.swift` handles the menu and views; `Core.swift` handles quota adapters and cache; `TokenUsage.swift` normalizes local events. `TokenTests.swift` exercises model changes, duplicate events, month boundaries, and unavailable data. To refresh the README screenshots, run \`./scripts/render-screenshots.sh\`. This creates a separate local screenshot binary; the regular build does not bundle sample data. Submit a small change with a synthetic regression test; never attach raw session logs or credentials to an issue.

## License

Kota’s original code and artwork are [MIT-licensed](LICENSE). The third-party provider marks are not covered by that license; see [brand asset notices](docs/BRAND-ASSETS.md).
