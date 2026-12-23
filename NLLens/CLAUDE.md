# NL Lens — working context

An iOS app that translates Dutch app screens to English. Read `README.md` for
what it does and `PUBLISH.md` for how it is set up and released; this file is
about working on the code.

## What is checked, and what is not

GitHub Actions (`.github/workflows/ios-build.yml`) runs on every push: the core
and the server on Linux, the two talking to each other (`server/e2e`), an App
Store build taken apart (`Scripts/check-store-build.py`), and the app and its
extension driven through a simulator, with pictures as an artifact.

**No simulator can answer for these, so try them on a phone after touching
them:** App Attest (`ThisPhone.attest`; there is none in a simulator), Apple's
on-device translator (none either), the camera, and the extension's memory
limit with several large pictures.

Locally:

```bash
swift test                          # the core
node --test server/test/*.test.js   # the server
server/e2e/run.sh                   # both, with real signatures over HTTP
xcodebuild -project NLLens.xcodeproj -scheme NLLens \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGN_IDENTITY=- test
```

`CODE_SIGN_IDENTITY=-`, not `CODE_SIGNING_ALLOWED=NO`: the App Group comes from
the entitlements in the signature, and without it the extension shares nothing.

## The App Store version holds no key

Anything inside an app can be read out of it, so nothing inside this one is
worth reading. The keys are on the Worker in `server/`; the app proves itself.

- **App Attest once, then a Secure Enclave key.** `RelayTransport` (Core) has
  the protocol, `ThisPhone` (App) the hardware. Apple's service does not work
  in an extension, which is why requests are not signed with App Attest itself:
  the app has its own Enclave key vouched for, keeps it in the App Group's
  keychain, and the extension signs with the same one.
- **What Apple signs includes that key.** Without it, a genuine statement could
  be replayed next to someone else's key. `relay.test.js` has the attack.
- **The text that is signed is pinned on both sides** by
  `server/test/signing-vector.json`. Change it in one place and one of the two
  test suites fails.
- **The server rebuilds each request** from the fields it knows instead of
  passing it on, so a duplicate or escaped JSON key cannot carry a second
  model past the check.
- **The app never names a model.** It asks for `text-1`; the server decides
  which that is, so a retirement is fixed for everyone without an update. The
  model settings and `ModelCatalog` are for builds with a key of their own.
- **The limits are in dollars**, reserved before a request and corrected after,
  so requests sent side by side cannot slip under together.
- **What was not used is given back**, above all what everyone shares. Refused
  web lookups were not, and one person with many questions used up those of all
  the others.
- **Some genuine copies can never be vouched for:** App Attest does not exist on
  a Mac, nor on about one iPhone in 430 (one developer's count). So the app is
  not offered on Macs (`AppStore/LISTING.md`), and `notGenuine` says what does
  work there, rather than only to reinstall.
- **A build signed with the owner's developer certificate gets no limit.** The
  attestation says how a copy was installed on newer versions of iOS (it does on
  27, in Apple's own sample); `server/phone.sh owner` does it by hand.
- **Enrol once.** Apple counts how often a phone asks to be vouched for.
  `introducePhone` asks for the account, which enrols only a phone the server
  does not know; calling `enrol` at launch would do it every time.

`OWNER_BUILD` (Debug builds, and the SideStore .ipa) compiles in the screen for
typing a key. Keep everything about keys inside `#if OWNER_BUILD`: a store build
must not contain it, hidden or otherwise, and `check-store-build.py` fails one
that does. A Release build without `RELAY_HOST` is refused by a build phase.

## Nothing is sent before a yes

App Review guideline 5.1.2(i) wants the third-party AI named and permission
asked before anything is shared. `AppEnvironment.pipeline()` is the one place
that decides, from `usesCloudAI`; no screen has to remember to check. Raise
`agreementVersion` when the app starts sending something new, and change
`server/src/pages.js` (the privacy policy) and both `PrivacyInfo.xcprivacy` in
the same commit.

`obstacle` is the sentence to show when the AI cannot be asked. Use it rather
than writing another one.

## Pictures are covered as well as text

Explain and the scam check send the picture. `Picture.forAI` reads it again,
covers what `Redactor.lookalikes` finds, and throws rather than send one it
could not check. For a while only the text was masked while Settings said
everything was. Never send `snapshot.originalImage` any other way.

`lookalikes` ignores check digits where `redact` insists on them: a misread
digit makes an IBAN fail its check, but in the picture the right one is still
there to be read.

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
- **`NLLensSnippetView` is one type with a `Content` enum** rather than four
  view structs. App Intents declare their snippet as an opaque `some View`, so
  every branch of `perform()` must return the *same* concrete type. Splitting
  it back into separate views will not compile.

## One way through, however a picture arrives

`TranslationRun.start` is the only path from pictures to a translated screen,
and `OverlayStage` the only thing that shows it. Back Tap, the share sheet,
Photos, the camera and the example all use them, in the app and in the
extension. Each used to have its own copy, and they drifted: the Photos picker
once showed its result inline and lost the text, explain and ask modes, and
on-device translation worked from one of five.

- `OverlayPresenter` gives each run an id. A result for a run that was closed is
  dropped; without that, cancelling and carrying on brings the old one back up.
- The wait is shown before any work. The app has just been brought forward by a
  double tap; a blank screen reads as a tap that did not register, and gets
  tapped again.
- Pictures are turned upright and made smaller first (`Picture.upright`). A
  camera stores a portrait photo lying down with a note saying so, and text
  recognition ignores the note.
- Apple's translator only works from a view, so on-device runs go through
  `OnDeviceRunView`.

`OverlayPresenter` is deliberately not a `@MainActor` type — that would make
reading `.shared` from a `View` property initializer an isolation question.
Its mutating methods carry the isolation instead.

## The extension

`Extension/` is an **action** extension, not a share extension: only an action
can ask for the full screen (`NSExtensionActionWantsFullScreenPresentation`),
and the translation is drawn to look like the screen it covers.

- It compiles the app's own services and viewer; `project.yml` lists which. A
  file that uses `UIApplication.shared` will not compile there.
- **iOS ends it at about 120 MB**, and an opened screenshot is 13 of those. So
  shared pictures wait as files (`IncomingPicture`), are opened one at a time,
  and are no larger than `Picture.mostPixels`. How much text recognition takes
  is not known: someone measured 3 to 15 MB more after every call, on a Mac.
  So there is no safe number of pictures, and `Headroom.fitsAnotherPicture` asks
  before each one. Builds run from Xcode show how close the last share came,
  under Settings, Developer: only a real phone can tell.
- **An app shares a picture as a file, as data, or as an object in memory**, and
  the last only answers `loadItem`. `loadFileRepresentation` alone said "There
  was no picture" to those; the simulator test shares both ways.
- It cannot open the app or Safari. Links open in a page on top.
- **Two processes, one set of files.** `TranslationCache.refresh` and
  `MemoryStore.refresh` pick up what the other wrote, before use and before
  rewriting the file. Skip that and tidying up in one erases the other's work;
  `SharedFileTests` has each case.

The app's own icon is in the share sheet too (`CFBundleDocumentTypes`), for
opening a picture in the app. Several shared at once arrive one by one and are
collected for 400 ms, or three screenshots would start three translations.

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

`TypographyHints` recovers headings from the size of the letters relative to
the document's median, because reading mode would otherwise flatten every long
page into undifferentiated text. Never from the height of the block: a paragraph
of three lines is as tall as a heading, and was shown as one.

## The Shortcuts actions

"Translate Screen", "Translate Screen (Full Size)" and "Translate Long Screen"
open the app. The first two are deliberate duplicates: renaming or removing an
action breaks any shortcut already bound to it, and a shortcut that silently
stops working is worse than a spare row in the Shortcuts picker.

"Translate Screen" used to return a Shortcuts snippet, so that the Dutch app
was never left. Do not restore that: a snippet is a system-sized card with a
Done button and **cannot** fill the display. Staying in the Dutch app is what
the extension is for. Snippets remain right for Explain and Write in Dutch,
which are short answers rather than a screen to read.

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
on screen. These things guard against it, and none should be tightened without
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
- **A picture that cannot be opened is an error with its number in it**, not
  something to skip on the way to the next.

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
- The archive files a screen on **arrival** in the viewer and a conversation
  with **every answer**, not on exit: the app can be killed mid-read, and iOS
  ends the extension the moment it is closed. Reopening passes the `entry`, so
  that revisiting does not file a duplicate and the conversation goes on. For a
  while it was kept, counted in the list, and never shown again. Its encoder and
  decoder both use `.iso8601` — mismatched strategies write fine and read back
  empty.
- `RiskBanner` stands **under** the controls in every mode. It lay on top once,
  and of all screens it was the scam that could not be closed.

## Drawing the English

The result has to look like the screen it covers, or it cannot be used as one.
Everything starts from the letters in the picture:

- **The recogniser's boxes are not good enough.** Two amounts of the same size
  came back 61 and 69 pixels high, and the box of a label can start below the
  tops of its letters. `LineLook.measure` finds the letters themselves: size,
  weight, colour, where the pen started, the baseline, an underline, how far
  the background is free on either side. `VisionOCR.recognize` measures every
  line as it reads it.
- **The background is a colour that may change evenly** (`Ground`), which covers
  flat, gradient and paper in uneven light. On a gradient the most common
  colour is that of the letters.
- **A screenshot is level, a photo never is, and the recogniser cannot tell.**
  Its corners follow the outermost letters, so a word that ends in a g hangs
  down on that side. "omhoog" came back three and a half degrees off, was
  measured a size too small, no longer matched the rest of its heading and
  stayed in Dutch. So the corners only suggest: the right slope is the one along
  which the letters stand on one row, level unless another is clearly better.
  On a photo it is followed when measuring, covering and drawing; half a degree
  over a full line is a third of its height.
- **A photo by hand is a little out of focus**, and blur makes strokes wide and
  pale. One by one, all lines of a letter came out bold and grey, each a bit
  differently, and no two were taken for one paragraph. What blur leaves alone
  is how much ink there is (`darkness`), so `LineLook.focus` compares the lines
  of a page: most are ordinary text, and half as much ink again is bold.
- **Only lines set in the same style are joined** (`LineLook.isAlike` in
  `BlockGrouping`). A list row's title and its grey subtitle stand as close as
  two lines of a sentence; joined, they were translated and drawn as one. The
  items of a list can be that close as well, but each has a mark in front
  (`beginsItem`).
- **Lines are grouped by where their letters are** (`LineLook.box`), not by the
  recogniser's boxes. With a tick box in it, a line was too tall to belong to
  the next.
- **An icon beside the words stays on the screen.** A tick box came back as "V"
  and the box around the line had it in it, so it was painted over. That box
  extended the contract by a year. `withoutIcons` is the guard: an icon looks
  like no letter, or stands apart and is none of the words that were read (a
  check mark is as thin as a letter). `OverlayTests` compares its pixels.
  - It is not always read. "Stap 8" with an icon behind it has its 8 in the
    text, and there it has to stay: only a word that *is* the icon is dropped.
  - The text must not take on its colour. In green, the first line of that
    sentence no longer matched the second, which stayed in Dutch. That happened
    only in the extension, because the recogniser is not the same in every
    process, so the simulator reads the screen back in both.
- **Never cut anything off.** `OverlayLayout` takes the free room first, then
  more lines, then a smaller size, and past half size it lets the text stick
  out. `testNothingIsEverCutOff` tries a thousand ways.
- **What was one size stays one size**, measured a pixel apart or not
  (`evenOut`), but one label that needs to be tiny does not take the others
  along (`agreeOnScale`).
- **A group's box must not enclose an outsider.** On a label/value screen the
  labels stack in a left column and read exactly like a paragraph.
  `wouldSwallowOutsider` is the guard, and a line ending in `:` is treated as a
  complete label that does not absorb the next line.
- **Grouping steps over asides.** An icon in the margin between two lines of a
  wrapped date used to split it, and the second line stayed in Dutch beside its
  own translation. Narrow, off-column blocks are set aside and kept as their own
  block; a wide one still starts a new group.

All of it is in the core and is tested there on real letter shapes
(`Fixtures/letters.json`) printed on every kind of background. The app only adds
fonts and a canvas (`OverlayRenderer`), and sets text at the size it had on the
phone before enlarging it: at three times that size, iOS spaces letters like a
poster's.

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

This is about builds with a key of their own. For everyone else the same lists
are in `server/wrangler.toml`, and `daily` in the Worker does what
`ModelCatalog.checkDaily` does here.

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

- No key in a file, ever: not a build setting, not an xcconfig, not a default.
  Yours go to Cloudflare through `setup.sh`, or into the keychain of a build run
  from Xcode.
- Personal values (team, bundle ID, server address, contact email) go in the
  gitignored files `setup.sh` writes. This repository is public.
- `Sources/NLLensCore` must not import any Apple framework beyond Foundation —
  that is what keeps it testable off-device. Anything needing UIKit, Vision,
  SwiftUI or AppIntents belongs in `App/`.
- New logic that can live in Core should, because Core is the only half that
  can be tested without a device.
- `project.yml` is the source of truth for the Xcode project;
  `NLLens.xcodeproj` is generated and committed. After changing `project.yml`
  or adding files: `brew install xcodegen && make project`.
- XcodeGen writes `TARGETED_DEVICE_FAMILY = "1,2"` into every target, which
  beats a project-wide setting. Say `"1"` in each: an app that claims the iPad
  needs iPad screenshots and is refused with these orientations.

## Trying it without the cloud

`-demo` as a launch argument (Debug builds) puts `DemoServer` where the server
is, with written-down answers for the example picture. Everything around the AI
is real: reading, hiding, signing, drawing. It refuses a request that is not
signed or has the example's account number in it. The simulator tests and the
App Store pictures use it; `-ask` starts at the first launch, `-offline` with
cloud AI off.

`FAKE=1 node server/dev.js` runs the real server with stand-ins for Nebius,
Tavily and Apple. `NEBIUS_API_KEY=... make smoke` checks a key and a model id
against the real Nebius without building anything.

## Repository note

This repo's root is an unrelated Expo/React Native battery app. **Do not touch
anything outside `NLLens/`.** Work happens on the branch
`claude/ios-translation-overlay-dzyv4v`.
