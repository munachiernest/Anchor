# Anchor

Anchor is a native macOS focus timer that pauses selected AI apps and CLI tools and filters AI network traffic for a timed session (1 minute to 24 hours).

## Minimal setup

**Requirements**

- macOS 14+ with Swift 5.10+ (`xcode-select --install`)
- [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli) signed in (`az login`) for **Automatic filtering** and **Negotiate** (not required for **Offline** mode)

**Build and run**

```sh
git clone https://github.com/munachiernest/Anchor.git
cd Anchor
./Scripts/build.sh
open build/Anchor.app
```

Choose a duration and click **Start**. macOS will ask for administrator approval to apply the session. T3 Code, Codex, Claude, and other common AI tools are selected by default.

**Optional: use your own Microsoft Foundry deployment**

By default, Automatic filtering and Negotiate use the `decision-1` deployment on `terox-wcus-foundry` via your Azure CLI sign-in. To point to another deployment, set:

- `AZURE_DECISION_ENDPOINT` — HTTPS `*.services.ai.azure.com` Decision endpoint URL
- `AZURE_DECISION_DEPLOYMENT` — deployment name (default: `decision-1`)
- `AZURE_DECISION_KEY` — API key (optional; otherwise uses `az account get-access-token`)

## Choose a session

- **Focus** pauses selected AI tools and filters AI domains. You can also toggle **Social media** to stack social blocks on top.
- **Social** runs a deterministic social media detox (X/Twitter, Instagram, TikTok, Reddit, Threads, Facebook, Bluesky, YouTube, LinkedIn, Twitch) without pausing your AI/dev tools or requiring Azure CLI.
- **Code review** keeps one chosen app and its interface available for reading diffs or testing a build; independently selected AI commands still pause. It doesn’t put files into read-only mode.
- **Negotiate** asks what you want to finish. You can keep a workspace app open just as in Code review. During the session, click **Open Negotiate**. Microsoft Decision checks each outgoing request against that fixed task. If the connection is unclear, explain why the *same request* is useful. An approval applies only to that turn. If Decision is offline, nothing is forwarded.

### Unskippable early-exit roast gauntlet

Clicking **End session early…** during any Focus, Social, Code review, or Negotiate session launches an unskippable 5-stage friction & roast gauntlet tailored to what you're bailing on:

1. **10-second mandatory reflection timer** with a live roast calling out your remaining time.
2. **Pick your pathetic excuse** (5 brutally honest options, each with a custom roast).
3. **Prove your brain still works** — 3 consecutive mental-math checks.
4. **Type your confession** character-for-character with copy-paste blocked.
5. **5-second Hold of Shame** — release early and the bar resets to 0%.

### Using Negotiate with your app

The built-in conversation can check a request with Decision alone. Turn on **Get a reply from OpenAI** to send approved messages with your own API key. To test an application, choose **Connect an app**, copy the session header, and configure its native or backend OpenAI client:

```python
import os
from openai import OpenAI

client = OpenAI(
    base_url="http://127.0.0.1:48231/v1",
    default_headers={"X-Anchor-Token": os.environ["ANCHOR_SESSION_TOKEN"]},
)  # OPENAI_API_KEY supplies the provider credential.
reply = client.chat.completions.create(
    model="gpt-4.1-mini",
    messages=[{"role": "user", "content": "Classify this test ticket: I was charged twice."}],
)
```

Use the token **value** from the copied header. The relay accepts non-streaming, text-only `POST /v1/chat/completions` (up to 32 KiB). An unclear request returns `422`/`clarify`; an off-task request returns `403`/`off_task`. To explain a test case, retry with `extra_body={"anchor_context": "This is a fixture for the billing classifier."}`. Decision sees the fixed goal, the full message array and the explanation. OpenAI receives only approved Chat Completions payloads; it does not see the separate explanation. Don’t put credentials in prompt text. The bearer key is sent to OpenAI, not to Decision. The goal and token are kept in private local files for the session and removed on recovery/finish. Anchor doesn’t write chat transcripts to disk.

Moderation applies to requests sent through this endpoint or the built-in conversation. Ordinary HTTPS tunnels are not decrypted. Standalone AI websites and unconfigured clients still follow the normal network rules, including the existing exception for Google Search and its AI Mode.

### Pause notices

A separate user-level helper places a dimmed shield and resume time over visible windows that belong to processes Anchor actually paused. The shield follows the window rather than waiting for a frozen app to finish becoming frontmost. Other apps can cover it normally. Anchor checks that its notice helper is running before pausing tools; losing that helper ends the session and restores access.

Blocked HTTP document navigations redirect to a local **Site paused** page. HTTPS browsers don’t render a proxy’s failed CONNECT response as a page. In Chrome, Edge or Brave, use **Network → Browser pause pages** to locate the bundled **Anchor Pages** extension and load it unpacked. It replaces failed top-level navigations only when Anchor confirms a recent denial of that hostname. Other browsers show their normal HTTPS connection error. No certificate installation is needed.

## Test override

During a test session, click **Override timer…**, enter **RESUME**, and click **Resume now**. The same override works in Terminal from the project folder, even after quitting Anchor.

```sh
./build/Anchor.app/Contents/MacOS/AnchorGuard override RESUME
```

The session owner can use either route without another administrator prompt. Both trigger the timer’s normal network restoration and process resume.

## Automatic filtering

Google Search and its AI Mode are allowed by default in Automatic filtering. They share `www.google.com`, so Anchor allows the whole search host, the `google.com` redirect, and specific sign-in, consent, suggestion and asset hosts without asking Microsoft Decision. This is not a wildcard for Google services: Gemini, AI Studio and their model APIs are still blocked. A domain you add under **Always blocked** takes precedence over the search exception.

Web requests from apps using the Mac’s web proxy pass through a loopback gateway. Before opening an upstream connection, Anchor checks its block rules and exact host exceptions. It sends each unfamiliar hostname to the signed-in user’s Microsoft Decision deployment. The gateway allows a destination the model classifies as ordinary with at least 80% confidence. AI, uncertain and failed decisions are blocked. Decisions are reused during the session.

For ordinary web filtering, the model receives only the hostname. Page paths, prompts, headers and page contents stay out of that classification request. HTTPS uses an end-to-end CONNECT tunnel. Activity shows totals. The optional browser companion checks a short-lived in-memory marker for the denied host; no browsing history is saved.

Anchor uses the existing Azure CLI sign-in and the `decision-1` deployment on `terox-wcus-foundry`. The helper runs Azure CLI as the session owner. Credentials stay in memory. The classifier’s own connection goes directly to this deployment. Microsoft sign-in and management hosts remain available to refresh credentials.

The firewall blocks direct external TCP and UDP connections from the session owner, including HTTPS and QUIC over IPv4 or IPv6. At startup Anchor checks the installed rules and verifies their packet counters with owner-level probes for routed IP families. Clients using the proxy are filtered by destination: Gemini Developer API, regional Vertex AI, Firebase AI Logic and Gemini Code Assist are blocked regardless of whether the caller is `curl`, an SDK or an app. The command switches control process suspension, not these network rules. Browsers normally use the system proxy. To reach approved sites from a command-line client during Automatic filtering, its HTTP proxy is `http://127.0.0.1:48231`. Other apps or users sharing the network profile may also pick up its web proxy settings.

A hostname alone can’t reveal every feature behind a mixed-use site. **Offline** blocks external networking across the Mac for the timer duration, including the classifier. Both settings interrupt existing network connections. A service that was already processing a request remotely may continue that work.

## Apps and commands

The helper scans the session owner’s processes roughly every 400 milliseconds. Matching apps, command-line tools and their children receive `SIGSTOP`. This preserves local process memory. A newly launched tool can start briefly before the next scan. The journal records the process ID and start time so Anchor can resume the same processes and leave previously stopped processes alone.

A macOS launch daemon owns the deadline. Closing the window or quitting Anchor leaves the timer running. At expiry, the helper restores the network settings and resumes the tools. Applications may need to reconnect interrupted requests.

## Build and verify

Run on macOS 14 or later with the Swift toolchain installed.

```sh
./Scripts/build.sh
open build/Anchor.app
swift test
```

To include live checks against the configured Azure deployment, run `ANCHOR_VERIFY_DECISION=1 swift test`. They use temporary loopback proxies and leave the system firewall and network preferences alone. They exercise website filtering and review synthetic on-task and off-task messages. They make no paid OpenAI completion calls.

To check Google Search and its AI Mode redirect through the same kind of proxy without Azure, run `ANCHOR_VERIFY_GOOGLE_SEARCH=1 swift test --filter testLiveGoogleSearchAndAIModeWhenRequested`.

The installed helper and recovery state live under `/Library/Application Support/Anchor`. The daemon registration is `/Library/LaunchDaemons/app.anchor.focus.guard.plist`. Between sessions, launchd has no active session to supervise. After a session finishes, an administrator can unload `system/app.anchor.focus.guard` with `launchctl bootout` and remove those two paths to uninstall the helper.

<details>
<summary>Visual reference and illustration</summary>

The layout follows the [CleanMyMac Smart Care screen](https://macpaw.com/support/cleanmymac/knowledgebase/smart-care). The [monitor illustration](Art/Monitor.png) is original artwork made with the built-in image generator.

The illustration prompt was “Create one original premium 3D macOS utility illustration, transparent background. A playful glossy retro-futurist magenta desktop monitor, nearly straight-on with a hint of top and right edge, broad softly rounded bevels, luminous pink glass face fading to plum, a dimensional pearly white nautical anchor centered on its screen, polished pale lavender metallic stand and foot. Beautiful soft studio reflections, lilac rim light, clean sculptural silhouette, like an expensive friendly industrial design object. Frame the complete monitor large with minimal transparent margins. No text, logos, cables, interface, background, or floor.”

</details>
