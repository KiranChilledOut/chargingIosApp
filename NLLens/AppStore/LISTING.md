# App Store listing

Everything App Store Connect asks for, ready to paste. The numbers are Apple's
limits. Change what you like, but keep it true: App Review compares it with
the app.

## Name (30)

```
NL Lens: Dutch to English
```

If someone else has it by then, try `NL Lens – Read Dutch`. The name under the
icon stays "NL Lens" either way.

## Subtitle (30)

```
Understand Dutch apps & post
```

## Promotional text (170)

```
Dutch apps, letters and forms in English, right where the Dutch was. See what a screen wants from you, by when, and what it costs, without leaving the app you are in.
```

## Description (4000)

```
Living with Dutch apps, letters and forms you cannot quite read? NL Lens shows them in English.

ON TOP OF THE APP YOU ARE IN
Take a screenshot, tap Share, then Translate to English. The English version opens over the app you were using, drawn where the Dutch was, so you still know which button is which. Close it and you are back where you were.

KNOW WHAT IT WANTS
Explain tells you what a screen is asking: what to do, by when, what it costs, and the box that was already ticked for you.

ASK ABOUT IT
"Do I have to accept this?" "Is that a normal amount?" Ask in English and get an answer about the screen in front of you. Rates, prices and rules change every year, so it can look them up before it answers.

LETTERS TOO
Photograph a letter from the council, the tax office or your landlord and read it in English.

WRITE BACK
Say it in English and get natural Dutch, formal or informal, ready to paste.

A SECOND LOOK FOR SCAMS
NL Lens checks what you translate for the signs of a scam and speaks up when something seems wrong.

ALSO
- Joins several screenshots into one text, for pages longer than a screen
- Keeps what you have translated, searchable in English
- Remembers your corrections, so a mistake is fixed once
- Works with a double tap on the back of your iPhone, through Shortcuts

YOUR PRIVACY
No account, no ads, no tracking. You choose how it translates: with cloud AI, or only on your iPhone, where nothing is sent. With cloud AI, the app looks for bank account, BSN and card numbers, email addresses and phone numbers and hides them before anything leaves your phone. Your history stays on your iPhone.

Cloud AI is free, up to a fair amount each day. Translating on your iPhone has no limit.

Translations and explanations are made by AI and can be wrong. Check anything that costs money, has a deadline or is legally binding. NL Lens is not affiliated with any government body, bank or company whose screens you translate with it.
```

## Keywords (100)

```
translate,translator,nederlands,screenshot,letter,form,expat,netherlands,holland,photo,ocr,scam
```

## Categories

Primary **Utilities**, secondary **Reference**.

## Copyright

The year and your name or company, such as `2026 Jane Jansen`. Apple adds the ©.

## Content rights

**Yes**, it shows content of others, and you may: an answer can quote a page it
looked up, with a link to it. What people translate is their own. There is
nothing to upload, but the statement is yours, so read it.

## Price and availability

- Price: **0.00**, as the base price. The app is free and has nothing for sale.
- Countries: **Specific Countries or Regions**, and then all of them except
  China mainland, which wants its own filings for an app with AI in it. Do not
  choose only the Netherlands: people who have just moved there often still
  have the Apple Account of the country they came from.
- **iPhone and iPad Apps on Apple Silicon Mac**, and the same for **Apple
  Vision Pro**: deselect "Make this app available" at both. An iPhone app is
  offered there unless you say no, and Apple's check for genuine copies does
  not work on a Mac, so cloud AI never would.

## Addresses

`./setup.sh` prints both.

- Support URL: `https://YOUR-SERVER/support`
- Privacy Policy URL: `https://YOUR-SERVER/privacy`

## App Privacy

"Do you or your third-party partners collect data from this app?" **Yes.**
These four, and nothing else. They match `PrivacyInfo.xcprivacy` in the app.
Click **Publish** when they are in.

| Data type | Why it is on the list | Used for | Linked to identity | Tracking |
|---|---|---|---|---|
| Photos or Videos | the picture, for Explain and the scam check | App Functionality | No | No |
| Other User Content | the text of a screen, questions | App Functionality | No | No |
| Device ID | the random number for each copy of the app | App Functionality | Yes | No |
| Other Usage Data | how much AI a copy used each day | App Functionality | Yes | No |

The last two are "linked" although the server knows no names: Apple counts a
link to someone's phone, and a Support ID is there to find one.

## Age rating

**None** or **No** to everything. Where people hesitate:

- Unrestricted Web Access: **No**. Links open one page; there is no address bar.
- User-Generated Content, Messaging and Chat: **No**. Questions go to an AI,
  never to other people.
- Medical or Treatment Information: **No**.
- Social Media, Shared Location, Dating and Relationships: **No**. The last one
  also asks about AI companions; this is not one.
- Apple wants an AI's answers counted in the other questions too. This one
  answers about the screen in front of you, so None stays true.

## Accessibility

Optional for now. Leave it empty until you have tried the app with VoiceOver
and Larger Text yourself: a claim there has to hold.

## App Review information

Sign-in required: **No**. Contact details: yours; only Apple sees them.

Notes:

```
No account is needed.

To try it: open the app, tap Continue, then Allow cloud AI. On the first screen, tap "Try an example". It translates a fictional Dutch energy company's message. Use the controls at the top right to read it as text, have it explained, and ask about it.

To try it from another app: take a screenshot, tap its preview, tap Share, then "Translate to English". The result opens on top.

Cloud AI and consent (5.1.2(i)): before anything is sent, the app explains what is sent and names the recipients (Nebius, a third-party AI provider, and Tavily for web lookups) and asks for permission. Choosing "No, only on this iPhone" uses Apple's Translation framework and sends nothing. The choice can be changed in Settings at any time.

Requests go through our own server, which uses App Attest to accept genuine copies of the app only. It will not work on a jailbroken device or in a simulator.
```

## Screenshots

In `AppStore/screenshots`. Drag each folder's pictures into the size of the
same name. They are the app itself, with the fictional example in it.
