# Privacy

Kota does not collect telemetry or run a background service. It refreshes when the panel is opened and the cached check is stale, or when you click Refresh. Quota reads run the installed providers' command-line tools with their existing sign-in. Those tools may make their own network requests according to their own practices.

Kota reads token-counter fields, timestamps and model IDs from supported local logs. It does not upload diagnostics or store raw log lines. It does not request or store browser cookies, API keys, passwords, or OAuth tokens. The local cache and optional Claude snapshot are stored in `~/Library/Application Support/Kota`. To remove them, quit Kota and delete that folder. Remove the optional status-line command from Claude Code if you enabled it.
