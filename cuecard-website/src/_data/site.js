// Site-wide constants. Anything that appears on more than one page and would
// be a bug to get out of step lives here, so a change lands everywhere at once.
//
// The homepage introduces both products; /mobile/ and /desktop/ own their workflows.
// The phone app has two modes, Teleprompter and Cards, and an Apple Watch app;
// /teleprompter/, /cards/ and /watch/ each own one of them.

const year = new Date().getFullYear();

const products = {
  mobile: {
    id: "https://cuecard.dev/#mobileapp", name: "CueCard Teleprompter",
    url: "https://cuecard.dev/mobile/", price: "0", currency: "USD",
    alternateName: "CueCard",
    description: "A free teleprompter and cue cards app for iPhone, iPad and Apple Watch. Float a scrolling script over the app you film in, or speak from cards you turn on the screen, the Lock Screen or your wrist.",
    image: "https://cuecard.dev/assets/mobile-float.webp",
    screenshots: ["float", "record", "cards", "suggestions", "library", "settings"].map(n => `https://cuecard.dev/assets/mobile-${n}.webp`),
    // The same list as features.mobile, in a line each. Keep the two in step.
    features: [
      "Teleprompter mode: a script that scrolls at a speed you set, in lines per minute",
      "Floating window over other apps, in a 16:9, 4:3 or 1:1 layout that turns with the phone or stays locked to portrait or landscape",
      "Video recording in a full-screen camera with the script over it, started from the screen, a volume button or AirPods, with takes saved to Photos and kept with their script",
      "Cards mode: one card at a time, turned by swiping, with Back and Next, or by voice with Follow Me AI",
      "Cards on the Lock Screen in a Live Activity",
      "Apple Watch app: teleprompter remote, cards on the wrist, decks kept on the watch",
      "Timer with a warning time, overtime and colors you choose, or hidden when you don't need it",
      "Countdown before the script starts scrolling",
      "Colored [...] reminders",
      "Play or pause from the Action Button or Control Center",
      "Saved scripts and decks with search by title or text, file import and text sharing",
      "Version history to compare changes and restore earlier saves",
      "Optional storage folder that keeps the latest note files outside the app",
      "Collections, images, bold and italic text, and script anchors",
      "Draggable reading guide and margins, left, center or right text alignment, and horizontal or vertical text flipping for teleprompter glass",
      "Camera settings for resolution, frame rate, dynamic range, codec, stabilization, camera visibility and front-camera mirroring, plus Cinematic Mode and Center Stage where the camera has them",
      "Face-following focus, tap to focus, exposure control and back-camera zoom",
      "Follow Me AI beta: on-device voice-following that scrolls the script or turns cards, with supported speech recognition",
      "Suggestions AI and Help AI beta on supported Apple Intelligence devices"
    ],
    platforms: [
      { key: "ios", shipping: true, os: "iOS 17 or later, iPadOS 17 or later", short: "iOS / iPadOS 17+", storeUrl: "https://apps.apple.com/app/cuecard-teleprompter/id6757321325" },
      // The watch app ships inside the iPhone app, so it has the same store link.
      { key: "watchos", shipping: true, os: "watchOS 10 or later", short: "watchOS 10+", storeUrl: "https://apps.apple.com/app/cuecard-teleprompter/id6757321325" },
      { key: "android", shipping: false, os: "Android", storeUrl: null }
    ]
  },
  desktop: {
    id: "https://cuecard.dev/#desktopapp", name: "CueCard for Mac and Windows",
    url: "https://cuecard.dev/desktop/", price: "0", currency: "USD",
    description: "Free speaker notes that stay out of your screen share, with optional Google Slides note sync.",
    image: "https://cuecard.dev/assets/desktop-teleprompter.webp",
    screenshots: ["teleprompter", "teleprompter-view", "cards", "cards-view", "slides"].map(n => `https://cuecard.dev/assets/desktop-${n}.webp`),
    features: ["Speaker notes excluded from screen capture", "Paste notes for any deck", "Google Slides note sync with the browser extension", "Automatic scrolling with adjustable speed, text size and start delay", "Colored cues and a countdown or elapsed timer", "Saved scripts with text file import and export", "Keyboard shortcuts"],
    platforms: [
      { key: "macos", shipping: true, os: "macOS 11 or later", storeUrl: "https://github.com/thisisnsh/cuecard/releases" },
      { key: "windows", shipping: true, os: "Windows 10 or later", storeUrl: "https://github.com/thisisnsh/cuecard/releases" }
    ]
  }
};
const mobilePlatform = products.mobile.platforms[0];
const watchPlatform = products.mobile.platforms[1];
const site = {
  products,
  name: "CueCard",
  // The name to rank for. Used wherever a title, a heading or a schema block
  // wants the full product name rather than the short one.
  productName: "CueCard Teleprompter",
  shortName: "CueCard",
  tagline: "A teleprompter and cue cards for iPhone, iPad and Apple Watch",
  url: "https://cuecard.dev",
  email: "support@cuecard.dev",
  github: "https://github.com/thisisnsh/cuecard",
  youtube: "https://www.youtube.com/@thisisnsh",
  issues: "https://github.com/ThisIsNSH/CueCard/issues",
  releases: "https://github.com/thisisnsh/cuecard/releases",
  year,

  // Stores. Android is not out: it is announced as coming soon everywhere
  // rather than linked as if it were shipping, and never as a beta.
  ios: mobilePlatform.storeUrl,
  android: "https://play.google.com/apps/testing/com.thisisnsh.cuecard.android",
  androidComingSoon: !products.mobile.platforms[2].shipping,

  // Who writes the posts. A name on its own is a string; this is an entity
  // Google can resolve and tie to the same person elsewhere, which is what
  // carries authorship across to the blog.
  author: {
    id: "https://cuecard.dev/#nishant",
    name: "Nishant Hada",
    url: "https://thisisnsh.com",
    sameAs: ["https://github.com/thisisnsh", "https://www.linkedin.com/in/thisisnsh"],
  },

  requiresMobile: mobilePlatform.os,
  requiresMobileShort: mobilePlatform.short,
  requiresWatch: watchPlatform.os,
  requiresWatchShort: watchPlatform.short,
  requiresDesktop: products.desktop.platforms.map(p => p.os).join(", "),
  requiresDesktopShort: "macOS · Windows",

  // ── The App Store screenshots ───────────────────────────────────────────
  // The phone app's screens, in App Store order. The same set serves the
  // iPhone and the iPad pages. Each one carries its own headline in the image,
  // so the alt text repeats it.
  shots: [
    {
      id: "float",
      src: "/assets/mobile-float.webp",
      small: "/assets/mobile-float-560.webp",
      alt: "Keep your script visible over any app, with AI voice tracking or auto-scrolling: the CueCard script with a timer and a pink cue, floating over the iPhone home screen.",
    },
    {
      id: "record",
      src: "/assets/mobile-record.webp",
      small: "/assets/mobile-record-560.webp",
      alt: "Record videos with the in-app camera and teleprompter: the script scrolling with cues in pink, and a small camera window recording over it.",
    },
    {
      id: "cards",
      src: "/assets/mobile-cards.webp",
      small: "/assets/mobile-cards-560.webp",
      alt: "Swipe through your cue cards, and read them from your Lock Screen: a deck of numbered cards with cues in pink.",
    },
    {
      id: "suggestions",
      src: "/assets/mobile-suggestions.webp",
      small: "/assets/mobile-suggestions-560.webp",
      alt: "Improve your script with AI suggestions: edits marked in red and green through the script, with Accept and Reject buttons.",
    },
    {
      id: "library",
      src: "/assets/mobile-library.webp",
      small: "/assets/mobile-library-560.webp",
      alt: "Keep scripts and recordings organized, and control playback with your Apple Watch: saved scripts filtered by collection.",
    },
    {
      id: "settings",
      src: "/assets/mobile-settings.webp",
      small: "/assets/mobile-settings-560.webp",
      alt: "Customize your teleprompter, camera and cue cards: settings for scroll speed, text sizes, floating window layout, cue color, reading guide and flipping.",
    },
  ],

  // ── The desktop app, a screen at a time ─────────────────────────────────
  // The desktop counterpart of the shots above (partials/reel.njk).
  reels: {
    desktop: {
      label: "On Mac and Windows",
      icon: "monitor",
      frames: [
        {
          src: "/assets/desktop-teleprompter.webp",
          small: "/assets/desktop-teleprompter-920.webp",
          alt: "CueCard for Mac and Windows in Teleprompter mode: saved scripts in the sidebar and a script open with its cues in pink.",
          caption: "Write the script, with your cues in brackets.",
        },
        {
          src: "/assets/desktop-teleprompter-view.webp",
          small: "/assets/desktop-teleprompter-view-920.webp",
          alt: "The script in CueCard's teleprompter view, cues in pink beside the lines and a two-minute timer at the top.",
          caption: "Press play and it scrolls, with the clock running.",
        },
        {
          src: "/assets/desktop-cards.webp",
          small: "/assets/desktop-cards-920.webp",
          alt: "CueCard for Mac and Windows in Cards mode: a deck of four cards being written, each with its character count.",
          caption: "Or write one thought per card.",
        },
        {
          src: "/assets/desktop-cards-view.webp",
          small: "/assets/desktop-cards-view-920.webp",
          alt: "A single cue card on screen, card 2 of 4, with a timer at the top and Back and Next buttons.",
          caption: "And step through them as you speak.",
        },
      ],
    },
    slides: {
      label: "With Google Slides",
      icon: "slides",
      frames: [
        {
          src: "/assets/desktop-slides.webp",
          small: "/assets/desktop-slides-920.webp",
          alt: "CueCard's Slides mode waiting for a deck: open a presentation in Google Slides with the CueCard extension installed and the notes for the current slide show up here.",
          caption: "Open your deck and the slide's speaker notes arrive.",
        },
        {
          src: "/assets/desktop-teleprompter-view.webp",
          small: "/assets/desktop-teleprompter-view-920.webp",
          alt: "Notes in CueCard's teleprompter view, cues in pink beside the lines and a two-minute timer at the top.",
          caption: "Press play and the notes scroll, with the clock running.",
        },
      ],
    },
  },

  // ── Where CueCard can actually be had ───────────────────────────────────
  // One list, used in two places: the header's download menu and the download
  // section that closes every page. They cannot drift apart because there is
  // only one of them.
  //
  // An `href` starting with "/" is a page on this site; anything else is a
  // store and opens in a new tab.
  downloadGroups: [
    {
      id: "phone",
      label: "On your phone, iPad and watch",
      icon: "phone",
      note: "A teleprompter that floats over the app you film in, and cue cards for when you speak.",
      items: [
        {
          name: "iPhone and iPad",
          icon: "apple",
          meta: mobilePlatform.os,
          cta: "App Store",
          href: mobilePlatform.storeUrl,
          productPlatform: "ios", destinationType: "app_store",
          more: "/mobile/ios/",
        },
        {
          // Not a separate download: it comes with the iPhone app and
          // installs from the Watch app on the iPhone.
          name: "Apple Watch",
          icon: "watch",
          meta: watchPlatform.os,
          cta: "App Store",
          href: watchPlatform.storeUrl,
          productPlatform: "watchos", destinationType: "app_store",
          more: "/watch/",
        },
        {
          // Android is not out. It is listed so the page is honest about what
          // is coming, and it is a link to its own page rather than a store.
          name: "Android",
          icon: "android",
          meta: "In development",
          cta: "Coming soon",
          soon: true,
          href: "/mobile/android/",
        },
      ],
    },
    {
      id: "computer",
      label: "On your computer",
      icon: "monitor",
      note: "Speaker notes that your screen share cannot see.",
      items: [
        {
          name: "macOS",
          icon: "apple",
          meta: products.desktop.platforms[0].os,
          cta: "Download",
          href: "/desktop/#download",
          more: "/desktop/",
        },
        {
          name: "Windows",
          icon: "windows",
          meta: products.desktop.platforms[1].os,
          cta: "Download",
          href: "/desktop/#download",
          more: "/desktop/",
        },
      ],
    },
  ],

  // ── The Google Slides extension ─────────────────────────────────────────
  // Not a version of CueCard: a bridge. It reads the speaker notes out of the
  // deck you are presenting and hands them to the desktop app, live. It is
  // shown on /google-slides/ and nowhere else, because on any other page it
  // reads as a fourth platform, which it is not.
  extension: {
    page: "/google-slides/",
    note: "Sends your Google Slides speaker notes to the desktop app as you change slides.",
    items: [
      {
        name: "Chrome",
        icon: "chrome",
        meta: "Also Edge, Brave and Arc",
        cta: "Web Store",
        href: "https://chromewebstore.google.com/detail/mfphcgcbbahhahofibnenonbgjnabamg",
      },
      {
        name: "Firefox",
        icon: "firefox",
        meta: "Firefox 109 or later",
        cta: "Add-ons",
        href: "https://addons.mozilla.org/en-US/firefox/addon/cuecard-extension/",
      },
      {
        name: "Safari",
        icon: "safari",
        meta: "Installed by the macOS app",
        cta: "Download",
        href: "/desktop/#download",
      },
    ],
  },

  // The download total, written by hand. It is a claim about the product, not
  // a live figure: the GitHub API only knows about desktop release assets, so
  // anything computed from it undercounts the App Store badly. Edit the
  // string and every page follows. The star count beside it *is* live.
  downloadTotal: "25K+",
  downloadsVerified: "2026-11-15",

  // ── The apps CueCard is read over, on a phone ───────────────────────────
  // Each has a page of its own; `icon` names a symbol in partials/icons.njk.
  socialApps: [
    { name: "Instagram", slug: "instagram", icon: "instagram", use: "Reels" },
    { name: "TikTok", slug: "tiktok", icon: "tiktok", use: "TikToks" },
    { name: "YouTube", slug: "youtube", icon: "youtube", use: "Shorts and long form" },
    { name: "Snapchat", slug: "snapchat", icon: "snapchat", use: "Spotlight" },
    { name: "LinkedIn", slug: "linkedin", icon: "linkedin", use: "Video posts" },
    { name: "Facebook", slug: "facebook", icon: "facebook", use: "Reels and Live" },
    { name: "Twitter / X", slug: "twitter", icon: "twitter", use: "Video posts" },
    { name: "Twitch", slug: "twitch", icon: "twitch", use: "Going live" },
  ],

  // ── The apps CueCard hides from, on a computer ──────────────────────────
  meetingApps: [
    { name: "Zoom", slug: "zoom", icon: "zoom", use: "Screen sharing" },
    { name: "Google Meet", slug: "google-meet", icon: "meet", use: "Presenting a tab" },
    { name: "Microsoft Teams", slug: "microsoft-teams", icon: "teams", use: "Sharing a window" },
    { name: "Google Slides", slug: "google-slides", icon: "slides", use: "Live note sync" },
  ],

  // What the desktop app gets opened for. The role pages carry their own
  // lists; this is the general one, for /desktop/.
  desktopUses: [
    "Client presentations",
    "Sales demos",
    "All-hands and town halls",
    "Webinars",
    "Investor pitches",
    "Interviews and panels",
    "Online classes",
    "Product walkthroughs",
  ],

  // Roles with a page on each side of the product. Kept in the order the
  // footer prints them, which is alphabetical so nothing looks ranked.
  mobileRoles: [
    { name: "Content Creators", slug: "content-creators" },
    { name: "Coaches", slug: "coaches" },
    { name: "Course Creators", slug: "course-creators" },
    { name: "Fitness Instructors", slug: "fitness-instructors" },
    { name: "Podcasters", slug: "podcasters" },
    { name: "Realtors", slug: "realtors" },
    { name: "Sales", slug: "sales" },
    { name: "Streamers", slug: "streamers" },
    { name: "Teachers", slug: "teachers" },
    { name: "TikTokers", slug: "tiktokers" },
    { name: "Vloggers", slug: "vloggers" },
    { name: "YouTubers", slug: "youtubers" },
  ],

  desktopRoles: [
    { name: "Coaches", slug: "coaches" },
    { name: "Consultants", slug: "consultants" },
    { name: "Course Creators", slug: "course-creators" },
    { name: "Executives", slug: "executives" },
    { name: "Fitness Instructors", slug: "fitness-instructors" },
    { name: "Lawyers", slug: "lawyers" },
    { name: "Realtors", slug: "realtors" },
    { name: "Sales", slug: "sales" },
    { name: "Students", slug: "students" },
    { name: "Teachers", slug: "teachers" },
    { name: "Trainers", slug: "trainers" },
    { name: "Webinar Hosts", slug: "webinar-hosts" },
  ],
};

// Every download as one flat list, in the order the groups print them. The
// grouped shape is what the page reads; this is what schema and any counting
// wants, and deriving it means the two can never disagree.
site.downloads = site.downloadGroups.reduce(
  (all, g) => all.concat(g.items.map((d) => ({ ...d, group: g.label }))),
  []
);

module.exports = site;
