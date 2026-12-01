# NL Lens — working context

An iOS app that translates Dutch app screens to English. Read `README.md` for
what it does and how it is set up; this file is about working on the code.

## Immediate state

**`Sources/NLLensCore` is verified. `App/` has never been compiled.**

The whole thing was written in a Linux container with no iOS SDK. The core is
a plain Swift package, so it was compiled and tested there (96 tests, no
warnings). Everything under `App/` — Vision, App Intents, SwiftUI, UIKit —
could only be parsed and hand-audited. It has never been through a
type-checker and has never run on a device.

**So the first job on a Mac is getting `App/` to compile.** Expect real errors.
That is anticipated, not a sign something is deeply wrong.

## Verify

Compile the app without needing a device, a team, or signing:

```bash
xcodebuild -project NLLens.xcodeproj -scheme NLLens \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

That is the fastest loop for shaking out compile errors — use it, not a device
build, until it passes. Then:

```bash
swift test    # core, 96 tests, must stay green
```

Only after both pass is a device build worth attempting.

## Where errors are most likely

In rough order of probability:

1. **App Intents.** `IntentFile.data` access, `@Parameter` with
   `supportedContentTypes`, `AppShortcutsProvider` phrase syntax, and
   `IntentDescription(_:categoryName:)`. These shift between SDK versions.
2. **`OnDeviceTranslation.swift`** — the iOS 18 `TranslationSession` batch API
   (`TranslationSession.Request`, `session.translate(batch:)`,
   `response.clientIdentifier`). Least certain code in the project.
3. **SwiftUI availability/API drift** in the four views.

## Things that look like bugs but are not

Do not "correct" these — each was verified against the live Nebius API and
each has a test pinning it:

- **Nebius returns errors as `{"detail": "..."}`**, not OpenAI's
  `{"error": {"message": ...}}`. `NebiusClient.errorMessage(from:)` reads
  `detail` first on purpose. Changing it to the OpenAI shape makes every
  failure show a blank reason.
- **A JSON Schema goes directly under `json_schema`**, not inside OpenAI's
  newer `{name, strict, schema}` wrapper. See `WireShapeTests`.
- **`usesLanguageCorrection = false` with `recognitionLanguages = ["en-US"]`**
  in `VisionOCR`. Vision does not support Dutch. The glyph recognizer handles
  Latin script fine; it is the language-correction pass that mangles Dutch
  words. The LLM repairs the remaining noise. Turning correction back on makes
  output worse, not better.
- **No App Group entitlement.** Deliberate — an unprovisioned entitlement is
  the most common reason a personal build fails to sign, and the cache falls
  back to Application Support without one. Do not add one unless an extension
  actually needs shared storage.
- **`NLLensSnippetView` is one type with a `Content` enum** rather than four
  view structs. App Intents declare their snippet as an opaque `some View`, so
  every branch of `perform()` must return the *same* concrete type. Splitting
  it back into separate views will not compile.

## Two presentation modes

`TranslateScreenshotIntent` (`openAppWhenRun = false`) returns a Shortcuts
snippet and never leaves the Dutch app. `TranslateFullScreenIntent`
(`openAppWhenRun = true`) brings the app forward and hands the result to
`OverlayViewerView` via `OverlayPresenter`.

Both exist because a snippet **cannot** be made full screen — it is a
system-sized sheet, and capping or uncapping its contents does not change
that. Do not try to "fix" the card by making it bigger; the full-size path is
the answer, and the cost is that the app comes forward.

`OverlayPresenter` is deliberately not a `@MainActor` type — that would make
reading `.shared` from a `View` property initializer an isolation question.
Its mutating methods carry the isolation instead.

## Reading mode and stitching

`OverlayViewerView` has two modes. Image mode draws the rendered overlay;
reading mode (`ReadingModeView`) reflows the same blocks as text. Neither is
the default everywhere — a screen of controls needs the overlay, a screen of
prose needs text — so multi-capture documents open in reading mode and single
captures in image mode.

`ScreenStitching` joins captures taken while scrolling. Consecutive captures
overlap because people scroll less than a full screen on purpose; it finds the
longest run where the end of one matches the start of the next and drops the
repeat. **Bounding boxes in a stitched document are not in one coordinate
space** — each was normalized against its own capture — so a stitched document
must never be handed to `OverlayRenderer`. `Snapshot.isMultiScreen` is the
guard.

`TypographyHints` recovers headings from box height relative to the document
median, because the recognizer reports no font size and reading mode would
otherwise flatten every long page into undifferentiated text. The ratios are
relative on purpose: absolute heights vary with device and capture scale.

## All translate actions open the app

"Translate Screen", "Translate Screen (Full Size)" and "Translate Long Screen"
all set `openAppWhenRun = true` and present `OverlayViewerView`. The first two
are deliberate duplicates sharing `FullScreenTranslationRun`: renaming or
removing an action breaks any shortcut already bound to it, and a shortcut that
silently stops working is worse than a spare row in the Shortcuts picker.

"Translate Screen" used to return a Shortcuts snippet, so that the Dutch app
was never left. Do not restore that: a snippet is a system-sized card with a
Done button and **cannot** fill the display, so the most obviously-named action
was quietly giving the worst presentation. Snippets remain right for Explain
and Write in Dutch, which are short answers rather than a screen to read.

## Capture paths

Three ways in, deliberately:

- **Share sheet** — `CFBundleDocumentTypes` declares the app an image viewer,
  so it appears in the share sheet; `IncomingImageCoordinator` handles the
  `onOpenURL`. Zero setup, which makes it the right first experience. It is
  **not** a share extension on purpose: an extension needs an App Group, and
  App Groups need a paid developer account.
- **Back Tap → Shortcuts → App Intent** — fastest, but needs configuring.
- **In-app Photos picker** — for testing and for screenshots already taken.

**Every capture path ends in `OverlayViewerView`**, via `OverlayPresenter`:
the two intents, the share sheet, the in-app Photos picker and the on-device
fallback. The modes — image, text, explain, ask — live only in that viewer, so
a path that renders inline instead silently loses all of them. The Photos
picker did exactly that, and chat was unreachable for anything you picked.

Multiple shared images are coalesced over a 400 ms window before processing.
Without that, three shared screenshots start three translations that each
overwrite the last, instead of one stitched document.

Both foregrounding intents raise a progress indicator *before* doing any work.
`openAppWhenRun` brings the app forward first, so without it the app shows a
blank tab for the seconds the translation takes — which reads as a Back Tap
that never registered, and gets tapped again. Every early return in those
intents must clear it.

## Explanations decode leniently

`ScreenExplanation` has a hand-written `init(from:)` because vision models
drift from the requested schema far more than text models do: a lone action
arrives as a bare string, lists arrive as objects with a `text` key, empty
sections are omitted rather than sent as `[]`. Synthesized decoding throws on
all of those and the user sees an error for a usable reply. `encode(to:)` is
explicit because the alternate-spelling `CodingKeys` cases stop Swift
synthesizing one.

## The full-bleed image is deliberate, not redundant

`OverlayViewerView.imageLayer` reads bounds from a `GeometryReader` that
ignores the safe area and frames the image to them explicitly. That looks like
something a tidy-up would replace with a plain `.scaledToFit()`. It is not.

`scaledToFit` sizes to the *proposed* size, and inside a presented cover the
proposal is already inset by the safe area — so the capture lands in about 759
of the 852 points an iPhone 14 Pro has, with black bands top and bottom.
`.ignoresSafeArea()` applied afterwards extends where the view may draw but
never re-proposes a larger size, so it does not fix it.

The whole point of image mode is that it reads as the screen you were just on.
Letterboxing breaks that, so: explicit frame, `scaledToFill`, and chrome that
fades after a moment rather than parking on top of the picture.

## Losing content is the failure that matters

It is silent: a reader cannot tell a dropped sentence from one that was never
on screen. Four things guard against it, and none should be tightened without
a reason better than tidiness.

- **`VisionOCR.minimumConfidence` is 0.** Language correction is off because
  it mangles Dutch, so the recognizer reads Dutch with no lexicon behind it and
  reports low confidence for text it got *right*. A 0.3 floor was silently
  discarding correct Dutch before the model saw it. The model repairs noise; it
  cannot recover a line that never arrived.
- **Groups are capped** in lines and characters. Uncapped, a page of prose
  merges into one block, rides on one translation unit, and a model handed one
  very long string paraphrases rather than renders it.
- **`batchSize` is 20, not 40.** The output is the binding constraint — every
  run returns repaired Dutch *and* English — so a large batch truncates
  mid-array and the request is wasted.
- **Omitted ids are re-requested once.** Models drop entries from long lists.
  Without the retry those runs render as untranslated Dutch.

`CompletenessTests` and `BlockGroupingCapTests` pin all of this.

## The app is built on a design system

`App/Design/Theme.swift` holds spacing, radii, palette, type and motion. Views
draw from it rather than reaching for literals — a view with a bare `16` in it
is one that will drift. `LabeledSection`, `cardSurface`, `pill` and
`floatingControl` are the shared building blocks; prefer them to re-rolling the
same padding-and-material stack.

Note `LabeledSection` is not called `Section`: SwiftUI has one, used throughout
`Form` and `List`, and a same-named type in this module shadows it everywhere.

## Chat, terms, risk and the archive

- `ScreenConversation` keeps the screen in the **system message**, never the
  turns. A vision model reads the screenshot once; every turn after is
  text-only. Do not "simplify" this by re-sending the image per turn.
- `DutchTermIndex` matches on **word runs, not substrings** — Dutch compounds
  put "borg" inside "borgstelling". Meanings carry no amounts: they change
  yearly, and `testMeaningsCarryNoHardCodedAmounts` enforces it.
- `RiskAssessment.Level.parse` resolves unknown words to `.caution`, never
  `.fine`. An unrecognised answer is not evidence of safety. A failed check
  shows nothing rather than implying the screen is clean.
- Chat redacts the screen text, the visual reading and every message under one
  shared namespace, so one IBAN is one placeholder rather than two accounts.
- The archive files a screen on **arrival** in the viewer, not on exit, so it
  survives the app being killed mid-read. Reopening from History passes
  `archivable: false` so revisiting does not file a duplicate. Its encoder and
  decoder both use `.iso8601` — mismatched strategies write fine and read back
  empty.

## Overlay rendering has three traps

All three were found by comparing a rendered screen against the original, not
by reading the code.

- **Never truncate.** `LayoutFitting` approximates character width, and the
  real font is usually wider, so its answer overflows the box. With a
  truncating paragraph style that came out as "…" and the reader lost the end
  of a sentence without being able to tell. `draw` now takes the estimate as an
  upper bound and shrinks against real `boundingRect` measurement, wraps rather
  than truncates, and allows a modest overflow before clipping.
- **Dominant colour, not mean.** A bright green header with black lettering
  averages to murky dark green, so the fill reads as a stain and the contrast
  rule then puts white text on it. Background pixels outnumber glyph pixels, so
  the modal bucket of a small sampled grid is the background.
- **A group's box must not enclose an outsider.** On a label/value screen the
  labels stack in a left column and read exactly like a paragraph. Merging them
  with the footnote below produced a band spanning the whole row — which then
  painted over the amounts on the right and erased them.
  `wouldSwallowOutsider` is the guard, and a line ending in `:` is treated as a
  complete label that does not absorb the next line.
- **Sizes are harmonised, not chosen per box.** Each run fitted alone comes out
  at whatever size its particular English needed, so rows that were identical
  on the original screen end up visibly different. `LayoutFitting.harmonize`
  bins runs by original height and gives each bin the smallest size any member
  needed.
- **Background is sampled beside a run, not under it.** A large bold heading
  fills its box with glyphs, so the ink outnumbers the ground and the dominant
  colour comes back as the *letters* — a green header gets a black patch with
  white text. The strips above and below a line are the surface it sits on.
- **Grouping steps over asides.** A block that does not belong used to close
  the group. An icon in the margin, sitting vertically between two lines of a
  wrapped date, therefore split it — and the second line stayed on screen
  untranslated beside its own translation. Narrow, off-column blocks are now
  set aside and kept as their own block; a wide one still starts a new group.

## Web search

`TavilyClient` looks questions up before the model answers, not after. Rates,
thresholds and prices change yearly, and a remembered figure stated
confidently is the most damaging thing this app can produce.

- **Bearer header, never a body `api_key`.** Tavily deprecated the body form
  and newer keys reject it — which surfaces as a bare auth error with nothing
  pointing at the cause.
- The query is **redacted first**, then placeholder tokens are stripped:
  `[[R1]]` means nothing to a search engine and would skew the results.
- A failed search **never blocks the answer**, but it is not silent either.
  The first version swallowed the outcome, and a model politely explaining that
  it cannot search is indistinguishable from a search that ran and found
  nothing. `SearchStatus` is what tells them apart, and the note surfaces in
  chat.
- The globe in the composer forces a lookup for one question, then resets —
  a decision about the question, not a mode you forget is on.
- No key means no `TavilyClient`, which is what turns the step off.
- **The key is normalised on the way in, not demanded of the user.** Tavily
  hands out an MCP URL with the key embedded (`?tavilyApiKey=tvly-...`), so
  that URL is what gets copied and pasted into Settings. Sending it as the
  credential returns `Unauthorized: missing or invalid API key`, which reads
  as a bad key rather than the wrong *kind* of value — confirmed against the
  live endpoint: bare key 200, whole URL 401, quoted key 401, key with a
  trailing space 200. `normalizeKey` pulls the key out of a URL and strips
  quotes, so either form works; `looksLikeKey` lets Settings say so at save
  time instead of leaving it to fail at the first question.
- **Tavily's 401 carries no diagnosis, so the app must not invent one.**
  Verified against the live endpoint: a rotated key, a mistyped key, a key
  from another account, a key wrapped in quotes and *no Authorization header
  at all* every return `401 {"detail":{"error":"Unauthorized: missing or
  invalid API key."}}` — byte for byte identical. An earlier message asserted
  the MCP URL had been pasted and sent a user to re-check something already
  correct. The message now names no cause and points at `check()`, which runs
  a real request and is the only thing that can tell these apart.
- **432 and 433 are not key failures.** They are the plan limit and the
  pay-as-you-go ceiling: the key is valid and the account is out. Folding them
  into a generic server error hides the one fact that explains the failure.
- **The saved key is shown masked in Settings.** The field is empty on every
  launch, so there was no way to see which key was actually stored — and a
  rotated key fails exactly like a wrong one. `preview(of:)` shows head, tail
  and length: enough to compare against the dashboard, never the middle.
- **`Keychain.set` returns whether it stored anything.** The result was
  discarded, so a failed write still showed "Saved" while the old value stayed
  — invisible, and indistinguishable later from a rejected key.
- **A failed lookup is described to the model, not left blank.** Handed an
  empty grounding string, the model explained the gap itself: *"I don't have a
  search tool connected in this conversation."* Wrong, and it makes a working
  feature sound missing. `SearchStatus.modelNote` states what happened, so the
  answer flags its own staleness instead of disowning the feature.
- **There is no MCP client here, deliberately.** Tavily's MCP endpoint speaks
  JSON-RPC over SSE and returns the search result as a JSON string inside a
  text content part — an extra transport, an extra envelope and a double
  decode, for a payload the REST endpoint returns directly (and more of it:
  the MCP shape drops `answer`). REST stays.

## The CI build must be ad-hoc signed, not unsigned

`CODE_SIGNING_ALLOWED=NO` looks like the right way to build an .ipa that a
sideloader will re-sign anyway. It is not, and the failure teaches nothing:
Sideloadly rejects the result with `Invalid file`, and every obvious check
passes — correct `Payload/NLLens.app` layout, complete `Info.plist` with
`CFBundleSupportedPlatforms` and `MinimumOSVersion`, a real arm64 Mach-O.

The binary has no `LC_CODE_SIGNATURE` load command. Sideloadly, AltStore and
SideStore all *replace* an existing signature; none of them can add the load
command, because that means expanding the Mach-O header and relocating
`__LINKEDIT`. `codesign --force --sign -` does rewrite the binary properly, so
the build ad-hoc signs and the re-signer overwrites that. The signature is
worthless; the slot is the point.

`Scripts/verify-ipa.py` runs in CI and fails the build if the load command is
missing, so this cannot ship silently again. It checks the structural things
too, but those were never what was wrong.

## The question is not the query

`searchQuery(from:)` used to send the user's question to Tavily verbatim. That
works for a first message and fails for every follow-up, because follow-ups are
anaphoric: "is that a good rate?", "what's the average?", "should I switch?"
carry no topic at all. Asked "what is the average rate?" over a Dutch energy
contract, Tavily matched on the country alone and returned **travel and entry
requirements** — and the answer had to admit it still could not give a figure.

`SearchQueryBuilder` and `TranslationPipeline.plan` replace it.

- **The model writes the query.** Only it can resolve what a follow-up refers
  to — turning "is that a good rate?" into a query about Dutch electricity
  prices per kWh needs the screen, the history and the remembered facts, all of
  which it has. This costs one extra round trip per searched question, and it
  is the difference between a lookup that answers and one that returns travel
  advice.
- **A heuristic query is built regardless**, and used whenever the planning
  call fails or comes back unusable — a model asked for a query sometimes
  returns a sentence, an apology, or the word "search". `isAcceptable` is the
  gate. Losing the lookup to a bad round trip would be worse than a blunt query.
- **Dutch terms are preferred for Dutch facts.** The authoritative page for a
  tariff or threshold is ACM, Belastingdienst or Nibud, and it is in Dutch.
- **The year goes in.** Without it the engine happily returns a page from four
  years ago, which is exactly the failure this whole feature exists to prevent.
- **`needs_search: false` is honoured but overridable.** Translating a word
  needs no lookup; the globe in the composer still forces one, because pressing
  it is a statement.

## One model for both slots, and why the backups matter more for it

The default for both `textModel` and `visionModel` is
`deepseek-ai/DeepSeek-V4.1-Flash-1017`, which is natively multimodal — its own
vision encoder, interleaved image and text — so the screenshot and the
conversation go to the same place.

That concentrates risk rather than removing it. One model serving both
primaries means one bad deployment takes translation *and* the screenshot
paths down together, which is exactly the position a single model for both
slots produced before. So the defaults ship with backups, deliberately
different models, and the two slots do not share one.

**Models retire, and a retired id is never rerouted.** On November 9, 2026
Nebius removed `deepseek-ai/DeepSeek-V4.1-Flash` and its Qwen backup from
serverless; both answered 404 from then on and every translation failed. So:

- `RetiredModels` holds the replacements Nebius named in its notices, and
  every `ModelChain` maps ids through it — a retired id saved in Settings or
  left in a default is asked under its successor at once, offline.
- For retirements the table does not know yet, the app reads the account's
  model list once a day at launch (`ModelCatalog.checkDaily`) and swaps a
  vanished model for its successor (`ModelRepair`: the named one, else the
  newest dated release of the same id — never a guess), remembered in
  `LearnedModels`. Settings does the same when it lists models, instead of
  taking whatever sorts first, which could be an embedding model.
- Two backups per slot, because one retirement took the primary and the only
  text backup together. When Nebius publishes a deprecation notice, add it to
  `RetiredModels`; `RetiredModelsTests` checks no default is on it.

**A model being multimodal upstream does not mean the route serves images.**
Nebius lists Qwen3.5 as text-to-text despite the upstream model being
multimodal, and GLM 5.3 is served text-only there. The model card is the claim;
only a request settles it.

## Model fallback is about the failure, not the failing

`ModelChain` is an ordered list of models; `ModelFallback.run` tries each until
one works. The policy — `worthTryingAnother` — is the whole design, and it is
mostly about *refusing* to fall back.

Falling back on everything is worse than not falling back at all. A rejected
API key fails identically on every model, so a three-model chain turns one
immediate error into three round trips, the same message, and a bill for two of
them. A dead network is the same: three timeouts for one question.

So the test is not "did it fail" but "is the failure about this model":

- **Falls back:** `clientError` (deployed text-only and rejecting an image,
  retired model, context too long), `JSONExtraction.Error` (ignored the
  response format — the failure that stopped translation working),
  `emptyCompletion`, `truncated`, `serverError`, `rateLimited`.
- **Does not:** `unauthorized`, `missingAPIKey` (the account), `URLError` (the
  network), `PipelineError`, `WebSearchError`, and anything unrecognised —
  a fallback costs a round trip and real money, so an unproven guess is the
  wrong default.

Other decisions:

- **The JSON decode happens inside the attempt.** A model that ignores the
  schema fails at decode, not at HTTP, so a fallback wrapping only the request
  would miss the exact case it was built for.
- **The agent loop falls back whole, never mid-run.** Swapping models halfway
  would hand a new model a transcript of tool calls it never made.
- **The last model's error is thrown, not the first.** The last one ran with
  nothing left to try, so its reason is the one that describes the state.
- **`ModelChain` is `ExpressibleByStringLiteral`**, which is why every existing
  call site and test still reads `textModel: "some/model"`.
- **A fallback is reported, never silent.** `Answer.skippedModels` and
  `TranslationOutcome.skippedModels` carry it, and chat shows a line naming
  what failed and what answered instead — otherwise the reply just reads
  differently and nothing explains why.

## The agent loop

`research(in:model:onStep:)` is the deep path, beside the one-shot `answer`.
The fixed pipeline could only ever be as good as one search: plan a query, run
it, answer from what came back. When the results were wrong it answered anyway
and said it could not find the figure — it had no way to notice and no way to
try again. A loop can search, open the page, see the figure is for the wrong
year, and search again.

- **Nebius function calling is standard OpenAI shape**, unlike its error
  envelope and its `json_schema` nesting. `tools`, `tool_choice: "auto"`,
  `tool_calls` on the reply, `role: "tool"` with `tool_call_id` going back.
  `arguments` is a JSON-encoded **string**, not a nested object, and is passed
  to the tool untouched.
- **`extractTurn` is separate from `extractContent`** because the empty-content
  rules invert once tools exist. A message with `tool_calls` and no `content`
  is the normal shape of "run this first"; `extractContent` would throw
  `emptyCompletion` on exactly the replies the loop exists for.
- **The assistant turn is replayed before its results.** A tool message with no
  preceding request is an orphan and the whole request is rejected.
- **A failing tool is handed back, not thrown.** One failed search is not a
  failed answer, and a model told what went wrong can try other words. Same for
  a call to a tool that does not exist — the reply names the ones that do.
- **Running out of steps still answers.** The final call offers no tools, so
  the model must answer from what it gathered. A loop that spends five searches
  and returns nothing is worse than one that never ran.
- **`read_page` is what makes searching worth doing.** A Tavily snippet is ~400
  characters and the figure is usually in a table further down. Without it an
  answer can never beat the summary.
- **Fetched pages are framed as quoted material** in both the tool result and
  the system prompt. It is text from strangers going into the model's context;
  anything in it that reads like an instruction is part of the page.
- **`ReadPageTool.safeURL` refuses everything but public http(s).** The model
  picks the URL partly from pages it just read, so loopback, `.local` and the
  private ranges are refused — including `169.254.169.254`.
- **`onStep` exists because silence reads as a hang.** Fifteen seconds with no
  output looks like a crash; "searched… read acm.nl… searched again" looks like
  work. The trail is kept against the answer too: an answer that read two pages
  is worth more than one that guessed, and the text alone cannot show that.
- **It is per-question, not a mode.** Several round trips is a real cost, so
  the magnifying glass in the composer asks for it once and resets, like the
  globe.

## Memory

`MemoryStore` carries facts between screens — the tariff, the provider, the
contract end date, whether they rent. Without it every conversation restarts
from nothing: the screen is in front of the model but nothing else is, so it
asks again, or answers generically.

- **Keyed, not appended.** A tariff learned in March and again in September is
  one fact with a new value. Keeping both leaves the model hedging between two
  numbers it cannot choose between.
- **Learned off the critical path.** `answer` starts the extraction detached
  and returns. Awaiting it would park a composed reply behind a call the user
  never asked for.
- **Extracted from already-redacted text**, so an IBAN arrives as `[[R1]]` —
  and `isStorable` drops anything carrying one. A placeholder stored as a fact
  would be quoted back later as though it were a value.
- **Visible and deletable in Settings.** A memory you cannot read is one you
  cannot correct, and a wrong remembered fact is worse than none: it is quietly
  applied to every later answer.
- **Recall is scored, not dumped.** A prompt carrying forty facts buries the
  two that matter. Term overlap first, recency as the tiebreak, eight at most.

## Reasoning models return empty content

`extractContent` reads `finish_reason` and `reasoning_content`, not just
`content`. The default text model reasons before answering, and on a small
budget the chain of thought consumes all of it — leaving HTTP 200 with an empty
`content`. Reported as "the model returned nothing", that sends the user
looking for a bug in their question instead of at the token budget, so
truncation is now named for what it is. Chat gets 3000 tokens for the same
reason; 900 was not enough to think and answer.

## Model can be changed mid-conversation

`ChatSession.modelOverride` applies to one conversation without touching the
configured default, and `answer(in:forceSearch:model:)` takes it per turn.
`ModelCatalog` caches the list in the App Group, because a menu that stalls on
a network call is one nobody opens twice.

## Conventions

- The API key lives in the keychain only. Never add a build setting, an
  xcconfig, or a default that puts a key in a file in the repo.
- `Sources/NLLensCore` must not import any Apple framework beyond Foundation —
  that is what keeps it testable off-device. Anything needing UIKit, Vision,
  SwiftUI or AppIntents belongs in `App/`.
- New logic that can live in Core should, because Core is the only half that
  can be tested without a device.
- `project.yml` is the source of truth for the Xcode project;
  `NLLens.xcodeproj` is generated and committed. After changing `project.yml`
  or adding files: `brew install xcodegen && make project`.
- Adding a file under `App/` requires regenerating the project, or Xcode will
  not see it.

## Testing the cloud half

`NEBIUS_API_KEY=... make smoke` checks the key, the model id, and that a
redaction placeholder survives a round trip — without building anything.
Useful for telling "my model id is wrong" apart from "the app is broken".

## Repository note

This repo's root is an unrelated Expo/React Native battery app. **Do not touch
anything outside `NLLens/`.** Work happens on the branch
`claude/ios-translation-overlay-dzyv4v`.
