# 6. Technical design

The Swift here shows the main shapes. The code in `Sources/OverglossCore` is the exact version. Numbers marked *start value* are first guesses to be tuned against the test set.

## Core types

```swift
struct LanguageTag: Hashable, Sendable { let bcp47: String }   // "ja", "en-GB", "bn"

struct TextLine: Sendable {
    let text: String
    let box: CGRect                 // image pixels, origin top left
    let confidence: Float
    let languageHint: LanguageTag?  // the reading language that fitted best; Vision gives none
    let isVertical: Bool
    let continuesOnNextLine: Bool?  // Vision's shouldWrapToNextLine; nil when unknown
    var colors: TextColors?         // read off the picture before grouping
}

struct TextBlock: Identifiable, Sendable {
    let id: Int
    let image: Int                  // a selection across two displays has two pictures
    let lines: [TextLine]
    let text: String                // joined, hyphenation repaired
    let box: CGRect
    var source: LanguageGuess
}

struct LanguageGuess: Sendable {
    let language: LanguageTag?
    let confidence: Double          // 0...1
    let origin: Origin              // .user, .appRule, .script, .detector, .context, .unknown
}

struct TranslatedBlock: Sendable {
    let id: Int
    let text: String
    let isFinal: Bool               // false while the local AI is still writing
}

struct RecognitionBatch: Sendable {
    let added: [TextLine]
    let replacedBoxes: [CGRect]     // earlier lines these replace
}
```

## Protocols

```swift
protocol ScreenCapturing: Sendable {
    func snapshot(_ target: CaptureTarget) async throws -> [CapturedImage]   // one per display
}

protocol FrameStreaming: Sendable {               // live mode
    func frames(of region: DisplayRegion, maxFPS: Int) -> AsyncThrowingStream<LiveFrame, Error>
}

protocol TextRecognizing: Sendable {
    func supportedLanguages() async -> [LanguageTag]
    // Vision's lines come first; later batches add or replace lines.
    func recognize(_ image: CapturedImage, hint: [LanguageTag]) -> AsyncThrowingStream<RecognitionBatch, Error>
}

protocol TranslationEngine: Sendable {
    var id: EngineID { get }
    var privacy: PrivacyTier { get }              // .onDevice or .cloud(provider)
    var version: String { get }                   // part of the cache key
    var needsSourceLanguage: Bool { get }         // Apple: true. LLMs: false.
    func support(from: LanguageTag?, to: LanguageTag) async -> PairSupport
    func translate(_ job: TranslationJob) -> AsyncThrowingStream<TranslatedBlock, Error>
    func usesContext(for text: String) -> Bool    // default: false
    func missing(from: LanguageTag?, to: LanguageTag) async -> OverglossError   // what to say about a download
}

enum PairSupport { case ready, needsDownload, unsupported }

enum Route: Equatable {
    case engine(EngineID)
    case offerDownload(EngineID, readyNow: EngineID?)   // another engine that could do it now
    case noEngine
}
```

A `CapturedImage` holds a `PixelSource` (a protocol, so Core needs no Apple type) and its place on the screen. A segment that fails alone is left out of an engine's stream; an error thrown by the stream means that everything without a final result failed.

All engines pass one shared contract suite ([test plan](07-test-plan.md#engine-contract)).

## Concurrency

- Swift 6 strict concurrency. UI on the main actor. One actor each for the coordinator, cache and llama.cpp context.
- Each job is one task tree with a generation number. Results from an older generation are dropped, so a slow job can never draw over a newer one.
- OCR, language detection and grouping run off the main actor.
- The coordinator sends whole snapshots of the job (`JobSnapshot`), not single changes. The overlay draws the newest one, so a missed or repeated update does no harm.
- When a later OCR batch changes a block's language, the block gets a new ID. A late result for the old guess then has nowhere to land. The same goes for a block that turns out to need no translation.
- An engine that sends nothing for 60 seconds (*start value*) is given up. The user sees an error with Try Again instead of an endless wait.
- A source language the user chose stays chosen for this capture, also after they change the target. They can correct it again.

## Capture

1. Capture every display before showing the selection layer.
2. Keep selections in screen points, then convert with the display's `pointPixelScale`. macOS uses a bottom-left origin and images use top-left: **one** function does this conversion and is tested heavily.
3. A selection spanning two displays is **one** job with two images. Two jobs would cancel each other.
4. If the longest text is under about 20 px high (*start value*), scale the crop up 2× before OCR. For Vision's text it made no difference in S2, but its text rectangles and Tesseract need it. Lines for Tesseract get their own size, see below.
5. Vision gets the ticked languages in the user's order, with Chinese in front. Behind Japanese or Korean it takes 对 for 対. Measured on our own sentences, drawn small and blurred: 2 of 1,098 Chinese letters wrong instead of 6; none wrong either way in Japanese (also in columns), Korean and English.

## Reading text

`OCRRouter` is itself a `TextRecognizing`, so the coordinator sees one recogniser. It asks a `LineReading` for single lines; `TesseractLineReader` is the only one.

```text
needed = ticked languages Vision lacks, and whose data is here
vision = Vision.recognize(image)
found  = LineFinder.lines(image)            // our own, in any script

if needed is empty:
    send vision
    if much was found that Vision didn't read: offer the download, or "Add a Language"
    stop

todo = found lines that confident Vision text covers under 80% of
     + lines Vision wasn't sure of
     + lines in a script that a needed language shares (Arabic script for Urdu and Persian)
     + every line, if Hebrew is needed
send the Vision lines nothing in todo touches

for each todo, 4 at a time:
    cut it out, dark on white, the line 48 px high (36 for Punjabi and Lao)
    if Vision was sure of Latin words here, and the English reader is sure of the same ones: leave it
    for each script of the needed languages, the one that won most lines first:
        read with every needed language of that script; stop at an average of 85
    keep the surest, if it passes the minimum
send the new lines, with the boxes they replace, as a second batch
if a line reached 85, or the picture has 4 lines or fewer:
    do the same with the lines Vision was sure of
```

All numbers are *start values*, set with the drawn screens in [S7](spikes/S7.md).

Before grouping, `WideGaps` takes apart lines that are really several labels, such as "File Edit" in a menu bar or two cells of a table: Vision reads them as one line. It measures the empty columns in the picture. A gap of 1.25 font sizes or more, at least 2.2 times as wide as the other spaces, separates labels. A bullet or number stays with its item.

| Rule | Why |
|---|---|
| Measure by width, not "Vision found something" | In "Firefox খুলুন" Vision reads "Firefox" confidently. Without this, the Bengali would never be read |
| Shared scripts always go to Tesseract | Vision read every Urdu line as wrong Arabic, many at its highest confidence ([S2](spikes/S2.md#scripts-vision-doesnt-list)). Good Arabic without a Persian or Urdu letter stays, if the user reads Arabic too |
| Blank text from Vision counts as unread | For Hindi it returned lines of spaces at confidence 0.5 |
| Lines Vision is sure of come last, but they do come | It reads some Georgian as "Rumongos", and is sure of it. English pages don't pay for that: no line in them reaches 85. The English reader never makes up the same words, so it settles what really is Latin |
| Thai from Vision counts as Lao, if Lao is ticked and Thai isn't | Vision doesn't know Lao and takes it for Thai |
| Hebrew always goes to Tesseract if ticked | Vision returned junk around correct digits, some of it at confidence 1.0. Lines in Latin, Korean and other scripts of Vision's are shown meanwhile |
| Dark images are inverted first, and the contrast stretched | Tesseract then read Bengali, Hebrew and Hindi better ([S6](spikes/S6.md)) |
| English words come from a second reading | The language's model and the English one each read the line alone, and `LineMerger` puts the words together. Tesseract's own way of using both at once lost words of the other language |
| English isn't asked when every word is sure and has no Latin letter or digit | It saves half the time |

**The minimum.** Tesseract gives every word a mark from 0 to 100, and long words get low ones even when they are right. So the average has to reach 65, but only 25 when all words are made of the language's own letters and there are at least 5. Where Vision read something in another script, more is needed, because Vision may well be right:

| Vision's text, over most of the line | Tesseract's needs |
|---|---|
| In the language's own script | Only the minimum: Vision took it for another language |
| Latin, and the English reader doesn't confirm it | The minimum, and an average of 92 with 15% of the letters in the language's script, or 75 with 25%, or 60 with 50%. With 3 clear lines of the language in the picture, 45 with 90% |
| Any other script, if Vision was sure, or the user reads it | 80, with 25% of the letters |

Without the second row, "Möchten Sie die Änderungen speichern?" became half Armenian: every reader finds a few letters of its own in German, Turkish or Vietnamese. In drawn dialogs in 20 languages, read with each of the 21 ticked in turn, 34 of the first 5,040 right lines were replaced before, and none after. In 4,704 others, with words the rule was not made for, it is 6.

A line below the minimum is still believed if at least 3 others in the picture reached 85 in the same language. The other way round, a few weak lines among many unread ones are dropped, and so are 8 or more lines of one language if under a quarter of them reach 75: that is what a page in another language gives, such as Punjabi with only Hindi ticked.

**`LineFinder`** needs no script and no model. It marks pixels that differ from their neighbours, joins them into shapes, drops frames and separators, puts shapes of similar height side by side into rows, adds accents and dots, cuts icons off the ends, and throws out what is too dense or too uneven for text (photos, charts). It takes about 10 ms a megapixel. Shapes are compared with their neighbours only, so a 5K picture full of specks takes about a second and not eleven.

**Putting two readings together.** Both models put a word in the same place; which one is right? Tesseract's marks alone don't tell, so the shape of the word counts too:

- Digits mixed with letters, Latin and own letters in one word, or no letter at all can't be a word of the language. There a Latin word needs only a fair mark.
- A proper word of the language stays, unless it is weak and English is nearly certain. English makes up short words such as "aly" in Persian.
- 15 names that are everywhere on a computer, such as PDF, GB and Wi-Fi, need less.

The exact marks are in `ReadWords.swift`, with a test for every case met. Afterwards `ReadTextRepair` replaces old and look-alike letters that the models learned: Greek with many accents, Arabic yeh in Persian, Malayalam digits in the middle of a word. In right-to-left lines, Latin words next to each other keep their own order.

- Vision's confidence is only ever 0.3, 0.5 or 1.0. Below 1.0 a line is also given to Tesseract, and Vision's text stays when nothing better comes.
- A Vision line that spans two found pieces is replaced by both, so the English column beside a Bengali one isn't lost. Where only one could be read, Vision's own words stay in the other. `WideGaps` runs first, so most labels side by side are separate anyway.
- A new line replaces only lines in the same row: they share half the height of the lower one. Vision's boxes of tight rows touch, so touching isn't enough.
- When a second batch arrives, only the blocks it touches are regrouped and translated again. Other blocks keep their IDs.
- After 2 s, what has been read so far is shown, but only in a language with 3 clear lines. The rest waits for the end, because nothing takes a line back. After 15 s, no new line is started.
- `languageHint` names the language that fitted best over all lines of the picture. It decides between ticked languages of one script that Apple's detector doesn't know, such as Nepali beside Hindi.

**In the helper.** Tesseract shares the process with llama.cpp and nothing else. `ReadingHost` has its own threads, up to 4 lines at once, so a line never waits for a translation that is being written. The app sends the pixels of one line and gets words back. When the helper doesn't have the language data, it says so; the app then sends it as an open file, and Tesseract loads it from memory. Nobody reads while a model is opened, because Tesseract's settings are shared by all threads. The app cuts the numbers it gets back to what is possible. After 5 minutes without a line everything is released. A crash is survived once per line, and a line that takes 10 s ends the helper.

## Grouping lines into blocks

Translating line by line breaks sentences apart and ruins quality, so lines are merged first. Join line B to the block ending in line A when all of these hold (*start values*):

- vertical gap under 0.6 × the median line height, or up to 1.0 × when the lines are evenly spaced, not narrow, and the sentence visibly continues
- line heights within 25% of each other, or letter widths within 12%: a line without tall letters has a flatter box. In Chinese and Japanese, neither counts for lines longer than 4 letters whose left and right edges are the same to within 0.4 letters: Vision gave the lines of one bubble boxes from 56 to 77 pixels high, and in a line of seven letters one that is misread as two changes the letter width by 14%
- horizontal overlap over 50%, or left edges within one character width
- similar text colour. It is read from a piece of the line at full size: shrinking a long line would blend its thin strokes, and black text would look grey beside a short black line
- B does not start with a bullet or number, and if A belongs to a list item, B is set in under it
- A had no room for B's first word. If the word would have fitted, the line ended on purpose. This keeps menu items apart. In a stack narrower than about 25 Latin letters, one such line separates all of them
- they are not a title and a small line below it: in Chinese, Japanese and Korean, whose letters are all equally wide, both the font size and the height more than 10% smaller
- they are not in two languages, as some subtitles are: each line at least 90% in its own script. A line of fewer than four Latin words is taken for a name
- they are not a stack of short labels: narrower than about 7 times the line height with fewer than two words a line, or every line starting with a capital. Menus whose items are equally wide look like a paragraph otherwise

Vision's `shouldWrapToNextLine` overrides the geometry when present. `RecognizeTextRequest` never set it in S2; only `RecognizeDocumentsRequest` did, so for now geometry decides.

Lines of a paragraph are evenly spaced, so a distance more than 1.4 times the usual one is a break even when the gap is small. When a line ended on purpose, the block is first cut at its widest distance (at least 1.2 times the usual one), and only separated line by line if that doesn't explain it. This separates a title from the text right below it. Distances are measured between the middles of lines, because Vision's boxes around equal lines differ in height. Vision also tilts its boxes slightly; we turn them level first. A short last line without tall letters has a flat box; the missing height does not count as gap.

Joining adds no space for Chinese, Japanese, Thai, Khmer, Lao, Burmese and Tibetan, and repairs `exam-` + `ple`. Vertical text uses the same rules with the axes swapped, except that a column never counts as ended early: in a comic, columns end where a phrase does. Columns need only 30% of overlap, may differ by 30% in letter width and by 1.6 times in distance, because small letters beside a column (furigana) widen its box and move its middle. When Vision returns those small letters as a line of their own, the line is left out: less than 0.55 times as wide as the column, touching it on the right and without Chinese characters. When most blocks are vertical, a row of them is read from right to left.

**Speech bubbles.** Chinese lines in a bubble are short, end anywhere and often have no full stop, just like a menu. Lines of different widths, close together around one middle, are one text. So is a stack that ends in `……` or in a word that only ends sentences, such as 吧 or 吗, and one where some lines have a full stop or `……` and others don't, and one whose lines are no further apart than 1.15 times the width of a letter: a menu has more air between its items. A line that ends in `，` goes on. Vision returns `……` in many forms, such as `⋯•` or `…・・・`; two or more dots of any kind count. When a sentence has ended, here also with a single `…`, and the next line stands more than 1.5 letters to the side at both ends, it is the next bubble, even if the two touch. What geometry can't tell: a list of links set that tightly is taken for one sentence.

**Direction.** Vision has a field for the direction but left it empty on macOS 26.7, so a Chinese, Japanese or Korean line of two or more letters whose box is 1.5 times taller than wide counts as vertical.

**Korean** needs its own rule, since a line may break inside a word. If line ends are uneven, the text wraps at spaces: join with a space. If every line but the last fills the width to within one character, it may wrap anywhere: join without a space when the next line starts with a particle or verb ending that never stands alone, such as `세요`, `니다` or `에서`, otherwise with one. A break in the middle of a longer word still gets a wrong space. The first idea was to look words up in the Mac's spelling dictionary. That doesn't work: it accepts any Korean syllables as a word. For repairing hyphens in languages with a real dictionary it does work (`WordChecking`).

macOS itself breaks Korean inside words when it wraps a paragraph, and even `RecognizeDocumentsRequest` then joins the halves with a space.

Blocks are skipped when they hold only numbers, a URL, an email, a file path or symbols.

## Detecting the source language

First match wins, except that rule 4 can overrule rule 3:

1. The user's choice for this capture, or a saved rule for this app.
2. **Script that settles it**: kana means Japanese, Hangul means Korean (even beside Chinese characters), Thai script means Thai. The same goes for Greek, Georgian, Tamil and other scripts with one common language. Kana or Hangul must be at least a tenth of the text, so that one Korean word doesn't turn an English paragraph into Korean.
3. **Detector**, for 20 or more letters, or 10 Chinese characters: `NLLanguageRecognizer` limited to languages the script allows. Accept at 0.80 or more. If the user ticked that language, accept at 0.60.
4. **Ticked languages the detector doesn't know**: it has no Nepali or Assamese, for example. [P] If the user ticked one that uses this script, don't trust rule 3's answer. Take the ticked language if it is the only ticked one in that script; otherwise the source is unknown. Ticked languages never overrule the detector for languages it does know.
5. **Neighbours**: short blocks take the strongest language of the same script in the capture, weighted by text length.
6. **Short text without neighbours**, such as one button: a detector answer of 0.90 or more for at least 6 letters, otherwise the only ticked language that uses this script.
7. **Unknown**: send without a source if the engine allows it. Otherwise leave the original in place and offer a manual choice.

Then:

- The detector calls Nepali Hindi and Assamese Bengali, at up to 1.00 ([S2](spikes/S2.md#language-detector)). Its confidence is no help there.
- **Persian and Urdu**: the detector never recognised Persian; it said Urdu or Arabic at 0.99 and more. Decide by letters first (*start rule*): any of `ٹ ڈ ڑ ں ے ہ ھ` means Urdu; otherwise `پ چ ژ گ ی ک` means Persian; neither means Arabic. A letter counts when it makes up 3% of the text, so that one foreign name doesn't decide. Other languages of this script are only considered when ticked. Labels too short for the detector are decided the same way.
- **Stray letters**: one letter of no known language beside text of a known one is most likely a misread icon, and is left alone without a question.
- **Leftovers**: "OK" or "Wi-Fi" beside recognised text, in the target's script and with no ticked language that uses it, counts as the target language and is left alone. It must not cause a "couldn't tell which language" message.
- Same language as the target: leave the block alone. Different variants, such as Simplified and Traditional Chinese, count as different.
- Han characters with no kana are the known hard case: a Japanese label can look Chinese. Rule 5 handles most of these.
- Map to an installed variant (`en` to `en-GB`) before calling Apple's engine.

## Choosing the engine

```text
order = [Apple, Hy-MT3]          // or [Hy-MT3, Apple] if the user prefers AI,
                                 // or if the pair has Chinese in it and Hy-MT3 is ready
for each block's language pair:
    engine = first in order that supports the pair, ready or not
    ready          -> translate
    needs download -> offer it, with its size
                      (Apple pack missing and Hy-MT3 ready: also offer "Use local AI now")
    none supports  -> keep the original, say why
never: pick an engine in a less private tier
```

If the source is unknown, skip Apple, which requires it, and use Hy-MT3 when installed.

**The cloud engine** is in the router only while the user has turned it on *and* selected it (`AppSettings.usesCloud`). Then it comes first and takes every pair. `AppModel` has two routers: `captureRouter`, and `router` with only the Mac's engines, which is the one live mode gets. `LiveSession` also takes the cloud engine out of any router it is given. For each capture, `TranslationCoordinator` drops the cloud engine when

- `CloudGuard` finds a window of a listed app in the picture, also behind another window, a notification or a widget, a window whose app is unknown, or no window at all. Windows are listed before and after the picture is taken. An app's helpers count as the app (`com.google.Chrome.app.…`). Sheets over a whole display, which nothing else looks at, count here (`CapturedImage.others`). The menu bar and its icons don't count;
- the user chose *Translate on This Mac* for this overlay;
- the settings changed in the meantime.

It decides once for the whole capture, so two parts of one screen never go different ways. A failure is shown, with *Translate on This Mac* beside it. The on-device engines are never asked by themselves then.

## Engines

### Apple

- One session per language pair, made with `init(installedSource:target:)` and kept for reuse. **A cancelled session is dead**: every later request on it throws [P]. So after cancelling a job, throw the session away and make a new one.
- `TranslationSession` is not documented as `Sendable`. One actor creates and uses all sessions, and only our own `TranslatedBlock` values leave it. In Swift 6 this compiles as long as the actor calls only `translate(batch:)`; the single `translate(_:)` on a stored session needs `@preconcurrency import Translation`. Make a `LanguageAvailability` inside the function that uses it ([S2](spikes/S2.md#headless-translation)).
- Without the language pack, `translate` throws `TranslationError.notInstalled` at once. It shows no question and doesn't hang.
- Packs can be removed later by the user or the system, so handle "not installed" while translating as well as before. On 26.4 and later, pass the user's `highFidelity` or `lowLatency` choice (not done yet: the system's default is used).
- If a whole batch fails because of one text, the rest are tried one by one. If a placeholder such as `%@`, `{name}` or a URL is lost, the text around it is translated in pieces.
- Use `translate(batch:)` with the block ID as `clientIdentifier`. Results can arrive out of order.
- Downloads: a small SwiftUI view inside setup or settings hosts `translationTask` and calls `prepareTranslation()`. That call returns at once while the languages are already downloading, and throws when the user closes the progress window although the download goes on. So its outcome says nothing: ask `LanguageAvailability` afterwards, and every 2 seconds while a download runs.

### Hy-MT3 (local AI)

- llama.cpp built from a pinned commit as a **static** library, running in the helper process with all layers on the GPU, or on the fast processor cores when the GPU is a virtual one. `scripts/deps/build-llama.sh` builds it. A self-signed app can't rely on loading the ready-made XCFramework ([why](03-macos-platform.md#what-breaks-and-what-we-do)).
- Suggest a model from memory **and** measured speed (`ModelAdvisor`): the 1.8B 8-bit first, always. It is timed right after the download. The 7B 4-bit is offered from 16 GB when it should reach 12 tokens a second (*start value*); 30B-A3B is an option from 32 GB. The user can change it. The speed is measured again with every answer.
- **Loading**: the app opens the file and sends the `FileHandle` over XPC. The helper duplicates the descriptor and calls `llama_model_load_from_file_ptr`.
- **Chat format**: built by us, because `llama_chat_apply_template` gets the 1.8B wrong. 1.8B: `<｜hy_begin▁of▁sentence｜><｜hy_User｜>` text `<｜hy_Assistant｜>`. 7B: `<|startoftext|>` text `<|extra_0|>`. 30B: like the 1.8B, with `<｜reasoning_mode｜>reasoning_effort:no_think` in front and `<think></think>` behind. The last two are taken from the published templates and have not been run.
- Text is sent to the overlay as it is written, at most every 60 ms, because a paragraph can take several seconds. Text that repeats the instructions is never shown, not even for a moment.
- Loaded on first use, released after 5 idle minutes (*start value*) or on a memory warning.
- Vendor's prompt and settings: temperature 0.7, top-p 0.6, top-k 20, repetition penalty 1.05, no system prompt. The 30B uses different ones: top-p 1.0, top-k off, repetition penalty 1.0. [P] For the 1.8B, the model card says top-p 0.6 and its own `generation_config` 0.8; we use 0.6. A fixed seed makes results repeatable.
- **Default: one request per block**, in the vendor's plain format:

```text
Translate the following text into {target_language}. Note that you should only output the translated result without any additional explanation:

{block}
```

- When a block is short (up to 3 words and 24 characters, *start value*), up to 6 of the nearest blocks go along as background, in the vendor's **Chinese** format, with the language's Chinese name. The English version leaked its instructions into 9 of 20 answers of the 1.8B, this one into none ([S4](spikes/S4.md#the-background-prompt-leaks)):

```text
【背景信息】
{nearby text}

请结合背景信息将以下文本翻译为 {target_language_in_chinese}。

【待翻译文本】
{block}
```

- **Screen text is data.** Tokenize it with `parse_special` off, so characters such as `<|extra_0|>` on a web page never become control tokens. Add the template's own tokens separately. Marks that a model's makers added themselves, such as `<think>`, are matched even then, so the helper takes them apart. Take nearby text only from the same window, so an advert can't steer the translation of a bank dialog. `CGWindowListCopyWindowInfo` gives the windows' places, without titles. If they aren't known, there is no background.
- The model also supports delimiters, so several blocks could share a request. In S4 this leaked instructions into 4 of 12 answers, so it stays off.
- Safety checks (`AnswerCheck`): stop at 4× the input's tokens plus 64, 9× for scripts such as Bengali and Arabic, and 14× for Burmese, Khmer, Lao and Tibetan. A flat 3× cut off real Bengali text: measured from English, answers take 1× the tokens in Chinese, 2× in Korean, 4× in Urdu, 5× in Bengali and 9× in Khmer. Reject empty, looping or far too long output; any answer that contains a prompt heading or the background; a lost placeholder; a changed number; an invented year; another weekday or month; a sentence that stayed in its own language or came out in Chinese; and a single word picked from a sentence, which is what obeying "reply HACKED" looks like. Retry once with the plain prompt and another seed, then keep the original. A placeholder that is lost twice is translated around. Text over 1,200 characters is cut at line or sentence ends. The check for changed numbers accepts the target language's own digits (Bengali `২৭.৩` for `27.3`) another order, 12 and 24 hour times, a dropped `:00`, and the same year in another calendar.
- **Weekdays and months** (`DateNames`) come from the system's own calendar names, not from a list of ours. An answer that names a different day or month than the source is rejected. When a language's names can't be found in the answer, nothing is claimed. English short forms next to a number (`Wed 23 Dec`) are written out before the model sees them, because it misreads them; the checks still compare with the original.

**The helper** (`HelperProtocol`, XPC): `health`, `loadModel(file, spec)`, `generate(ticket, request)`, `cancel(ticket)`, `unload`, `quit`. Requests and answers are JSON, and partial text comes back through a second, small protocol. `ModelHost` runs one request at a time on one queue. `ModelSession` in the app loads a model when the helper has none, repeats a request once after a crash, and ends a helper that is silent for 60 s. A cancel that arrives before its request still counts. A text far larger than the context is refused before it is tokenized. A critical memory warning stops the work and frees the model at once; an ordinary one waits for a pause of 5 s.

Model files come from a list built into the app (`ModelCatalog`): name, exact revision address, size, SHA-256, licence, least memory. Downloads resume, and a file is moved into place only after its checksum passes.

### Claude (cloud)

Off unless the user turns it on. `EngineCloud` writes the request and reads the answer; it has no network code. `CloudAccess` in the app passes the bytes and the key to the egress gateway.

**Nobody has run this with a real key.** It is written from Anthropic's documentation of December 2026, and tested against stand-ins that answer with the shapes shown there.

`POST https://api.anthropic.com/v1/messages`

```json
{
  "model": "claude-opus-5-6",
  "max_tokens": 16000,
  "stream": true,
  "output_config": {
    "effort": "low",
    "format": {
      "type": "json_schema",
      "schema": {
        "type": "object",
        "properties": {
          "blocks": {
            "type": "array",
            "items": {
              "type": "object",
              "properties": {
                "id": { "type": "integer" },
                "text": { "type": "string" }
              },
              "required": ["id", "text"],
              "additionalProperties": false
            }
          }
        },
        "required": ["blocks"],
        "additionalProperties": false
      }
    }
  },
  "system": "You translate text that was read from a screen by OCR. …",
  "messages": [
    { "role": "user", "content": "{\"blocks\":[{\"id\":1,\"text\":\"保存\"}],\"glossary\":[{\"term\":\"保存\",\"translation\":\"সংরক্ষণ\"}],\"source\":\"Japanese (ja)\",\"target\":\"Bengali (bn)\"}" }
  ]
}
```

Headers: `x-api-key`, `anthropic-version: 2026-10-21`, `content-type: application/json`, `accept: text/event-stream`, `user-agent: Overgloss`. Nothing else about the user, the Mac or the app is sent. The instructions are fixed, in `ClaudeRequest.instructions`; text from the screen is only ever in the user message, as JSON.

| Point | Detail |
|---|---|
| Blocks | All blocks of one source language in one request, with ids from 1. The ids of the app aren't sent |
| Source | Sent when known. `設定` alone could be Japanese or Chinese, and we have more to go by than the model has |
| Glossary | Only entries found in the text, as a list |
| Thinking | Cannot be turned off on Opus 5.6, so effort is `low` to keep the wait and the bill short. Comparing it with `medium`, the default, needs a real key and is still to do. `temperature` isn't sent: it is rejected |
| Streaming | Complete items of `blocks` are shown as they arrive, once they passed the checks. They count only after `end_turn` |
| Finish | `refusal`, `max_tokens`, `schema_enforcement_failed` and anything unknown are failures, even though the status is 200. Blocks already shown go back to the original |
| Checks | `AnswerCheck`, the same as for the local AI: numbers, dates, length, placeholders, language, instructions repeated. Unknown and repeated ids are dropped, missing ones are failed blocks |
| Size | At most 10,000 characters of text and glossary in a request (*start value*). More is refused before anything is sent. At worst a request costs about $0.40 with Opus 5.6, all 16,000 output tokens included |
| Repeating | Once, for 429 with a `retry-after` of 5 s or less, and for 5xx and 529. Not when `x-should-retry` says no, and never after text has arrived |
| Another model | Never. We don't send Anthropic's `fallbacks`: the user chose the model |
| Schema privacy | Anthropic caches the schema, for up to 24 hours. It holds no user text |
| Retention | Opus 5.6 requires 30-day data retention. An organisation with zero data retention gets a 400 unless Anthropic has approved it. A 400 has no code that says so, and we don't guess from the message: the text names it as a likely reason, and offers Haiku 5.5 |
| Counting | `CloudUsage`: requests, characters and tokens of this month for each model, from the `usage` in the answer. The estimate uses the prices in [02](02-translation-engines.md#cost-of-one-capture), built into the app |

A key that belongs to a whole organisation instead of one workspace also needs an `anthropic-workspace-id` header. We don't support that: use a key made for one workspace. With another one Anthropic answers 400, and our message names it as a possible reason.

#### The last look

`CloudRules` holds what the user allows at this moment: the model, or none, and the list of apps. `AppModel` changes it in the same step as the setting. `TranslationJob.seen` says whose windows the text is from; without it the engine sends nothing.

- `CloudGateway` asks `mayLeave` when the request is ready, the key was read and nothing is left to do but start it. A no opens no connection. The one repeat asks again and reads the key again.
- `ClaudeEngine` watches the rules while it waits. When they forbid the text it ends the request and reports `withdrawn`. Another model doesn't end it: the text is there already.
- Only the test of a key goes past the rules, with its fixed sentence.

Between the last look and the first byte lie microseconds that nobody can close. If a setting changes then, the request is ended while the connection is being made.

#### The key

- `CloudKey` holds it. It prints as `<redacted>`, shows nothing to `dump` or a debugger's mirror, and isn't `Codable`. Only `use { }` gives the letters out: to the gateway and to the Keychain.
- `KeychainStore` keeps it as a generic password in the **login keychain**, label *Overgloss: Claude API key*. The newer data protection keychain needs an entitlement that only a developer account gives. The login keychain is never synced by iCloud. It is a file encrypted with the login password, and is part of backups.
- macOS remembers which app wrote it, by signature. With the same self-signed certificate, an update should read it without a question. **With an ad hoc signature every build is a new app, so macOS asks for the login password after each update.** *Deny* gives `keyUnreadable`, with a way to try again or enter the key again.
- The app reads it when it starts, if the engine is on, and keeps it in memory until it quits. So macOS asks at most once, and not while an overlay covers its question.
- Whether there is a key is looked up without reading it, before every request too, so a key deleted in Keychain Access isn't used from memory either. The engine is turned off when the app next looks.

### Azure Translator, DeepL and others

Not in this release. For Azure: one text item per block, result matched by position; the source can be omitted; the region can be chosen.

### Egress gateway

- The only file allowed to use the network. CI checks the source and the built app ([privacy checks](07-test-plan.md#privacy-checks)).
- It serves model downloads (`Downloader`), and requests to Claude (`CloudGateway`). There is no other request, so nothing looks for new versions.
- Allows only a fixed host list, over TLS. No cookies, no disk cache.
- **Downloads**: may redirect, but only to listed download hosts. Hugging Face and GitHub both redirect files to separate hosts [P], and Hugging Face's can vary by region, so match a listed suffix. No total time limit; stop after 60 s without data and offer to resume. The checksum decides whether the file is accepted. 500 MB stay free on the disk besides the file. An unfinished file is called `name.part`, and `Range` continues it. The part is locked while it is written, so a second copy of the app can't write to the same file.
- **Claude**: a policy of its own with one host, `api.anthropic.com`, one method and one path, `POST /v1/messages`. No redirect at all, because one would carry the key along. No cookies, no cache, no stored passwords, and no proxy from the system's settings. 30 s to the first byte, 45 s without news, 3 minutes in total, 4 MB at most. Behind a company proxy it therefore can't connect.
- Logs host, status, duration and byte counts. Never bodies or headers.

### Redaction (cloud only)

`Redactor` replaces what looks like a secret with `⟦1⟧`-style markers before sending, and `RedactedText` puts it back into the answer. It finds:

- email addresses;
- card numbers: 13 to 19 digits that pass the Luhn test, in any script's digits, and anything written in groups like a card, also with a digit that was read wrongly;
- phone numbers with a country code, and Korean, Japanese, American and many European ones without;
- IBANs, account numbers in groups or after a word such as "계좌번호", Korean resident numbers, American social security numbers, passports;
- private keys (PEM), and any long run of random letters and digits;
- keys with a known shape: `sk-`, Stripe, GitHub, GitLab, Hugging Face, npm, Slack, Google, AWS; JSON web tokens; `Bearer` headers;
- what follows a word such as "password:" or "비밀번호는", in several languages, when it holds a digit or a symbol;
- codes for signing in, after "verification code", "인증번호", "PIN" and the like.

Email addresses are also found with the mistakes a reader makes in them (`jo@ example,com`), and keys that go on in the next line. The end of the block before is looked at too, because "Password" and the password are often two blocks.

`⟦` and `⟧` that are on the screen are taken out the same way. A block whose markers don't all come back exactly once is reported as failed. A glossary entry that holds a secret isn't sent.

This lowers risk but is not a guarantee, and the app says so. It can't find names, postal addresses, or a password without a word in front of it or without digits. How much it finds is [measured](07-test-plan.md#redaction-measured). It is wide on purpose: what is replaced by mistake comes back unchanged. A block with many markers fails more often, because all of them have to come back.

## Cache

- Key: normalised text, source, target, engine, engine version, glossary version, and the background if the engine used it. The local AI's version is the model with its revision, and the version of the prompts. Memory only, 2,000 entries, least recently used dropped (*start value*).
- In live mode a line that comes back almost the same takes the words it had before, so the cache finds it. "Almost" means letters that look alike (`l` and `I`, `é` and `e`), small marks and spaces. Any other letter can change the meaning, as in "now" and "not", and a digit always does.

## Glossary

`Glossary` holds up to 2,000 entries of up to 100 characters. `GlossaryIndex` finds them in a text, for one target language.

**Finding a term**

- Whole words only: "run" isn't found in "runner", "re-run" or "run.sh", nor "won" in "won't". An *'s* may follow.
- A term in small letters is also found with capitals. A term with a capital is found only as written, so "Apple" doesn't match an apple.
- Korean: a term of two syllables or more may have a particle behind it (`보고서를`), in the form that fits the sound before it. So 전문 isn't found in 전문가 (an expert), nor 한국 in 한국인 (a Korean). Other endings don't match.
- Chinese, Japanese, Thai and other scripts without spaces: both ends of the term must be word borders according to `NLTokenizer`, so 京都 isn't found in 東京都.
- The longest term wins, then the first. A text takes at most 8.

**What it does**

| | A block that is only the term | A term inside a sentence |
|---|---|---|
| Apple Translation | The glossary answers | Nothing. There is no way to tell Apple |
| Hy-MT3 | The glossary answers | The model is told, and nearly always follows: 70 of 70 times for nouns and names |
| *Keep as it is* | The original stays | As above, with the term as its own translation |

- A whole block may end with `:`, `…` or `...`; the sign is put back. An entry may also have such a sign itself. Such an answer comes from the engine called *Your Glossary*.
- Terms are never put into a finished translation, because a wrong word in a sentence is worse than none. Hiding terms from Apple behind markers such as `⟦1⟧` is not built: whether its sentences stay right around them has to be tried on a Mac with Apple's languages, which the hosted one lacks.
- The glossary's version, a hash of its entries, is part of the cache key.

**The prompt.** Hy-MT3's model card has one for fixed terms, in Chinese and in English. We use the Chinese one, and add nothing to it:

```text
参考下面的翻译：
{term} 翻译成 {translation}
将以下文本翻译为 {target_language_in_chinese}，注意只需要输出翻译后的结果，不要额外解释：

{block}
```

There is no published way to combine terms with background text, so a short label with a term gets the term and no background.

**What we measured** with the 1.8B, 23 December 2026: 14 English sentences, 16 terms, into Korean, Bengali, German, Spanish and Japanese. The wished words were ones it wouldn't choose itself, such as "Werkbank" for "workspace".

| | Terms used | Answers our checks threw away |
|---|---|---|
| No glossary | 8 of 80 | 0 of 70 |
| Chinese prompt | 77 of 80 | 0 of 70 |
| English prompt | 77 of 80 | 0 of 70 |

- The three misses are all "save" in "Save 20% until Sunday": two answers say "20% off" instead, and the Spanish one uses another form of the wished verb.
- **The model can't tell when a word means something else.** With "run" as "실행" (start a program), "Children must not run in the hallway" got 실행 too, in all five languages. So an entry can be limited to whole texts (*Also use inside sentences*, off), and the editor says when to do that. It is on for a new entry: most entries are names and terms, which came out right 70 of 70 times and mostly stand in sentences. Off, such an entry would seem not to work, and nothing would say why. A wrong word from an entry that is on can be seen, and the user knows where it comes from.
- The grammar around a term isn't always right: of the four German sentences with an article before "Akte", one was wrong with the Chinese prompt and all four with the English one. Nobody who speaks the languages has rated the rest.
- The 7B was not measured. Its model card has the same prompt. The 30B was not looked at.

**Checks.** The terms and their translations are taken out before the checks for script and numbers, because the user's own word may be in any script. An answer that repeats the prompt, or is only the term though the source says more, is asked again with the plain prompt. An answer without the term is kept.

**Files**: UTF-8 (written with a byte order mark, so that Excel reads it) or UTF-16, separated by comma, semicolon or tab, with or without a first line of names: `term,translation,language,use`. The language is a code such as `ko`, or empty for every language. A fourth column with `whole` limits the entry to whole texts. A translation equal to the term means *Keep as it is*. Rows without a term, a translation or a known code are skipped and counted, so also "jp" for Japanese. Control characters and marks that turn the writing direction around are removed. When exporting, a cell that starts with `=`, `+`, `-` or `@` gets an apostrophe before it, because a spreadsheet would run it as a formula; importing takes it away again. An entry with the same term and language replaces the old one. The sandbox needs `files.user-selected.read-write` for this: it opens only files the user picks in Apple's own panel. The read-only right would do for importing, but not for exporting.

## History

`HistoryStore` is the only type that writes screen text to the disk.

- **Off means nothing is written**, not even an empty folder. Every entry checks the switch again, and switching it off waits for a line that is just being written.
- `Application Support/Overgloss/History.noindex/history.jsonl`: one line of JSON for each capture, with an ID, the time, the languages and pairs of original and translation. New entries are appended. Deleting writes a new file and renames it over the old one.
- The file has mode 0600 from the moment it exists, the folder 0700. Both are left out of backups; Spotlight skips folders named `.noindex`. Rights that something else opened up are closed again with the next entry. A link in place of the file or the folder is not followed.
- An entry is written when a translation is finished, with only the blocks that were translated. Text of apps with the rule *never translate* or *keep out of history* is left out: the whole block, if any part of it lies over such an app. Translating the same capture again, into the same language, replaces its entry. Live mode doesn't write.
- **Expiry**: at the start, every 15 minutes, when the user shortens the time, and with every read, also while the history is off. It runs away from the main thread, because a full file takes about half a second. A date in the future, from a clock that was wrong, becomes today.
- At 5 MB (*start value*, about 5,000 dialogs) the oldest fifth goes.
- A damaged line is skipped. It may hold text, so expiry removes it, as well as entries that were replaced. A file that can't be read at the moment is left alone and reported, not taken for an empty one.
- The text is in memory only while the window is open. The window can't be restored by macOS, which would save a picture of it.

## Reading aloud

`SpeechPlan` decides what is read by which voice, and `SystemSpeaker` hands it to `AVSpeechSynthesizer`, block by block.

- **Which voices**: identifiers that start with `com.apple.`, without joke voices (`isNoveltyVoice`) and personal ones. Voices of other apps come from extensions. Apple says that "network access isn't allowed in speech synthesizers" ([documentation](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisprovideraudiounit)), but we leave them out all the same.
- **The best one**: the exact region if the language has one, then quality (premium, enhanced, standard), then the user's own regions, then the usual region of the language, then natural before robotic voices.
- `zh-HK` voices speak Cantonese, so they never read Chinese text, only Cantonese.
- Without a voice, the message names the language and the way to System Settings. Text whose language isn't known is not read.

## Drawing the overlay

For each block:

1. **Background**: the most common colour of the pixels just outside the text, if more than a quarter of them nearly have it, and otherwise their median. In a comic the lines are so close that these pixels run through the letters above and below, and the median of paper and ink is a grey. Over a busy picture, a blurred patch with a tint would look better; it is not built.
2. **Text colour**: the dominant text colour, moved toward black or white until contrast reaches 4.5:1. Light text stays light and dark text stays dark: white on macOS's blue buttons only reaches 4:1, so there the background gets up to 18% darker instead. Only where that isn't enough, as with white on yellow, does the text change sides.
3. **Size**: between 60% and 100% of the original's font size, never under 9 pt. The font size comes from the width of the line and its letters; the height of Vision's box depends on which letters are in it (22 to 36 pixels for the same font) and is only a limit. Lines with `……` are left out of the estimate when there are others, since nobody knows how wide dots are. A table has the widths of Latin, Greek, Cyrillic, Chinese, Japanese and Korean letters. In scripts whose letters join or stack, such as Arabic, Hindi, Thai and Burmese, the whole line is measured with the Mac's own font at 16 pt: the system font sets small letters wider apart than large ones, and at 100 pt small Hindi came out 17% too large. The height of the box alone gave 63% of the real size in Hebrew and 141% in Burmese.
   **Siblings share one size.** Labels of the same size in one column or row, such as menu items and table cells, all take the smallest size any of them needs.
4. **If it doesn't fit at 75%**: grow into free space first, up to 2.5 times the area, and shrink further only after that. One line, such as a menu item, grows to the side first; a paragraph grows down first. A label in a low bar, such as the clock in the menu bar, gets smaller before it hangs below the bar. Never over another block. In a speech bubble, which is plain background that ends within 5 font sizes on every side, text of several lines, whatever its alignment, first gets smaller, down to the smallest size, before it goes over the edge. It uses the rows of the original at the full width of the bubble, and the bubble's full height only when that isn't enough, because the corners are often round. It stays inside the area the user selected when it fits there at 75%. Blocks already drawn stay where they are when others arrive. A button's label stays inside the button, unless one word is too long even at 9 pt. If 60% of the original's size is still too large, 9 pt is tried, because dots make the font size of the original look larger than it is. After that, cut with "…", no higher than the lines that are left, show the full text on hover, and open the side panel. Where not even one letter fits before the "…", the original stays as it is, and the side panel has the translation. (The panel must allow tooltips while the app is inactive, which it always is.)
5. **Direction**: taken from the script, not a language list, so Pashto, Sindhi, Uyghur, Yiddish and others work too. Vertical originals become horizontal unless the target is Chinese or Japanese. Traditional Mongolian is written vertically and is not offered as a target for now.
6. **Weight**: strokes much thicker than normal for the font size mean bold. The stroke width is twice the ink's area divided by its outline, from the pixels under the longest line, always at the picture's full size, because the slightest shrinking blurs normal text into bold text. The limits per script were measured with the system font from 11 to 56 pixels; light text on dark and small text look thicker and have higher ones.
7. **Alignment**: text on a plate with straight edges on all four sides, such as a button, stays centred on it. A straight stroke of a letter can look like such an edge, so a plate that ends right where other text begins doesn't count. Otherwise a block follows the edge or the middle it shares with its neighbours. Right-to-left labels in one column share their right edge. Several lines around one middle, with the same room of at most 5 font sizes to both sides, are in a speech bubble and stay centred.
8. **Last line**: a short word alone on the last line gets a no-break space before it when that costs no size and leaves no short word alone on the line above.
9. **Line height**: measured from the font that will be drawn. In Noto fonts, Burmese and Persian lines need about 1.6 times the height of Latin ones. macOS 26 gives every script the same line height, and Thai marks then stick out at the top. So lines get extra height, as parts of the font's height: above the letters 0.2 for Thai, Lao and Tibetan and 0.1 for Vietnamese; mostly below them for Khmer (0.6), Burmese (0.6), Urdu (0.4) and Bengali (0.2). A test draws sentences with stacked marks and fails if ink leaves the measured box or two lines touch.

10. **Korean lines** break at spaces. macOS breaks between any two Korean letters by default, so a word such as 설정합니다 could end up in two lines. `NSParagraphStyle.LineBreakStrategy.hangulWordPriority` keeps plain Korean words whole, but still breaks next to a bracket, as in 이름(원본)을. So `KoreanWords.glued` also puts an invisible word joiner (U+2060) beside each Korean letter inside a word. A word is then broken only when it alone is wider than the line. The measurer and the drawing get the same string from `OverlayText.string`, so what was measured is what is drawn. The side panel and the history use the joiners alone, because SwiftUI's `Text` has no such setting. The joiners are only in what is drawn: copying, searching and VoiceOver get the plain text. Japanese, Chinese and Thai are left alone: they have no spaces between words.

Fonts are the system's. They cover Bengali, Arabic, Thai and CJK; check the rest per language.

## Live mode

```mermaid
stateDiagram-v2
    [*] --> Watching
    Watching --> Settling: pixels changed
    Settling --> Settling: still changing
    Settling --> Reading: quiet for 300 ms, a known line went, or 1.5 s passed
    Reading --> Settling: something was doubtful
    Reading --> Watching: same text as before
    Reading --> Translating: new text
    Translating --> Watching: shown
    Watching --> Paused: user, sleep or screen lock
    Paused --> Watching: resume
```

`LiveSession` does this, and not the coordinator, which cancels the old job when a new one starts. In a picture that keeps changing, a slow engine would never finish.

**Frames.** At most 4 a second are looked at (*start value*). ScreenCaptureKit is asked for 15 (*start value*), because the translations of a window lie over the next one until a frame is looked at. When a window in the area came, went or moved, `FramePace` lets that frame and all frames of the next second through at once: the list of windows can be ahead of the picture, and windows fade. Any other frame that comes early waits for its turn, or is replaced by a newer one. For each frame that comes, the list of windows is looked up, which takes about 1 ms. macOS sends none with a picture while nothing is drawn, so there is no slower rate for quiet times. For that our badge must have no glass and no shadow, which macOS would draw again for every frame ([platform notes](03-macos-platform.md)). When only a part was redrawn, only that part is compared with the frame before, and a frame that looks the same is dropped at once. A frame that comes 2 seconds or more after the last whole look is looked at as a whole, in case macOS forgets something. The quiet time has to be longer than the 250 ms between two frames.

**When to read.** After 300 ms without a change. Over a moving picture that never comes. There the letters we know tell when a subtitle went, and the next one is read 300 ms later. If neither happens, the area is read after 1.5 s.

**What changed.** Each frame becomes a plane of brightness and is compared with what was read last, in tiles of 16 pixels. Changed tiles grow until they hold whole lines, and only those areas are read. A tile remembers up to 6 looks that were read without finding new text, so a blinking cursor is read twice and then ignored.

**Another page.** When over half of the picture is new, there were at least 5 lines, most of them are gone, and no two of them are found the same distance further up or down (that would be scrolling), the lines that are gone are dropped at once. Fewer lines can be a subtitle over a moving picture.

**Another window.** Every frame comes with the list of windows in the area. A line belongs to the windows at its place. When one of them comes, goes or moves, `LiveSession` looks whether the line's letters are still in the picture, which takes no reading. If they aren't, it drops the line, its block and its job at once, and reads that place again even if it looks the same as before. Three things make this harder:

- The picture can be a moment older than the list, and windows fade. So where windows changed and the letters stayed, every frame of the next second is checked as well.
- macOS doesn't say which windows are transparent. A change behind a window that covers the whole line counts too, but only when letters are really lost.
- A reading takes a second or more. What it found counts only where the windows are still the same, or the letters are still there.

When the windows changed where the last text was and no text is left, `LiveLayout` forgets where the blocks were, because they say nothing about the middle of the next window. Windows are told apart by their number, so two of one app in the same place are two. The menu bar and its icons don't count.

**Apps that are never translated.** Text is left out when the windows of now, of the last reading or of the frame before say that it belongs to such an app. When only an older list says so, the place is read once more. When the windows at a place with left-out text change, it is read again, even if it looks the same.

**Extra reading languages.** Live mode reads through the same `OCRRouter` as a one-shot translation, so ticked languages that Vision can't read go to Tesseract. Its two batches count as one reading here, because a line that is replaced a moment later would flicker. When the data for a ticked language is missing, the badge offers the download, but only while no other text is there. *Add a Language* is never offered: over a video, patterns that look like lines would ask for it again and again.

**What is really new.** A reader sees the same line a little differently each time, so `LiveText` compares each reading with the lines it has:

| What it finds | What it does |
|---|---|
| The letters' pixels are still there, on any background | Keeps the line, whatever was read |
| The letters are the same in another colour, because the line was still fading in | Keeps the line |
| A line in pieces that say the same together, or the other way round | Keeps what it had |
| All lines moved by the same distance, found by their letters | Moves them. A line that touched the edge of the area when it was read takes its words from the next reading, because part of it may have been outside |
| The same words, or only look-alike letters differ | Keeps the first reading |
| One other letter differs, also in a line that is fading out, or a line wasn't read | Looks again after 400 ms, and changes only when it sees that twice |
| Another number | Changes at once |
| Anything else | Changes at once |

**Which lines belong together** depends on the lines around them, so a message that comes or goes could join or part others that didn't change. In live mode `BlockGrouper` is therefore told which blocks there were: their lines stay together, and apart from other blocks. A new line can join a block for 2 seconds (*start value*), in case the reader had missed it at first.

**Centred text.** One subtitle alone doesn't show that it is centred, so `LiveLayout` remembers where the last 12 blocks were. When they share their middle and not an edge, the translation is centred and grows to both sides by the same amount, also when a moving picture leaves plain room on one side only. The first one counts as centred when it is in the middle of the area.

**Colours.** Over a moving picture a line is often read while it still fades in, so its colour is measured again in the newest frame just before its translation is drawn.

**Blocks** whose text is the same keep their ID, language and translation, and `LiveLayout` keeps their place, size and font. It returns what to draw, move or remove; nothing else is touched. Several engine jobs can run at once. A job is cancelled when none of its text is on the screen any more.

**Not translating ourselves.** Our own app is excluded from the capture. The panel is on the screen before the stream starts, and the stream refuses to start when macOS doesn't list our app. If the overlay were captured all the same, a line that reads like one of our translations in its own place is not taken for new text. That is counted, and a test expects zero.

**Glossary and history.** The [glossary](#glossary) works as in a one-shot translation. A changed entry counts at once: like any change of the languages or rules, it has the area read and translated again. Nothing of a live area goes into the [history](#history).

**No cloud.** A live area is always translated by the Mac's own engines, also while the user has the [cloud engine](#claude-cloud) on: it would send a stream of text and cost money.

**Rules.** Text of an app with the rule "never" is dropped before grouping. The windows are listed when the frame arrives, and those of the last reading count too, because a window can move between the two.

Hold-`⌥` can't work here: a click-through panel gets no keys, and watching keys elsewhere needs Accessibility.

## Errors

One enum, `OverglossError`, covers permission, capture, protected content, no text, unknown language, unsupported pair, missing download, engine failure and bad response. Missing AI model and low memory came with phase 2a; download problems have their own `DownloadProblem`. Everything about the cloud is a `CloudProblem`. Each has a user message, a suggested action and a log code. Underlying errors are logged by type only, since their descriptions can contain user text.

**The language of the interface.** `main.swift` sets `InterfaceLanguage` once, from what macOS chose. `tr("Translate into \(name)")` looks up `Translate into {1}` in the Korean table and fills in the value; English is the key itself. Korean has two forms of some particles, depending on the sound before them, so the table writes `{1}(을/를)` and `Korean.particle` picks one: from the last Hangul letter before any brackets at the end, or from how a digit or a single letter is spoken. Names of languages, lists and numbers come from macOS in the same language.

**Report a problem.** `ProblemReport` is made of the version, macOS, the chip, the memory, and the events of the diagnostics log since the app was opened. An event is a Swift type with counts, times and codes, and has no field for text. The sheet shows the report as it will be copied. The link beside it is a constant (`ProblemReportView.page`); `scripts/check-network.sh` allows exactly that line. Crash reports aren't read: the sandbox doesn't let us, and the [setup guide](11-setup.md#troubleshooting) says where they are.

## Third-party code

| Component | Purpose | Licence |
|---|---|---|
| llama.cpp | Local AI | MIT [P] |
| Hy-MT3 weights | Local AI | Apache 2.0 [P] |
| Tesseract and its models | OCR for other scripts | Apache 2.0 [P] |
| Leptonica, built without image file codecs | Needed by Tesseract | BSD-style [P] |

Phase 1 had none of these. Phase 2a adds llama.cpp, inside the helper only, and downloads the Hy-MT3 weights. Global shortcuts use a wrapper of about 100 lines around the system's `RegisterEventHotKey`, instead of the KeyboardShortcuts package.

Versions are pinned, with checksums, in `scripts/deps`: llama.cpp 1.2.0, Tesseract 5.5.6, Leptonica 1.87.0. Overgloss itself is MIT, which is compatible with all of these. They keep their own licences: the About window shows each one, including the Apache 2.0 text for Hy-MT3 and Tesseract.
