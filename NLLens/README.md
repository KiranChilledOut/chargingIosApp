# NL Lens

Dutch apps, letters and forms on your iPhone, in English.

Take a screenshot, tap **Share**, then **Translate to English**. The English
opens on top of the app you are in, drawn where the Dutch was. Close it and you
are back where you were. It also explains what a screen wants from you, answers
questions about it, and warns when it looks like a scam.

- **Publishing it, or running it with your own server:** [PUBLISH.md](PUBLISH.md)
- **Working on the code:** [CLAUDE.md](CLAUDE.md)

---

## The constraint this is built around

**iOS has no floating overlays.** There is no equivalent of Android's
`SYSTEM_ALERT_WINDOW`, and no accessibility API that lets one app read another's
text. A translate bubble hovering over another app is not possible on a stock
iPhone. A share-sheet extension is what is: iOS shows it over the app that is
open, full screen, and takes it away again.

Two more shaped the design:

- **Apple's OCR does not support Dutch.** It supports the Latin *script*, which
  is a different thing: the recognizer reads Dutch letters fine, it's the
  language-correction pass that mangles Dutch words into English-looking ones.
  So correction is off, and a language model repairs the remaining noise from
  the context of the whole screen.
- **A language model does not know where things are.** So geometry stays on the
  phone, and the model gets only text. The phone finds each line and measures
  its letters: size, weight, colour, where they stand. That is what makes the
  English look like the screen it covers. The picture itself is sent only to
  explain a screen or check it for scams.

## How it works

```
picture ─▶ read text ─▶ join lines ─▶ seen before? ─▶ yes: done, offline, free
 (phone)    (phone)       (phone)         │
                                          └ no ─▶ hide personal details ─▶ sign ─▶ your server ─▶ Nebius
                                                        (phone)          (phone)   holds the key
 draw the English where the Dutch was ◀──────────────────────────────────────────────────┘
               (phone)
```

## Who holds the keys

An API key inside an app can be read out of it by anyone who downloads it. So
the App Store version has none, and no screen to type one in. The keys are on a
small server of yours (`server/`, a Cloudflare Worker), which only you can
change, and which answers only genuine copies of the app:

1. **Apple vouches for the phone, once.** App Attest proves it is a real iPhone
   running this app, signed by your team. A modified copy, another app or a
   script cannot get that.
2. **Every request is signed** by a key inside the phone's Secure Enclave, which
   nothing can read out. A request cannot be made or changed anywhere else.
3. **A day has a known price.** Each phone has a daily amount and all phones
   together a ceiling, in dollars.

A build you run from Xcode has one more screen, Settings › Developer, for trying
a key of your own. It is compiled into those builds only.

## Privacy

This gets pointed at bank, insurance and government screens.

- **Nothing is sent before a yes.** The first launch says what is sent and to
  whom, and "no" is a real answer: Apple's translator then does it on the phone.
- **Bank account, BSN and card numbers, email addresses and phone numbers are
  hidden first**: replaced in text and restored in the result, covered in
  pictures. Numbers in text have to pass their check digits (the *elfproef*,
  mod-97, Luhn), or every order number would be hidden. In a picture looking
  like one is enough, because a misread digit would otherwise leave it showing.
- **What you have translated before never touches the network.**
- **The server keeps no content.** A random number for each phone, and how much
  it used on each of the last seven days.

## Using it

| Tab | What it's for |
|---|---|
| **Screen** | The last translated screen, with every line correctable. |
| **History** | Every screen you've translated, searchable in English. |
| **Write** | English → Dutch with a tone control (`u` vs `je`), copied ready to paste. |
| **Glossary** | Everything learned so far, searchable and editable. |
| **Settings** | Cloud AI on or off, what it remembers, how to translate from other apps. |

In the viewer, **hold anywhere** to see the Dutch, pinch or double-tap to zoom,
swipe down to close. The control at the top right switches between:

- **Screen**: English drawn over the original. For when it matters which label
  belongs to which button.
- **Text**: the same as real text, selectable, at your own text size. For prose.
- **Explain**: what the screen is asking. Which field wants your BSN, which box
  is ticked already, what renews, what the deadline is.
- **Ask**: a conversation about it. When the answer depends on your situation it
  asks first, and it can look things up.

**Corrections are worth knowing about.** Tap a wrong translation and fix it, and
it is *pinned*: it wins from then on, at once, offline, and for free.

For the double tap on the back of the phone, and for pages longer than a screen,
see Settings › How to translate from any app.

## What it knows that a translator doesn't

Dutch bureaucratic terms translate into English that's correct and useless:

| Dutch | Literal | What you're actually told |
|---|---|---|
| *eigen risico* | "own risk" | Your insurance deductible — the fixed yearly amount you pay before cover starts |
| *loonheffingskorting* | "payroll tax credit" | Apply it at **one** employer only; two is why people owe tax back |
| *WOZ-waarde* | "WOZ value" | The council's valuation of your home, which several taxes are based on |

Forty terms across tax, benefits, health, housing, banking, work and identity,
matched against the Dutch on screen and fed to the model before it answers.
Amounts are deliberately absent — they change yearly, and a stale number is
worse than none.

## Scam checking

Someone who can't read a language also can't hear when its register is wrong,
which is how native speakers spot phishing in a second. Screens are checked for
password requests, manufactured urgency, mismatched web addresses and payment
redirection, and a banner appears **only when something looks wrong**. A badge
on every screen is one nobody reads.

## Without a paid Apple account

The share-sheet extension and the server both need one. The rest of the app
does not, with a Nebius key of your own:

1. On the phone, open this repository's **Releases** and tap `NLLens.ipa`.
2. Install it with [SideStore](https://sidestore.io), which signs it with your
   own Apple ID. A free one lasts seven days before it has to be refreshed.
3. In the app, Settings › Developer, paste your key.

## Layout

```
NLLens/
├── Sources/NLLensCore/   the logic: no Apple frameworks, tested on Linux
├── App/                  the app: Vision, SwiftUI, App Intents, App Attest
├── Extension/            "Translate to English" in the share sheet
├── server/               the Worker that holds the keys, its tests, and e2e/
├── Config/               build settings; yours go in Local.xcconfig
├── AppTests, AppUITests  run in a simulator by GitHub Actions
├── AppStore/             listing text and screenshots
└── setup.sh              puts the server online and tells the app where it is
```

```bash
swift test                          # the core
node --test server/test/*.test.js   # the server
server/e2e/run.sh                   # the app's code against the server's code
```

`NLLens.xcodeproj` is committed. After editing `project.yml` or adding files:
`brew install xcodegen && make project`.
