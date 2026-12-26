# 2. Translation engine analysis

## Recommendation

Apple Translation wherever it supports the language pair, and Hy-MT3 where it doesn't, and for Chinese once its model is there. Both run on the Mac, so the app can switch between them by itself. It never moves to a less private tier by itself.

| Tier | Engine | Data leaves the Mac? | Default |
|---|---|---|---|
| **1. On-device** | Apple Translation | No | **Yes** |
| **2. On-device AI** | Hy-MT3 7B where the Mac is fast enough, otherwise 1.8B | No, after the model download | Used when Apple lacks the pair, and for Chinese; offered as a download |
| **3. Cloud, own key** | Claude Opus 5.6, or Haiku 5.5 | Yes, recognised text only | **Off** |

## What we compared on

1. **Privacy**: does text leave the device, how long is it kept, is it used for training?
2. **Accuracy**, especially on short, context-poor, slightly misread screen text.
3. **Languages**, Bengali included.
4. **Licence**: may we ship it?
5. **Works without a paid Apple developer account.**
6. **Speed and cost.**

## On-device options

### Apple Translation framework: default

- Text is processed on the device. Apple may collect the app's bundle ID and the language pair, but not the text. [P] This promise is about `TranslationSession`. Apple's own Translate menu can use Apple's servers unless On-Device Mode is on [P], so we never open that system view.
- `TranslationSession(installedSource:target:)` works without a UI view from **macOS 26.0**. It needs an explicit source language and throws if the languages are not installed. [P]
- Downloads can only be requested through a SwiftUI `translationTask`, so setup needs a small view for that. [P]
- From macOS 26.4, `highFidelity` uses Apple Intelligence models when available and falls back to `lowLatency` otherwise. [P]
- macOS 27 translates 25 languages system-wide. Bengali is not one of them. [P] The full list is in [language support](09-language-support.md#coverage). We assume the developer API offers the same ones. [T]
- Installation may be tracked per region: one report has `en` failing where `en-GB` worked. [S] The app must check availability with the exact installed tag.

### Hy-MT3: recommended local AI engine

| Property | Value |
|---|---|
| Released | 24 November 2026, by Tencent [P] |
| Licence | Apache 2.0, "does not impose any additional restrictions" [P] |
| Sizes | 1.8B, 7B, 30B-A3B; official GGUF files for llama.cpp [P] |
| Languages | 102, including Bengali, Hindi, Urdu, Arabic, Tamil [P] |
| Context | 8,192 tokens [P] |
| Source language | Prompt needs only the target language, so a wrong guess does less harm [P] |
| OCR errors | Tuned to tolerate them in image translation [V] |

**How good is it?** From the maker's own paper, scored 0 to 100 by AI judges (two methods shown). [V]

| Model | English ⇔ common languages | English ⇔ 64 less common ones | WMT26 |
|---|---|---|---|
| Claude Opus 5.5 | 95.1 / 93.2 | 95.1 / 90.8 | 89.2 / 81.3 |
| Hy-MT3 30B-A3B | 94.8 / 91.4 | 92.7 / 87.2 | 85.6 / 81.1 |
| **Hy-MT3 7B** | **93.6 / 90.7** | **90.4 / 85.4** | **81.7 / 79.8** |
| Microsoft Translator | 89.1 / 87.5 | 79.4 / 78.4 | 66.5 / 67.0 |
| Hy-MT3 1.8B | 88.2 / 86.6 | 77.4 / 74.1 | 70.6 / 70.4 |

Four things to take from this:

1. **The 7B is the one to use.** It is close to the best cloud models on common languages, and well ahead of Microsoft on less common ones.
2. **The 1.8B is a compromise.** The maker says it beats Microsoft Translator, but that average leans on Chinese minority languages. With English it is slightly behind on both common and less common languages. The app says so when it suggests this model.
3. **There is no score for Bengali alone.** It is averaged into the common-language figure. These tests also use full sentences, not button labels. Spike S4 has a Bengali speaker judge it.
4. **OCR errors hurt everyone.** On text read from images, the 30B model scored 45.7 and GPT-6.1 Sol 52.0. The paper gives no figure there for the 7B or 1.8B. Reading the screen correctly may matter more than the choice of model.

**Which file for which Mac**

| Memory | Model | Download [P] | Why |
|---|---|---|---|
| 8 GB | 1.8B, 8-bit | 1.9 GB | 4-bit saves only 0.6 GB and costs up to 2.6 points [V] |
| 16 GB or more, if fast enough | **7B, 4-bit** | 5.2 GB | 4-bit stays within 0.6 points of full quality [V] |
| 32 GB or more | 30B-A3B, 4-bit, optional | 19.5 GB | Best quality; only 3B parameters are active at a time |

**Speed may decide more than memory.** The model reads all its weights for every token, so memory bandwidth sets a ceiling. For the 5.2 GB 7B, that is about 13 tokens a second on an M1, 19 on an M2 or M3 and 23 on an M4 (calculated; real speed is lower). A paragraph of 60 to 80 tokens then takes 3 to 6 seconds at best, and a full screen a minute or more. So we show text as it is produced, download the 1.8B first, time it, and offer the 7B only where it should be fast enough. Spike S4 measures all of this. [T]

Earlier **HY-MT1.5 is different**: its licence does not apply in the EU, UK and South Korea. [P] Use Hy-MT3 or Hy-MT2 (also Apache 2.0 [P]), never 1.5.

**What the app does with this** (phase 2a). It always starts with the 1.8B, times it, and offers the 7B from 16 GB of memory if it should reach 12 tokens a second (*start value*): the 1.8B's measured speed, divided by how much larger the file is. A measured speed replaces the guess. The 30B can be chosen from 32 GB but is never suggested, because its speed can't be guessed that way. The user can always choose. What the 1.8B wrote in our tests is in [S4](spikes/S4.md#through-the-apps-own-code).

The model comes from a Chinese company. It runs in a helper process with no network access ([shown in spike S5](spikes/S5.md)), so it has no way to send text out. Even so, some organisations have a policy on model origin. TranslateGemma is the alternative for them.

### Others

| Option | Verdict | Reason |
|---|---|---|
| TranslateGemma 4B or 12B | Alternative | 55 languages and image input. [S] Google's Gemma licence, and access must be requested. [P] |
| Apple Foundation Models, on-device | Not for translation | General model limited to the 16 Apple Intelligence languages, with no Bengali, Hindi or Arabic; others throw an error. [P] `highFidelity` already gives us Apple's AI translation. |
| Apple Private Cloud Compute | **Not available to us** | Needs an entitlement Apple must grant. [P] That conflicts with having no developer account. |
| Ollama or LM Studio | Could support later | Good for power users, but asking everyone to install a second app is a bad default. |

### llama.cpp or MLX?

**llama.cpp.** Tencent publishes official GGUF files for it, and its source lists Hunyuan architectures. [P] We build it as a static library, because our self-signed app is not expected to load its ready-made XCFramework ([why](03-macos-platform.md#what-breaks-and-what-we-do)). The model list we checked in MLX Swift LM has no Hunyuan entry. [P]

## Cloud options

This release has one: Claude, with the user's own key. **Azure, DeepL, Google, OpenAI and Gemini are not in it.** Their analysis is kept so the decision can be reopened with the facts at hand.

### Privacy

| Service | Kept by default | Used for training? | Notes |
|---|---|---|---|
| **Azure Translator** | Not stored for text translation ("No-Trace") [S, from Microsoft Learn] | No [S] | Strongest default among classic APIs |
| **Claude API** | Opus 5.6: 30 days, required for this model [P]. Haiku 5.5: the page says "not retained by default", and also that an ordinary organisation has "standard data retention (30-day retention)" for every model [P]. We tell users to count on 30 days | Not without permission [P] | Kept longer where the law requires it, and up to 2 years when text is flagged as misuse [P]. An organisation with zero data retention can't use Opus 5.6 unless Anthropic has approved it [P] |
| **Google Cloud Translation** | Used only to provide the service [S, from Google's FAQ] | No [S] | The free website has different terms |
| **DeepL paid** | Deleted after the request [S] | No [S] | Plans changed in 2026; read the current terms |
| **DeepL free** | May be kept indefinitely [S] | **Yes** [S] | **Do not use**. DeepL's own docs say free and paid plans may handle data differently [P] |
| **OpenAI API** | Abuse logs up to 30 days [S] | Not by default [S] | Zero retention needs approval |
| **Gemini API paid** | Some logging [S] | No [S] | |
| **Gemini API free** | Yes | **Yes, and people may read it** [S] | **Do not use** |

Rule: **never offer a tier that trains on user text.** If a key's tier cannot be detected, as with Gemini, the app warns before the key is saved.

### Accuracy

- Large language models now lead machine translation research. In the WMT26 human evaluation, the systems reported at or near the top included Gemini 3.1 Pro and GPT-5.5. [S] We could not open the full ranking tables, so we don't know where every system placed.
- In the Hy-MT3 paper, Claude Opus 5.5 and other thinking models lead on common languages. [V]
- "Most accurate" is still not settled for our case. No public benchmark covers short UI strings with OCR noise. We build our own test set ([test plan](07-test-plan.md#translation-quality)) and choose from the results.
- LLMs have a structural advantage here: they see every block at once, so "Save" on a button is not translated like "save" in a sentence.

### Cost of one capture

Example: 2,000 characters. For Claude we assume 1,000 input and 1,000 output tokens, including instructions, JSON and light thinking. **Estimates, not measurements**: we have never called the real service; non-Latin scripts use more tokens.

| Engine | List price | Per capture |
|---|---|---|
| Apple, Hy-MT3 | Free | $0 |
| Claude Haiku 5.5 | $0.10 in / $0.50 out per 1M tokens | about $0.0006 |
| Claude Sonnet 5.6 | $2 / $10 | about $0.012 |
| Claude Opus 5.5 or 5.6 | $4 / $20 | about $0.024 |
| Azure Translator | $10 per 1M characters [S] | $0.02 |
| Google Translation | $20 per 1M characters [S] | $0.04 |
| DeepL | about $27.50 per 1M characters over the bundle [S] | about $0.055 |

### Cloud recommendation

- **Claude Opus 5.6** as the quality choice, by the owner's decision. It costs the same as Opus 5.5 but requires 30-day data retention, which Opus 5.5 does not. The app must say so before the engine is turned on.
- **Claude Haiku 5.5** as the fast, cheap choice. At these prices it costs less than the classic translation APIs.
- Later, perhaps: **Azure Translator** for people who want text not stored, with no agreement to negotiate. OpenAI and Gemini could follow behind the same interface.

Anthropic publishes a [Swift package](https://github.com/anthropics/ClaudeForFoundationModels), but it is in beta and needs macOS 27. [P] We support macOS 26, so we call the HTTP API directly, through our own gateway, and can revisit later.

## Rules for every cloud engine

1. Send recognised text, never the image. Reading the image directly would be a separate opt-in per use.
2. The user supplies the key. It lives in the Keychain and is never logged.
3. On failure, offer the on-device result, and wait for the user to choose it. Never retry with a different provider or model: we don't use Anthropic's server-side fallback either.
4. Give the model no tools, and accept only a fixed JSON shape. Text on screen can contain instructions aimed at the AI; it can then only affect the translated text, though misleading text over another app is still a risk.
5. Say what is sent, to whom, how long it is kept and what it costs, before the engine can be turned on.
6. A live area never uses it. It would send a stream of text and cost money.

## Sources

- Apple: [macOS 27 feature availability](https://www.apple.com/macos/feature-availability/), [TranslationSession](https://developer.apple.com/documentation/translation/translationsession), [headless initialiser](https://developer.apple.com/documentation/translation/translationsession/init(installedsource:target:)), [Strategy](https://developer.apple.com/documentation/translation/translationsession/strategy), [Foundation Models languages](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models), [Private Cloud Compute](https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute)
- [Hy-MT3 repository and licence](https://github.com/Tencent-Hunyuan/Hy-MT3), [paper with all scores](https://arxiv.org/abs/2611.27673) (tables 2, 7 and 8), [7B files](https://huggingface.co/tencent/Hy-MT3-7B-GGUF), [Hy-MT2](https://github.com/Tencent-Hunyuan/Hy-MT2), [HY-MT1.5 licence](https://huggingface.co/tencent/HY-MT1.5-1.8B/blob/main/License.txt)
- [Apple Intelligence languages](https://support.apple.com/en-us/121115), [DeepL developer privacy page](https://developers.deepl.com/docs/resources/privacy)
- [TranslateGemma announcement](https://blog.google/innovation-and-ai/technology/developers-tools/translategemma/)
- [llama.cpp XCFramework](https://github.com/ggml-org/llama.cpp/blob/master/docs/xcframework.md), [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm)
- [Claude API data retention](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention), [Azure Translator privacy](https://learn.microsoft.com/legal/cognitive-services/translator/data-privacy-security), [Google Translation data usage](https://docs.cloud.google.com/translate/data-usage)
- Secondary: [per-region install report](https://github.com/abue-ammar/tinycast/pull/1665), [DeepL free vs paid](https://www.noll.to/blog/deepl-free-vs-pro-vs-noll), [DeepL plans 2026](https://www.eesel.ai/blog/deepl-pricing), [API price comparison](https://chatscontrol.com/blog/translation-api-pricing-2026-deepl-google-azure), [zero-retention comparison](https://dev.to/diasso/zero-data-retention-at-openai-anthropic-google-bedrock-and-azure-what-it-covers-and-how-to-3h5i), [WMT26 summary](https://machinetranslate.org/wmt26)
