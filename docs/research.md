# Research

Findings that shaped [architecture.md](architecture.md). Checked on 2026-12-26 with Xcode 27.2 on an M4 Mac running macOS 27.2.

## On-device speech and language models

Measured with a prototype, not taken from blogs. Input was synthetic speech (macOS `say`), so real kitchens, accents and noise still need testing on a phone.

| Question | Result |
|---|---|
| Transcribe a 60 s `.m4a` with `SpeechTranscriber` | 1.2 s |
| Turn the transcript into a structured recipe with Foundation Models | 14 s for 16 ingredients, 5 s for 5–6. First field appears after 1–2 s when streamed |
| Spanish (es-MX) | Works end to end, and stays in Spanish when the instructions name the language |
| "Four cloves, no wait, five cloves" | The model keeps **four**. A small rule-based pass before the model fixes it |
| Clean the transcript with the model first, then structure it | **Worse.** It leaked an example from the prompt, invented steps and translated Spanish to English |
| Made-up details | Rare but real: servings nobody mentioned, "minced" garlic. Needs a check against the transcript |

From the iOS 27.2 SDK interfaces:

- `SpeechAnalyzer`, `SpeechTranscriber`, `DictationTranscriber` and Foundation Models all start at iOS 26.
- `SpeechTranscriber.isAvailable` can be false on older hardware. `DictationTranscriber` has no such flag, so it is the fallback.
- Word timings are available through the `audioTimeRange` attribute.
- The on-device context window is 4,096 tokens on iOS 26 and was 8,192 on this Mac (macOS 27). `contextSize` reports it.
- The iOS 26.0 simulator has no `SpeechTranscriber`. It reports the language model as available, then every request fails. The app must treat a failed request like an unavailable model, and the pipeline lives in the Swift package so real models can be tested on a Mac.
- Foundation Models need an Apple Intelligence device with the feature turned on, so a fallback is required.

## Cloudflare

| Fact | Consequence |
|---|---|
| A D1 database is single-threaded and capped at 10 GB; the cap can't be raised ([limits](https://developers.cloudflare.com/d1/platform/limits/)) | Fine for v1. Private data is keyed by owner so it can move to per-user databases later |
| D1 retries reads itself, never writes ([retry queries](https://developers.cloudflare.com/d1/best-practices/retry-queries/)) | Every write is idempotent on a client-made ID |
| D1 read replicas only serve requests that use the Sessions API ([replication](https://developers.cloudflare.com/d1/best-practices/read-replication/)) | Everything reads the primary in v1; the feed can move to replicas later |
| Time Travel restores to any minute in the last 30 days ([docs](https://developers.cloudflare.com/d1/reference/time-travel/)) | Covers bad data, but it overwrites in place and excludes R2, so it needs a runbook |
| Rate-limit bindings are approximate and per location ([docs](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)) | Used for abuse only. AI quota is counted in D1 |
| Image transformations cost $0.50 per 1,000 past 5,000 a month ([pricing](https://developers.cloudflare.com/images/pricing/)) | The phone makes the thumbnail, so the bill is zero |
| Queues retry three times by default, then delete the message unless a dead-letter queue is set ([docs](https://developers.cloudflare.com/queues/configuration/batching-retries/)) | Moderation runs on a queue with a dead-letter queue, and cron recovers from job state in D1 |

## App Review

From the [guidelines](https://developer.apple.com/app-store/review/guidelines/):

- **1.2** User content needs filtering before posting, reporting, blocking and published contact details.
- **5.1.1(v)** Features that don't need an account must work without one, and accounts must be deletable in the app.
- **5.1.2(i)** Sending personal data to third-party AI needs explicit permission first.
