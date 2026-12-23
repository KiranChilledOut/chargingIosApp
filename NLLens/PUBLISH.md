# Publishing NL Lens

From this folder to the App Store. The first time takes an afternoon, most of
it in App Store Connect.

You need a Mac with Xcode 26 or newer, your paid Apple Developer account,
[Node.js](https://nodejs.org) 22.19 or newer, a free
[Cloudflare](https://dash.cloudflare.com/sign-up) account, and your Nebius and
Tavily keys.

## 1. Put your server online

On your Mac, in Terminal:

```bash
git clone https://github.com/KiranChilledOut/chargingIosApp.git
cd chargingIosApp/NLLens
./setup.sh
```

It asks for your Apple team, a bundle ID, the name and email address for the
privacy policy, and your two keys. The keys go to your server and nowhere else:
not into the app, not into a file on your Mac.

Before you answer its question about Nebius, turn on **Zero Data Retention** in
your Nebius Token Factory account, on your profile page. Without it Nebius
keeps what people send, and your privacy policy has to say so.

Then open the privacy policy it links to and read it. It is published in your
name.

## 2. Run it on your own iPhone

Open `NLLens.xcodeproj`, choose your iPhone at the top, and press **⌘R**. This
also registers the app with Apple. On the phone:

1. Tap Continue, then **Allow cloud AI**.
2. Tap **Try an example**. If that translates, your phone, your server and
   Nebius are all talking to each other.
3. Take a screenshot anywhere, tap its preview, **Share**, **Translate to
   English**. It should open on top.
4. In Photos, choose five screenshots and share them the same way. iOS allows
   the share sheet little memory, and only a real phone shows whether it is
   enough: look at **Settings › Developer** in NL Lens afterwards. If less than
   20 MB was left, or it closed by itself, lower the first number at
   `mostPixels` in `App/Services/Picture.swift`.
5. In Settings there should be no "Today's free AI" bar: your own phone has no
   limit. If there is one, your version of iOS does not tell the server that
   this is a developer's build. Tell it yourself, with the Support ID from the
   bottom of Settings:

   ```bash
   server/phone.sh owner AB12-CD34
   ```

## 3. Upload it

1. At [appstoreconnect.apple.com](https://appstoreconnect.apple.com), **Apps ›
   + › New App**. Choose iOS, English, and your bundle ID from the list; running
   the app put it there. The name is in
   [AppStore/LISTING.md](AppStore/LISTING.md). SKU can be anything, such as
   `nllens`.
2. At the top of Xcode, choose **Any iOS Device (arm64)** instead of your phone.
3. **Product › Archive**. A window opens with the archive in it.
4. Right-click it, **Show in Finder**, and check it. Type the first part, drag
   the archive into the Terminal window, press Enter:

   ```bash
   Scripts/check-store-build.py
   ```

   It should say "Ready", with no keys and no key screens.
5. Back in Xcode: **Distribute App › App Store Connect › Upload**.

For every later upload, first raise `CURRENT_PROJECT_VERSION` in
`Config/NLLens.xcconfig`. Apple refuses a number it has seen.

## 4. Fill in App Store Connect

[AppStore/LISTING.md](AppStore/LISTING.md) has every text and every answer, and
`AppStore/screenshots` the pictures. Three things that are not in it:

- **Business › Agreements** must show the free apps agreement as active.
- **Digital Services Act**: to be in the EU stores you say whether you are a
  trader. That depends on why you publish the app and is yours to decide. If you
  are, your address, phone number and email are shown on the app's page.
- An individual account shows **your legal name** as the seller.

## 5. Try it as a stranger would, then submit

Under **TestFlight**, make an internal group with yourself in it, and install NL
Lens from the TestFlight app. It is signed the way a customer's copy is, and
that is worth trying before you submit:

1. In Settings, turn **Cloud AI** off and on again. Your server knows this phone
   as yours; this makes it forget, and the new copy has to prove itself the way
   everyone's does. If it did, "Today's free AI" is there now: the daily limit.
2. Try the example, the share sheet, and a photo of a letter.
3. `server/phone.sh owner` with your Support ID takes the limit off again.

If it all works, go to the version page, choose the build, and click **Add for
Review**, then **Submit for Review**.

If App Review writes that nothing gets translated, or that the app "could not be
verified", your server's log says why (see "Seeing what goes wrong" below). For
"not installed from an accepted source", `server/wrangler.toml` says what to
add; run `./setup.sh` again and ask them to try once more. A new build is not
needed.

## Afterwards

**What it costs.** About $3 a day at most with the limits as they are, whatever
happens: then it stops for everyone but you until midnight UTC. One person can use at
most $0.10 a day, about 20 screens or questions. Both are in
`server/wrangler.toml`; change them and run `./setup.sh` again. A typical screen
costs about half a cent. These are estimates from Nebius's prices in December
2026: look at your real bill after the first week.

**Seeing what goes wrong.** Your server's log is on
[dash.cloudflare.com](https://dash.cloudflare.com), under **Workers & Pages ›
nllens-relay › Observability**, and goes back a few days: an empty Nebius
account, a retired model, a copy that was turned away. Never what anyone wrote.
If **Metrics** beside it shows "Exceeded CPU limit", very large photos take more
computing than Cloudflare's free plan allows. Their plan of $5 a month solves
that.

**Changing a key.** Run `./setup.sh` again and say yes when it asks. Nothing in
the app changes, and nobody has to update.

**Someone abusing it.** `server/phone.sh block AB12-CD34`, with their Support
ID. `server/phone.sh today` lists today's heaviest users.

**A model Nebius retires.** The server checks once a day and moves to the
model's successor. If there is none it says so in its log; choose another in
`server/wrangler.toml` and run `./setup.sh`.
