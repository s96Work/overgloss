# 9. Language support

**Goal: Apple Translation wherever it works, and as many other languages as possible, all on the Mac.**

A language needs two things: something that can **read** it off the screen, and something that can **translate** it. Translating *into* a language needs only the second.

**First language: Korean**, with English in both directions. See [Korean](#korean).

## Who does what

| Step | First choice | When that doesn't cover the language |
|---|---|---|
| Read the text | Apple Vision | Tesseract, one small model per language |
| Translate | Apple Translation | Hy-MT3, the local AI model |

These are two separate questions with two separate lists. Hebrew, for example, is on Apple's macOS 27 translation list, but Vision doesn't read it. There it needs a reading model and no AI model. On macOS 26 it needs both.

Both fallbacks run on the Mac, so using them never changes what leaves it. Neither is downloaded until the user picks a language that needs it.

## Coverage

| Group | Count | Which |
|---|---|---|
| **Apple translates it** | 25 languages on macOS 27 | Arabic, Chinese (Simplified), Danish, Dutch, English, Finnish, French, German, Hebrew, Hindi, Indonesian, Italian, Japanese, Korean, Malay, Norwegian, Polish, Portuguese, Russian, Spanish, Swedish, Thai, Turkish, Ukrainian, Vietnamese |
| **Apple translates it, macOS 26.7** | 20 | The same without Danish, Finnish, Hebrew, Malay, Norwegian and Swedish, but with Traditional Chinese. Read from the API on GitHub's hosted Mac |
| **The local AI translates it** | 102 languages and variants | The 25 above, plus Bengali, Urdu, Tamil, Telugu, Marathi, Gujarati, Punjabi, Kannada, Malayalam, Odia, Assamese, Nepali, Sinhala, Persian, Greek, Czech, Romanian, Hungarian, Bulgarian, Khmer, Lao, Burmese, Filipino, Swahili, Amharic, Traditional Chinese and more |
| **A Tesseract model exists to read it** | 94 of those 102 | No dedicated model for Traditional Mongolian, Arabic-script Kazakh, Waray, Turkmen, Somali, Malagasy, Bashkir and Central Kurdish. Script-wide models may cover some; untested |

- Apple's 25 come from its macOS 27 feature page, "System-Wide Translation". [P] We assume the developer API matches. [T] The macOS 26.7 row comes from the [API itself](spikes/S2.md#languages).
- **Bengali is not on Apple's list.** [P] Traditional Chinese is missing from Apple's macOS 27 page [P], but the API on 26.7 has it. The app always asks the API.
- Hy-MT3's 102 come from its own model card. [P] A listed language is not a promise of quality. The maker publishes no score for Bengali alone; it is averaged into a 33-language figure.
- "A model exists" is not "it reads well". We have measured 23 languages so far, below: 22 on Mac screens, and Odia, which is too weak, on Linux only.

## What we measured

Tesseract 5.3.4 on Linux. Real interface strings (GTK and GNOME Files translations), drawn as black text on white in Noto fonts at 26 px, a typical size on a Retina display. Numbers are the share of characters read wrongly, and our gate is 2%.

- **Plain**: 150 lines per language with no English and no digits. The range is a 95% interval.
- **With English**: 40 lines that contain English words or digits, read with the language's model alone, then with the English model added.

| Language | Plain | With English: alone | With English: + English model |
|---|---|---|---|
| Tamil | 0.0 (0.0 to 0.0) | 20.5 | 2.8 |
| Gujarati | 0.0 (0.0 to 0.1) | 26.6 | 1.4 |
| Georgian | 0.0 (0.0 to 0.0) | 19.4 | 2.4 |
| Hindi | 0.1 (0.0 to 0.4) | 20.4 | 1.8 |
| Sinhala | 0.1 (0.0 to 0.2) | 21.8 | 2.1 |
| Punjabi | 0.2 (0.1 to 0.5) | 18.6 | 2.4 |
| Hebrew | 0.2 (0.0 to 0.3) | 23.4 | 17.4 |
| Marathi | 0.3 (0.1 to 0.5) | 24.4 | 1.4 |
| Nepali | 0.3 (0.1 to 0.5) | 19.1 | 2.0 |
| **Korean** (backup only) | 0.3 (0.1 to 0.5) | 29.7 | 6.5 |
| Kannada | 0.3 (0.1 to 0.5) | 22.9 | 6.2 |
| Amharic | 0.6 (0.4 to 1.0) | too few lines | too few lines |
| Assamese | 0.8 (0.5 to 1.3) | 28.5 | 2.1 |
| Malayalam | 1.2 (0.8 to 1.5) | 22.7 | 3.2 |
| Burmese | 1.2 (0.8 to 1.7) | 23.2 | 5.5 |
| Telugu | 1.3 (0.8 to 1.7) | 16.4 | 4.4 |
| **Bengali** (large model) | **1.4 (0.6 to 2.2)** | 3.5 | 3.5 |
| Khmer | 1.5 (1.0 to 1.9) | 28.8 | 1.6 |
| Greek | 2.1 (1.7 to 2.5) | 24.5 | 3.8 |
| Persian | 2.3 (1.8 to 3.0) | 26.6 | 17.8 |
| Odia | 6.9 (5.7 to 8.0) | 29.5 | 10.3 |

What this tells us:

1. **On plain text, 17 of the 20 languages Vision may lack are under 2%, and so is Korean.** Greek and Persian are just over. Odia fails clearly.
2. **English inside a line is the real problem.** One model alone misreads about 16% to 30% of such a line. Adding the English model brings most languages down to between 1% and 6%, but not Hebrew, Persian or Odia.
3. **Don't add English to every line.** It makes plain text worse in several languages: Hindi goes from 0.1 to 1.7, Persian from 2.3 to 6.7. Add it only when the line contains Latin letters or digits.
4. **Bengali needs the large model** (11 MB), plus the English model beside it. The large model loads English by itself, which is why its two columns match.
5. **Some models change numbers.** We added "27.3 (1,540)" to 40 lines per language. Seventeen languages got 39 or 40 right. Korean got 31, Burmese 2, Hindi 0 and Amharic 0. For Hindi, the Marathi model reads the same script and got all 40 right with 0.6% errors. The English model helps Amharic (37) and partly Burmese (24).
6. **Retry blank lines in raw-line mode.** Tesseract sometimes returns nothing for a perfectly clear line. This retry took Punjabi from 8.5% to 0.2%, and it is included in the table.
7. **Small text works if enlarged.** At 13 px, doubled in size first, 16 of those 20 are under 2%, and Korean stays at 0.3. Khmer (2.8) joins Greek, Persian and Odia above it.
8. **It can tell scripts apart.** The most confident of 19 models had the right script on 121 of 126 lines. It cannot tell apart languages that share a script.

9. **The font matters.** In a trial run with a substitute font, Korean numbers were almost all misread. In Noto Sans, the large model or the English model got all 40 right. So these numbers can't stand in for a test with macOS fonts.

**Limits.** Synthetic, one font family, not on a Mac. The mixed lines lean towards developer text such as "GtkPageSetup", which is harder than most. Only seven languages were tried with the large model. The script is [`tools/spikes/ocr_scripts.py`](../tools/spikes/ocr_scripts.py).

### With macOS fonts

[Spike S6](spikes/S6.md) read 18 lines per language on GitHub's hosted Mac, drawn in the system fonts.

- **Tamil, Hebrew and Bengali** read well, also with English in the line, if dark images are inverted and small text is enlarged. Hebrew with English was far better than in the table above.
- **Hindi** is fine without English. With it, the Marathi model helps but isn't reliable.
- **Urdu** reads badly, with either model.
- The harder problem is **finding** the lines: Vision points to only two thirds of the Bengali ones.

Still not real windows. The next table is newer and replaces these findings.

### On whole Mac screens

[Spike S7](spikes/S7.md) measured the finished reading path, from a drawn screen to text, with the Mac's own fonts: small and large text, light and dark, 1× and 2×, beside icons and on buttons. **This table sets the levels.** Numbers are the share of characters wrong; a line that wasn't found counts as all wrong.

| Language | Plain | With English, numbers, dates | Numbers right | Level |
|---|---|---|---|---|
| Georgian | 0.0 | 0.2 | 66 of 66 | **Good** |
| Hebrew | 0.3 | 0.2 | 62 of 62 | **Good** |
| Marathi | 0.4 | 0.3 | 72 of 72 | **Good** |
| Hindi | 0.6 | 0.2 | 63 of 63 | **Good** |
| Armenian | 0.8 | 2.0 | 62 of 62 | **Good** |
| Kannada | 1.0 | 2.8 | 67 of 67 | **Good** |
| Punjabi | 2.0 | 2.5 | 63 of 63 | **Beta** |
| Bengali | 0.2 | 0.7 | 62 of 63 | **Beta** |
| Tamil | 0.2 | 0.1 | 66 of 67 | **Beta** |
| Nepali | 0.5 | 0.1 | 67 of 68 | **Beta** |
| Telugu | 0.6 | 3.3 | 65 of 67 | **Beta** |
| Assamese | 0.6 | 1.6 | 63 of 64 | **Beta** |
| Greek | 0.8 | 1.4 | 62 of 63 | **Beta** |
| Malayalam | 1.3 | 1.7 | 66 of 67 | **Beta** |
| Burmese | 1.3 | 0.3 | 64 of 66 | **Beta** |
| Persian | 1.4 | 0.4 | 63 of 67 | **Beta** |
| Urdu | 2.1 | 4.6 | 58 of 63 | **Beta** |
| Khmer | 3.0 | 3.8 | 66 of 67 | **Beta** |
| Lao | 3.5 | 4.4 | 62 of 62 | **Beta** |
| Gujarati | 5.5 | 7.4 | 67 of 68 | **Beta** |
| Sinhala | 7.9 | 5.3 | 67 of 68 | **Beta** |
| Amharic | 11.1 | 11.9 | 30 of 30 | **Not yet** |

At least 97% of the lines were found in every language.

## Korean

| Step | Plan | Still to check |
|---|---|---|
| Read | Apple Vision | 0 to 0.7% wrong on 30 drawn lines, with English, numbers and dates, on GitHub's hosted Mac, macOS 26.7 ([S2](spikes/S2.md#reading-korean)). Real app windows, and macOS 27 |
| Read, backup | Tesseract | Good on plain text (0.3% wrong), weaker on lines with English (6.5%) |
| Translate | Apple Translation, both directions; the API on 26.7 lists it | A Korean speaker rates 30 results |
| Translate, alternative | Hy-MT3, if the user prefers AI | Same rating, for comparison. [Unrated samples](spikes/S4.md#unrated-samples-word-for-word) |

Things that are special about Korean:

- **Detection is easy.** Hangul is used only for Korean, so even a two-letter button is recognised.
- **Line breaks are ambiguous.** macOS's own text layout and many web pages wrap Korean in the middle of a word, others only at spaces. Joining lines with a space can split a word, and joining without one can merge two. The rule is in the [technical design](06-technical-design.md#grouping-lines-into-blocks).
- **Lines mix Korean and English a lot**, in product names and menus. The Korean fixtures must include that, plus numbers and dates.
- **Politeness.** Korean needs a politeness level that English does not show. We found no setting for it in Apple's API. Reviewers note when the tone is wrong for an interface.
- **Hanja** (Chinese characters) appear now and then in news and legal text. A block that also has Hangul is Korean.

## Reading a script Apple can't

1. In setup or settings the user ticks **languages I read**. For each one Vision doesn't support, the app offers its language data (0.4 to 14 MB), plus the English data once (4 MB). Nothing is downloaded before the user presses *Download*.
2. Vision reads the image, while our own line finder looks for lines of any script.
3. Vision's text appears first. These lines then go to Tesseract, one by one:
   - lines that Vision could not read, or read only in part
   - lines in a script that a ticked language shares with one Vision knows, such as Urdu with Arabic, because Vision reads them confidently and wrongly
   - every line, if Hebrew is ticked: Vision makes up text for it
   - last of all the lines Vision was sure of, once the picture has shown that it holds a ticked language: Vision reads some Georgian and Kannada as Latin letters. English stays when a second reader sees the same words
4. Each line is read with the ticked languages. The surest wins, if it passes a minimum, and **replaces** Vision's text for that line.
5. If none passes, the original stays visible. If most of the picture is unread, the overlay says so and offers *Add a Language*, or the download if the language is ticked.

If no extra language is ticked, Tesseract never runs. The line finder still does, so step 5 works for someone who skipped setup.

The exact rules are in the [technical design](06-technical-design.md#reading-text).

**Same script, different language.** The guess matters, because it also picks the engine: Marathi mistaken for Hindi would go to Apple as Hindi. Apple's language detector has no Nepali or Assamese at all [P], and [never recognised Persian](spikes/S2.md#language-detector). So a ticked language the detector doesn't know is taken into account, and when languages can't be told apart, the source is treated as unknown and Hy-MT3, which does not need it, translates.

## Choosing the translator

| Situation | Engine |
|---|---|
| Apple supports the pair | **Apple**. If its pack is missing, offer that download, with *Use local AI now* beside it when that is ready |
| Apple doesn't, and the AI model is installed | Hy-MT3, automatically |
| Apple doesn't, and it isn't installed | Offer the download, stating its size |
| User prefers AI for everything | Hy-MT3 for all pairs |

The toolbar names the engine used. One capture can use both, block by block.

## Support levels shown to users

They are about **reading** languages Vision lacks. Nobody fluent has rated translations from them yet.

| Level | Meaning | In the app |
|---|---|---|
| **Good** | Passed every gate on drawn screens, also with sentences no rule was tuned on | No badge |
| **Beta** | Useful, but a gate failed | "Beta: it works, but expect some wrong letters and numbers." |
| **Not yet** | Too many mistakes to be useful, or no language data | Not offered |

The gates are in the [test plan](07-test-plan.md#language-levels), the levels in `ReadingCatalog.swift`. A tick for a language Vision reads has no badge either.

## Adding a language

1. Confirm Hy-MT3 or Apple translates it, and that Vision or Tesseract reads it.
2. Add 18 lines to `Tests/Fixtures/scripts.tsv`, 18 others to `scripts-check.tsv`, and its data to `ReadingCatalog.swift`: pinned address, size, SHA-256.
3. Run the *CI* workflow by hand with *measure* and read the `WHOLE` lines: the reading gates. Do it for rounds 0 to 3.
4. Set its level.
5. Have a fluent speaker rate 30 translations.

## Sources

- [macOS 27 feature availability](https://www.apple.com/macos/feature-availability/), [iOS 27 feature availability](https://www.apple.com/ios/feature-availability/), [Apple's detector languages](https://developer.apple.com/documentation/naturallanguage/nllanguage)
- [Hy-MT3 model card](https://github.com/Tencent-Hunyuan/Hy-MT3), [paper](https://arxiv.org/abs/2611.27673)
- Tesseract models: [fast](https://github.com/tesseract-ocr/tessdata_fast), [best](https://github.com/tesseract-ocr/tessdata_best)
