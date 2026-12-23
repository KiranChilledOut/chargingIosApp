// The pages App Store Connect asks for: a privacy policy and somewhere to get
// help. Served from here so that one deployment is everything the app needs.
//
// The policy has to be true. When what the app or this server does changes,
// change it in the same commit.

const UPDATED = '23 December 2026';

/** @returns {Response | null} */
export function page(path, env) {
  const about = {
    publisher: text(env.PUBLISHER) || 'the publisher named on the App Store',
    email: text(env.CONTACT_EMAIL),
    zeroRetention: env.ZERO_DATA_RETENTION === 'yes',
  };
  switch (path.replace(/\/+$/, '')) {
    case '': return html('NL Lens', home());
    case '/privacy': return html('NL Lens privacy policy', privacy(about));
    case '/support': return html('NL Lens help', support(about));
    default: return null;
  }
}

function home() {
  return `
  <h1>NL Lens</h1>
  <p>Dutch apps, letters and forms, in English.</p>
  <p><a href="/support">Help</a> · <a href="/privacy">Privacy policy</a></p>`;
}

function privacy({ publisher, email, zeroRetention }) {
  return `
  <h1>Privacy policy</h1>
  <p class="quiet">NL Lens for iPhone. Last changed ${UPDATED}.</p>

  <p><strong>In short.</strong> NL Lens has no accounts, no ads, no analytics and no tracking.
  Your screens, history and settings stay on your iPhone. If you choose cloud AI, what is needed to
  translate or explain a screen is sent to an AI provider and comes straight back. You decide this
  when you first open the app and can change it in Settings at any time.</p>

  <h2>Who is responsible</h2>
  <p>NL Lens is published by ${publisher}. ${contact(email, 'Questions or requests about your data')}</p>

  <h2>What stays on your iPhone</h2>
  <p>Pictures you translate, your history, saved translations, corrections, conversations, and anything
  the app remembers for you. You can delete all of it in the app, and deleting the app deletes it too.
  It is included in your own iPhone backup if you make one.</p>

  <h2>What is sent when cloud AI is on</h2>
  <table>
    <tr><th>When you…</th><th>This is sent</th><th>To</th></tr>
    <tr><td>translate a screen</td><td>the text read from it</td><td>Nebius</td></tr>
    <tr><td>use Explain, or the scam check is on</td><td>the picture</td><td>Nebius</td></tr>
    <tr><td>ask a question</td><td>your question, the screen's text, earlier questions about it, and facts the app remembers that fit the question</td><td>Nebius</td></tr>
    <tr><td>ask something that needs looking up</td><td>a few search words</td><td>Tavily</td></tr>
    <tr><td>write in Dutch</td><td>what you typed</td><td>Nebius</td></tr>
  </table>
  <p>Before anything is sent, the app looks for bank account numbers (IBAN), citizen service numbers
  (BSN), card numbers, email addresses and phone numbers. It replaces them in the text and covers them
  in the picture. This is automatic and cannot catch everything, and names and amounts are not hidden,
  so turn cloud AI off for a screen you would rather not send.</p>
  <p>When you ask the app to research a question, your iPhone opens the web pages it finds. Those
  websites see your visit as they would from a browser.</p>

  <h2>Who handles it</h2>
  <ul>
    <li><strong>Nebius</strong> runs the AI models. It does not use what is sent to train any model.
    ${zeroRetention
    ? 'Zero data retention is switched on for NL Lens, so Nebius does not keep what is sent or what comes back.'
    : 'It may keep what is sent and what comes back, in the EU, to make its service faster, and for nothing else.'}
    Requests can be processed in the EU, the United States or another country where Nebius has data
    centres, under the European Commission's standard contractual clauses.
    See <a href="https://docs.tokenfactory.nebius.com/legal/legal-quick-guide">Nebius's data guide</a>.</li>
    <li><strong>Tavily</strong> answers web searches. It receives the search words from our server, not
    from your iPhone, so it does not learn who asked.
    See <a href="https://tavily.com/privacy">Tavily's policy</a>.</li>
    <li><strong>Cloudflare</strong> hosts our server and, like any host, sees the internet address a
    request comes from while it delivers it.</li>
    <li><strong>Apple</strong> confirms to our server that the app is a genuine copy. This tells us
    nothing about you.</li>
  </ul>
  <p>Each of them is bound by terms that protect your data at least as well as this policy does. We do
  not sell data or share it with anyone else.</p>

  <h2>What our server keeps</h2>
  <p>It passes requests on and does not store or log what is in them. It keeps:</p>
  <ul>
    <li>a random number for your copy of the app, not linked to your name, Apple Account or phone
    number, with the first and last day it was used and how it was installed;</li>
    <li>how much AI your copy used each day, to keep the free service fair. Deleted after 7 days.</li>
  </ul>
  <p>The random number is deleted when you turn cloud AI off, or after 90 days without use. If a copy
  was blocked for misuse, it is kept so that the block holds.</p>

  <h2>Your choice, and your rights</h2>
  <p>Cloud AI runs on your permission. Take it back at any time in NL Lens under Settings: from then
  on nothing is sent, and translation happens on your iPhone. The limits that keep the service fair
  rest on our legitimate interest in preventing misuse.</p>
  <p>You can ask to see or delete what we hold, object to its use, or complain to your data protection
  authority; in the Netherlands that is the
  <a href="https://autoriteitpersoonsgegevens.nl">Autoriteit Persoonsgegevens</a>. Because we do not
  know who you are, include the Support ID shown at the bottom of Settings.</p>

  <h2>Children</h2>
  <p>NL Lens is not aimed at children, and we do not knowingly collect anything about them.</p>

  <h2>Changes</h2>
  <p>If this policy changes, the new version appears here with a new date. If the app starts sending
  something new, it asks you first.</p>`;
}

function support({ email }) {
  return `
  <h1>Help with NL Lens</h1>
  <p>${contact(email, 'Something not working, or a question')} Include the Support ID from the bottom
  of Settings; it tells us which copy of the app to look at, not who you are.</p>

  <h2>Translate without leaving the app you are in</h2>
  <ol>
    <li>Take a screenshot and tap its preview.</li>
    <li>Tap Share, then <strong>Translate to English</strong>. The first time, it may be under
    <strong>More</strong> or <strong>Edit Actions</strong>; add it to your favourites.</li>
    <li>The English version opens on top. Close it and you are back where you were.</li>
  </ol>

  <h2>Translate by tapping the back of your iPhone</h2>
  <ol>
    <li>In Shortcuts, make a shortcut with <strong>Take Screenshot</strong> followed by
    <strong>Translate Screen</strong> from NL Lens.</li>
    <li>In Settings, go to Accessibility, Touch, Back Tap, Double Tap, and choose it.</li>
  </ol>

  <h2>"Today's free AI is used up"</h2>
  <p>Everyone gets an amount each day so the app can stay free. It starts again at midnight UTC.
  Screens you have translated before still open at once, and on-device translation has no limit.</p>

  <h2>On-device translation says it is unavailable</h2>
  <p>Download Dutch and English in Settings, Apps, Translate, Downloaded Languages.</p>

  <h2>Is the English always right?</h2>
  <p>No. It is made by AI and can be wrong. Check anything that costs money, has a deadline or is
  legally binding with the sender. The scam check can miss a scam, and can warn about an honest
  message.</p>

  <p><a href="/privacy">Privacy policy</a></p>`;
}

function contact(email, about) {
  return email ? `${about}: <a href="mailto:${email}">${email}</a>.` : `${about}: use the contact on the App Store page.`;
}

/** Values from the settings, made safe to put in a page. */
function text(value) {
  return String(value ?? '').trim().slice(0, 200)
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function html(title, body) {
  const markup = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<style>
  :root { color-scheme: light dark; --ink: #1b1d22; --quiet: #5d6470; --page: #ffffff; --line: #d9dde4; --link: #b34700; }
  @media (prefers-color-scheme: dark) { :root { --ink: #eceef2; --quiet: #a3aab6; --page: #14161a; --line: #333842; --link: #ff9a57; } }
  body { margin: 0; background: var(--page); color: var(--ink); font: 17px/1.55 -apple-system, system-ui, sans-serif; }
  main { max-width: 42rem; margin: 0 auto; padding: 2.5rem 1.25rem 4rem; }
  h1 { font-size: 1.9rem; line-height: 1.2; margin: 0 0 .5rem; }
  h2 { font-size: 1.15rem; margin: 2.25rem 0 .5rem; }
  a { color: var(--link); }
  .quiet { color: var(--quiet); }
  li { margin: .35rem 0; }
  table { width: 100%; border-collapse: collapse; font-size: .95rem; }
  th, td { text-align: left; vertical-align: top; padding: .55rem .75rem .55rem 0; border-bottom: 1px solid var(--line); }
</style>
</head>
<body><main>${body}
</main></body>
</html>
`;
  return new Response(markup, {
    headers: {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'public, max-age=300',
      'content-security-policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      'x-content-type-options': 'nosniff',
      'referrer-policy': 'no-referrer',
    },
  });
}
