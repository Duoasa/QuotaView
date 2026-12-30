<p align="center"><img src="docs/media/readme/0.9.1/app-icon.png" alt="QuotaView" width="96"></p>

<h1 align="center">QuotaView</h1>

<p align="center"><strong>A Dynamic Island for AI coding agents on Mac</strong><br>Track tasks and remaining quotas for Codex, Claude Code, Antigravity, and other agents at the top of your screen. Review requests in place and jump back to the right conversation. Built by Duoasa for macOS 14+. Available actions depend on the client and edition.</p>

<p align="center"><a href="https://quotaview.app/"><strong>QuotaView Official Website</strong></a> · <a href="#highlights">Open-source features</a> · <strong><a href="https://quotaview.app/?utm_source=github&amp;utm_medium=readme&amp;utm_campaign=macos&amp;utm_content=en_official#tour">Watch the Mac demo ↗</a></strong> · <a href="#supported-agents">Agents</a> · <a href="#installation">Install</a> · <a href="#windows">Windows</a></p>

<p align="center"><strong>English</strong> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center"><img src="https://img.shields.io/badge/macOS-14%2B-111111" alt="macOS 14+"> <a href="https://github.com/Duoasa/QuotaView/actions/workflows/ci.yml"><img src="https://github.com/Duoasa/QuotaView/actions/workflows/ci.yml/badge.svg" alt="CI"></a> <a href="LICENSE"><img src="https://img.shields.io/badge/Open_Source-GPL--3.0--only-blue.svg" alt="Open source · GPL-3.0-only"></a></p>

<p align="center"><a href="https://trendshift.io/repositories/336817#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/336817/daily?language=Swift" width="250" height="55" alt="QuotaView ranked #5 on Trendshift’s daily Swift chart"></a></p>

<p align="center">
  <a href="docs/media/readme/1.0/en/form-notch-en.png"><img src="docs/media/readme/1.0/en/form-notch-en.png" width="48%" alt="Tasks from multiple agents in QuotaView 1.0 Official Edition"></a>
  <a href="docs/media/readme/1.0/en/usage-overview-en.png"><img src="docs/media/readme/1.0/en/usage-overview-en.png" width="48%" alt="Usage across agents in QuotaView 1.0 Pro"></a>
  <br><sub><a href="https://quotaview.app/?utm_source=github&amp;utm_medium=readme&amp;utm_campaign=macos&amp;utm_content=en_preview">Official Mac app · 1.0 screenshots</a> · Task list and Pro usage overview · <a href="#in-action">More screenshots</a></sub>
</p>

<p align="center"><strong><a href="https://quotaview.app/download/macos">Download the open-source app</a></strong> <a href="https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.7">0.9.9 Build 7</a> · <strong><a href="https://quotaview.app/download/macos/official">Download the official Mac app</a></strong> <a href="https://github.com/Duoasa/QuotaView/releases/tag/macos-official-v1.0.5-build.9">1.0.5 Build 9</a> · <a href="#editions">Compare editions ↓</a></p>

<a name="editions"></a>
<h2>Compare Mac editions</h2>

This repository contains the open-source Mac app. It stays free and receives bug fixes. The official Mac app is closed source and has its own update channel. Its 48-hour Pro trial starts on first launch, with no credit card required. Afterward, keep using Free Mode or buy Pro once.

> 🎄 **[Holiday offer · Free Pro for everyone](https://quotaview.app/holiday/)**
>
> From **Dec 23, 2026 at 08:00 to Jan 2, 2027 at 00:00 PST**, open the official Mac app while online to unlock all Pro features, even if your trial has ended. No card required. No automatic charges.
>
> During the event, you automatically get **30% off licenses and update renewals** at checkout. A perpetual license costs **$13.9** for 1 Mac, **$20.9** for 2, or **$27.9** for 3. One more year of updates costs **$6.9**. Prices are in USD before tax.

| Features & licensing | Open Source 0.9.9 Build 7 | Official 1.0.5 Pro | Official 1.0.5 Free Mode |
| --- | :---: | :---: | :---: |
| Price | Free | One-time | Free |
| Top-level task card limit | 4 | Full list · 3–6 at a time | 2 |
| Agent integrations | 17 | 18 | 18 |
| WorkBuddy | International only | China and international | China and international |
| Task details | ✓ | ✓ | ✓ |
| Per-agent usage, costs and heatmaps | ✓ | ✓ | ✓ |
| Cache hit rate on task cards | ✗ | ✓ | ✓ |
| Alert sounds for tasks and resets | ✗ | ✓ | ✓ |
| Customizable keyboard shortcuts | ✗ | ✓ | ✓ |
| Cross-agent usage overview | ✗ | ✓ | ✗ |
| In-island approvals and replies | ✓ | ✓ | ✗ |
| Jump to the original conversation | ✓ | ✓ | ✗ |
| Reset Radar | ✗ | Ongoing | One event per Mac |
| View Codex reset credits | ✓ | ✓ | ✓ |
| Use reset credits in the app | ✓ | ✓ | ✗ |
| Task effects | Legacy 3 | All 3 + future effects | Quantum Noise |
| Desktop widgets | Codex only | Three sizes · Arrange multiple agents | ✗ |
| New features and agents | ✗ | ✓ | Varies by feature |
| Bug fixes | ✓ | ✓ | ✓ |
| Public source code | ✓ | ✗ | ✗ |
| In-app update channel | Open Source | Official | Official |
| macOS | [Download](https://quotaview.app/download/macos) | [Buy Pro](https://quotaview.app/pricing?utm_source=github&utm_medium=readme&utm_campaign=macos&utm_content=en_plans) | [Download](https://quotaview.app/download/macos/official) |

A perpetual license for one Mac normally costs US$19.90 and includes 365 days of in-app updates. Renewing updates is optional. See [current prices for all three tiers](https://quotaview.app/pricing). Support for approvals, conversation shortcuts, quotas and credits varies by client.

**What’s new in QuotaView for Mac 1.0.5 Build 9 (official)**

- **WorkBuddy (China) and WorkBuddy AI (international)** have separate switches. Follow the same conversation across model changes, preview replies and see tool activity. Handle approvals and questions in the original conversation.
- **Task cards and usage history show WorkBuddy credits.** Cross-agent totals still use tokens. Tracking tasks and local usage requires no extra sign-in.
- **Automatic balance updates are optional.** In Settings → Agent integration, select the edition and sign in with the same personal account you use in the desktop app. QuotaView then refreshes your balance in the background. Accessibility is a fallback for reading the balance.
- **Reset Radar** displays scheduled resets in your Mac’s time zone and distinguishes Gemini’s five-hour and weekly limits.
- **The Island** opens when you hover over the center or either side of the MacBook notch. Usage chart segments keep their positions when you change the date range.

**Reset Radar and cache hit rates**

- [Reset Radar](https://quotaview.app/reset-radar/) tracks Codex, Claude Code, and Gemini in Antigravity. Even after the Pro trial, each Mac can track one quota reset or Codex reset credit in Free Mode, from announcement to confirmation. There's no time limit, and Radar never spends a credit for you.
- Task cards show the **cache hit rate** when the agent reports cache usage. You can hide it in Settings. Cost estimates no longer count cache hits a second time as regular input.

[Compare editions online](https://quotaview.app/compare/) · [Official integration guide](https://quotaview.app/guide/) · [Desktop widgets](https://quotaview.app/#widgets) · [Build from source](#build)

<p><sub>QuotaView is a Mac app by Duoasa. It is unrelated to the Google Cloud Service Usage API enum of the same name.</sub></p>

<a name="highlights"></a>
<h2>Open-source highlights</h2>

<p>These features apply to macOS 0.9.9 Build 7. See <a href="#windows">Windows</a> for its features and download.</p>

<table class="highlights">
<tr>
<td width="50%" valign="top">
<p><strong>👀 Every agent, at a glance</strong></p>
<ul>
<li>Follow multiple local sessions through thinking, working, waiting, completed, and failed states.</li>
<li>Each card shows the available task title, model, token count, elapsed time, and active tool.</li>
<li>Open a card to read the result and follow subtasks when the agent reports them.</li>
<li>Archive tasks, hover to expand, or pin the Island open to keep current work in view.</li>
</ul>
</td>
<td width="50%" valign="top">
<p><strong>✋ Approvals and answers in place</strong></p>
<ul>
<li>Review commands, working directories, reasons, and permission scopes before deciding.</li>
<li>Approve or deny requests from supported clients right in the Island.</li>
<li>Answer supported Codex questions and Claude Code single-choice questions in place.</li>
<li>Unsupported requests and forms return to the original client for confirmation.</li>
</ul>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<p><strong>📊 Quota, tokens, and cost</strong></p>
<ul>
<li>Check each agent’s remaining quota and reset times, including five-hour and weekly limits when available.</li>
<li>Explore 30 days of token usage and estimated costs per agent, along with activity heatmaps.</li>
<li>Check your Codex plan and credits. Enable Claude quota tracking when you need it.</li>
<li>Check your first quota source in the floating capsule or add a small or medium Codex widget to your desktop.</li>
</ul>
</td>
<td width="50%" valign="top">
<p><strong>🎟️ Reset credits before they expire</strong></p>
<ul>
<li>See available Codex reset credits and a time-ordered list of those expiring within a week.</li>
<li>Hover over an expiration time to see the full date and time zone.</li>
<li>Protect credits with a usage switch, confirm each reset, and retry interrupted operations safely.</li>
<li>Copy /limit-reset for Claude Code and run it in the original client.</li>
</ul>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<p><strong>🎨 Make it fit your desktop</strong></p>
<ul>
<li>Choose liquid glass or classic solid color, with live previews of state smoke, quantum noise, and liquid waves.</li>
<li>Adjust expanded width, capsule visibility, privacy, and auto-expand. Completed cards use a neutral background.</li>
<li>Follow the active window or pointer across displays, or keep the Island on a selected screen.</li>
<li>Use Simplified Chinese, Traditional Chinese, English, Japanese, Korean, or Spanish.</li>
</ul>
</td>
<td width="50%" valign="top">
<p><strong>⚡ Local processing, work on demand</strong></p>
<ul>
<li>Turn each agent integration on or off and check its connection status.</li>
<li>Read task status on your Mac via local APIs, session records, hooks, or plugins.</li>
<li>Reduce repeated reads, parse Claude transcripts in the background, and load effect renderers on demand.</li>
<li>Turn off unused integrations and decide when to download and install updates.</li>
</ul>
</td>
</tr>
</table>

<p><sub>Native liquid glass requires macOS 26+. macOS 14–15 uses translucent material. Quota and metadata depend on the source. Missing data stays unknown. Costs are estimates.</sub></p>

<a name="supported-agents"></a>
<h2>Supported agents</h2>

<p>Choose from 17 integrations in Settings → Agent integration in the open-source app. Devin Desktop and Devin CLI have separate switches. The entry labeled WorkBuddy connects to WorkBuddy AI, the international edition.</p>

<table class="agents">
<tr>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/CodexProviderIcon256.png" alt="" width="38"><br><strong>Codex</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/ClaudeApplicationIcon.imageset/ClaudeApplicationIcon.png" alt="" width="38"><br><strong>Claude Code</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/AntigravityApplicationIcon.imageset/Antigravity.png" alt="" width="38"><br><strong>Antigravity</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/dsh.svg" alt="" width="38"><br><strong>DeepSeek Harness</strong></td>
</tr>
<tr>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/kimi.svg" alt="" width="38"><br><strong>Kimi Code CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/GrokBuildProviderIcon.imageset/GrokBuild.png" alt="" width="38"><br><strong>Grok Build</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/GeminiCLIProviderMark.imageset/GeminiCLIProviderMark.svg" alt="" width="38"><br><strong>Gemini CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/opencode.svg" alt="" width="38"><br><strong>OpenCode</strong></td>
</tr>
<tr>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/copilot.svg" alt="" width="38"><br><strong>GitHub Copilot CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/devin.svg" alt="" width="38"><br><strong>Devin Desktop / CLI</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/OrcaApplicationIcon.imageset/Orca.png" alt="" width="38"><br><strong>Orca</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/T3CodeApplicationIcon.imageset/T3Code.png" alt="" width="38"><br><strong>T3 Code</strong></td>
</tr>
<tr>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/WorkBuddyProviderMark.imageset/WorkBuddyProviderMark.svg" alt="" width="38"><br><strong>WorkBuddy AI</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/ZCodeProviderMark.imageset/ZCode.png" alt="" width="38"><br><strong>ZCode</strong></td>
<td align="center" width="25%" valign="top"><img src="docs/media/readme/agents/pi.svg" alt="" width="38"><br><strong>Pi</strong></td>
<td align="center" width="25%" valign="top"><img src="Sources/QuotaView/Resources/ProviderIcons.xcassets/QoderProviderIcon.imageset/Qoder.png" alt="" width="38"><br><strong>Qoder</strong></td>
</tr>
</table>

<p>Task details, approvals, and usage depend on the client version and permissions. Open the original window or terminal from task details when QuotaView can identify the session. Some DeepSeek Harness and Antigravity actions require Accessibility permission.</p>
<p>Grok Build works with existing Cursor settings. When Orca or T3 Code uses Codex, QuotaView combines cards only if they refer to the same turn.</p>

<details>
<summary><strong>Compare open-source integrations</strong></summary>

<table>
<thead><tr><th>Agent</th><th>Task status</th><th>Approvals and replies</th><th>Models and usage</th></tr></thead>
<tbody>
<tr><td>Codex</td><td>Tasks, tools, and subtasks</td><td>Approvals and questions in the Island</td><td>Quota, credits, token history, and estimated costs</td></tr>
<tr><td>Claude Code</td><td>Tasks, tools, plans, and results</td><td>Approvals and single-choice replies in the Island</td><td>Optional quota lookup, local tokens, and estimated costs</td></tr>
<tr><td>Antigravity</td><td>Steps, tools, and subtasks</td><td>Supported requests in the Island</td><td>Live quota and local token history</td></tr>
<tr><td>DeepSeek Harness</td><td>Plugin events, child sessions, and results</td><td>Supported requests in the Island</td><td>DeepSeek balance and local token history</td></tr>
<tr><td>Kimi Code CLI</td><td>Tasks and tool status from hooks</td><td>Confirm in Kimi</td><td>Quota and local token history</td></tr>
<tr><td>Grok Build</td><td>Local tasks and tool status</td><td>Use the original client</td><td>Quota for compatible accounts</td></tr>
<tr><td>Gemini CLI</td><td>Tasks and tool status from hooks</td><td>Confirm in Gemini CLI</td><td>Quota and local token history</td></tr>
<tr><td>OpenCode</td><td>Tasks, tools, and child sessions via the 1.x plugin</td><td>Supported requests in the Island</td><td>OpenCode Go quota and local token history</td></tr>
<tr><td>GitHub Copilot CLI</td><td>Tasks and tool status from hooks</td><td>Confirm in Copilot CLI</td><td>Quota and local token history</td></tr>
<tr><td>Devin Desktop</td><td>Local Devin sessions</td><td>Supported commands in the Island</td><td>Organization quota shared with the CLI and local usage records</td></tr>
<tr><td>Devin CLI</td><td>Local CLI tasks</td><td>Supported commands in the Island</td><td>Organization quota shared with Desktop</td></tr>
<tr><td>Orca</td><td>Workspace conversations and terminal tasks</td><td>Use the original client</td><td>Usage belongs to the agent running the task</td></tr>
<tr><td>T3 Code</td><td>Local sessions and pending requests</td><td>Use the original client</td><td>Model and local token history</td></tr>
<tr><td>WorkBuddy AI (international)</td><td>Sessions, running tasks, and pending requests</td><td>Use WorkBuddy AI</td><td>Model and local token history</td></tr>
<tr><td>ZCode</td><td>Tasks, tools, and interruptions</td><td>Confirm in ZCode</td><td>Model and local token history</td></tr>
<tr><td>Pi</td><td>Tasks, tools, and context compaction</td><td>Use Pi</td><td>Model and local token history</td></tr>
<tr><td>Qoder</td><td>Tasks, tools, and subtasks</td><td>Confirm in Qoder</td><td>Model and token counts from the client</td></tr>
</tbody>
</table>
<p><a href="docs/specs/agent-integrations.md">Integration details and compatibility</a></p>
</details>

<a name="in-action"></a>
<h2>Official Mac app in action</h2>

<p>These screenshots show the <strong>1.0 release</strong>. In the official app, in-place approvals, conversation shortcuts, and using Codex reset credits require a Pro trial or license. The open-source edition keeps its existing support for these actions.</p>

<table>
<tr>
<td width="33%" valign="top"><a href="docs/media/readme/1.0/en/flow-approval-en.png"><img src="docs/media/readme/1.0/en/flow-approval-en.png" alt="Review a request in QuotaView 1.0 Pro"></a><br><strong>Review a request</strong><br>Check the command and working directory before you approve it.</td>
<td width="33%" valign="top"><a href="docs/media/readme/1.0/en/flow-jump-en.png"><img src="docs/media/readme/1.0/en/flow-jump-en.png" alt="Return to a conversation from QuotaView 1.0 Pro"></a><br><strong>Return to a conversation</strong><br>Read the result and jump back to the exact session.</td>
<td width="33%" valign="top"><a href="docs/media/readme/1.0/en/usage-codex-en.png"><img src="docs/media/readme/1.0/en/usage-codex-en.png" alt="Codex usage and reset credits in QuotaView 1.0"></a><br><strong>Check Codex usage</strong><br>See the next reset, token counts, and estimated costs.</td>
</tr>
</table>

<p align="center"><strong><a href="https://quotaview.app/?utm_source=github&amp;utm_medium=readme&amp;utm_campaign=macos&amp;utm_content=en_gallery">Explore the official Mac app ↗</a></strong></p>

<a name="installation"></a>
<h2>Installation and updates</h2>

<p>Both editions support Apple silicon and Intel Macs running macOS 14 or later. The direct downloads above always point to the latest releases. Homebrew may list an earlier version. See the <a href="VERSION_HISTORY.md#当前最新版本">version history</a> or the <a href="https://quotaview.app/guide/">installation and compatibility guide</a>.</p>

<p><strong>Install via Homebrew</strong> (<a href="https://github.com/Duoasa/homebrew-tap"><code>Duoasa/homebrew-tap</code></a>):</p>

```bash
# Official Mac edition (48-hour Pro trial + Free Mode)
brew install --cask duoasa/tap/quotaview

# Open-source edition (GPL-3.0-only)
brew install --cask duoasa/tap/quotaview-oss
```

<ol>
<li>Download the <a href="https://quotaview.app/download/macos">stable open-source edition</a>, unzip it, and open <code>QuotaView.app</code>. For the <a href="https://quotaview.app/download/macos/official">official edition</a>, unzip the download, open the DMG, and drag the app to Applications.</li>
<li>Open Settings → Agent integration and enable the agents installed on your Mac. QuotaView can discover local Codex tasks automatically.</li>
<li>After installing hooks or plugins, start a new session or restart the client when prompted.</li>
<li>To add a widget, right-click the desktop, choose Edit Widgets, and search for QuotaView. During the Pro trial or after purchase, choose and arrange agents for each size in Settings → Widgets to see quotas and your DeepSeek balance.</li>
</ol>

<p>The editions update separately. You can turn off automatic update checks in Settings. To switch from the open-source app to the official app, download and install it manually.</p>

<details>
<summary><strong>What’s new in Open Source 0.9.9 Build 7</strong></summary>
<ul>
<li>Open the original conversation from the Island again in recent versions of Antigravity.</li>
<li>When macOS Keyboard Navigation is on, the blue focus ring around the quota button now disappears when the Island collapses.</li>
<li>Claude Code daily cost estimates now use separate rates for cache reads and writes. <a href="https://github.com/Duoasa/QuotaView/pull/191">PR #191 · @code2rich</a></li>
</ul>
<p><a href="https://github.com/Duoasa/QuotaView/releases">All releases</a> · <a href="VERSION_HISTORY.md">Version history</a></p>
</details>

<a name="windows"></a>
<h2>Windows · Separate edition</h2>

<p>The current Windows release is <strong>0.8.3-win.13</strong>, with its own release and update channel. The edition comparison and agent list above apply to macOS.</p>

<ul>
<li>Includes a solid-color Island, task status, approvals and answers for compatible clients, usage statistics, AI orb, and quantum noise.</li>
<li>Features are adapted to Windows. Native macOS liquid glass and desktop widgets are not included. See the Windows documentation for its agent scope.</li>
<li>Requires Windows x64 and WebView2 Evergreen Runtime. Extract the whole archive and run <code>QuotaView.Native.exe</code>. Keep the full application folder.</li>
</ul>

<p><a href="https://github.com/Duoasa/QuotaView/releases/download/v0.8.3-win.13/QuotaView-Windows-0.8.3-win.13-x64.zip"><strong>Download for Windows</strong></a> · <a href="https://github.com/Duoasa/QuotaView/releases/tag/v0.8.3-win.13">Windows release notes</a> · <a href="Windows/README.md">Installation and connections</a></p>


<a name="privacy"></a>
<h2>Privacy and local processing</h2>

<p>QuotaView processes tasks on your Mac. Conversations, approval details, and agent credentials stay on your Mac. QuotaView backs up client configurations and manages only its own entries. Quota queries and resets go directly to the relevant provider. The official app uses online services for purchases, license activation, and email recovery. When enabled, Reset Radar fetches public announcements and checks your quota locally to confirm a reset. <a href="https://quotaview.app/privacy">Privacy policy</a></p>

<p>Codex resets retain only a local operation record for safe retries. Please omit credentials and raw session logs from bug reports.</p>


<a name="build"></a>
<h2>Build the open-source edition</h2>

<pre><code>git clone https://github.com/Duoasa/QuotaView.git
cd QuotaView
swift test
swift run QuotaView</code></pre>

<p>Requires Swift 6 or a compatible Xcode toolchain. DSH plugin tests also require Node.js. For the complete app and widgets, open <code>QuotaView.xcodeproj</code>, select the <strong>QuotaView</strong> scheme and <strong>My Mac</strong>, then run.</p>

<p><a href="docs/workflow/RELEASE.md">Release workflow</a> · <a href="Windows/README.md">Windows build instructions</a></p>


<a name="feedback"></a>
<h2>Project and feedback</h2>

<p><a href="https://github.com/Duoasa/QuotaView/issues/new/choose">Report an issue</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="docs/specs/README.md">Design and behavior specs</a></p>

<p>QQ feedback group <strong>1108649282</strong></p>

<p align="center"><img src="docs/media/readme/shared/feedback-qr.jpg" alt="QuotaView QQ feedback group QR code" width="240"></p>

<h2>License</h2>

<p>Copyright © 2026 Duoasa. The open-source edition in this repository is licensed under the <a href="LICENSE">GNU General Public License, version 3 only (GPL-3.0-only)</a>. Components and assets with separate license or attribution notices retain their own terms.</p>

<p>Previously published MIT versions, including <a href="https://github.com/Duoasa/QuotaView/blob/v0.9.9-build.1/LICENSE">macOS 0.9.9 Build 1</a>, retain their <a href="LICENSES/MIT.txt">original MIT license</a>.</p>

<hr>

<p align="center"><a href="https://quotaview.app/reset-radar/">Live Reset Radar</a> · <a href="https://quotaview.app/holiday/">🎄 Holiday Free Pro</a> · <a href="https://quotaview.app/prompt-cache-calculator/">Prompt Cache Cost Calculator</a> · <a href="https://quotaview.app/ai-coding-plan-calculator/">Plan vs API Calculator</a> · <a href="https://quotaview.app/ai-coding-limits/">AI Coding Limits &amp; Reset Calculator</a> · <a href="https://quotaview.app/claude-code-usage-limit/">Claude Code 5h &amp; weekly limits</a> · <a href="https://quotaview.app/codex-rate-limit/">Codex reset credits</a> · <a href="https://quotaview.app/codexbar-alternative/">QuotaView vs CodexBar</a> · <a href="https://quotaview.app/notchnook-alternative/">vs NotchNook</a> · <a href="https://quotaview.app/vibe-island-alternative/">vs Vibe Island</a> · <a href="https://quotaview.app/ccusage-alternative/">vs ccusage</a> · <a href="https://quotaview.app/ai-agent-desktop-widgets/">Mac desktop widgets</a> · <a href="https://quotaview.app/changelog/">Changelog</a></p>
