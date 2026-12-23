# Spike results

One page per question from [phase 0](../08-implementation-plan.md#phase-0-spikes-m). The programs are in [`tools/spikes`](../../tools/spikes) and run with the *Spikes* workflow. They print facts and mostly don't judge them: a green run only means that they ran, so read the log.

"Hosted Mac" means GitHub's hosted Mac: macOS 26.7.3, Xcode 26.6, Swift 6.3.3, a virtual Apple M2 Pro with 14 GB of memory. All results are from 22 December 2026.

| Spike | Answer so far |
|---|---|
| [S1](S1.md) Permission after an update | Same certificate, same identity. That macOS keeps the permission still needs a real Mac |
| [S2](S2.md) Vision and Translation | Vision reads Korean interface text at 0 to 0.7% errors. Translation quality still needs a real Mac and a Korean speaker |
| [S3](S3.md) Overlay | Shows over a full-screen app, gets keys, stays out of our own capture |
| [S4](S4.md) Hy-MT3 | Works. The vendor's English prompt with background leaks into the result; the Chinese one didn't |
| [S5](S5.md) Helper process | Works: sandboxed, no network, runs both libraries. A real GPU is untested |
| [S6](S6.md) Tesseract | Bengali, Tamil and Hebrew read well with macOS fonts, Hindi only without English, Urdu badly. Vision misses a third of Bengali lines, so we need our own line finder |
| [S7](S7.md) Reading Mac screens | Our line finder finds 97% or more in 22 languages. 13 of them read well enough for Good, 8 are Beta, Amharic isn't good enough |

**How the hosted Mac differs from a user's Mac:** its System Integrity Protection is off, Screen Recording and Accessibility are already allowed, it has no Apple translation packs, and its virtual GPU lacks features that llama.cpp needs. So it can't answer questions about prompts, permissions, translation quality or GPU speed.
