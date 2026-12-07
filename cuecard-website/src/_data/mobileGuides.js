const sharedOpening = (scriptLabel, appName) => [
  {
    title: `Write the ${scriptLabel} script`,
    body: `Keep each line short enough to read near the lens, then save the script in CueCard so it is ready for another take.`,
  },
  {
    title: `Set a comfortable pace`,
    body: `Choose the scroll speed and text size in CueCard, then rehearse the opening once before you record.`,
  },
  {
    title: `Float CueCard over ${appName}`,
    body: `Tap the green play button, then Start Overlay. CueCard shrinks into a movable window while ${appName} stays open.`,
  },
];

const appSteps = {
  "mobile/instagram": [
    ...sharedOpening("Instagram Reel", "Instagram"),
    {
      title: "Open the Instagram Reel camera",
      body: "Open Instagram’s Reel recording camera and switch to the selfie camera before starting the clip. Recording controls can vary by app version.",
    },
    {
      title: "Keep the record button clear",
      body: "Place CueCard just below the front camera without covering Instagram’s record or camera-switch controls.",
    },
    {
      title: "Record and review the Reel",
      body: "Film a short test, check your eye-line and pace, then adjust CueCard before recording the final Reel.",
    },
  ],
  "mobile/tiktok": [
    ...sharedOpening("TikTok", "TikTok"),
    {
      title: "Open the TikTok camera",
      body: "In TikTok, tap Add post (+), choose video, and switch to the selfie camera before recording.",
    },
    {
      title: "Fit the script around TikTok",
      body: "Move CueCard close to the lens while leaving TikTok’s record button and side controls uncovered.",
    },
    {
      title: "Record and review the TikTok",
      body: "Make a short test clip, check that your eyes stay near the lens, then adjust the speed for the final take.",
    },
  ],
  "mobile/youtube": [
    ...sharedOpening("YouTube video", "YouTube"),
    {
      title: "Open the YouTube Shorts camera",
      body: "In YouTube, tap Create and choose Short, or open the iPhone Camera app if you want a reusable video file.",
    },
    {
      title: "Leave the YouTube controls visible",
      body: "Keep CueCard near the front camera and clear of the record button, timer, and camera-switch controls.",
    },
    {
      title: "Record and review the video",
      body: "Check one short take for eye movement and pacing before recording the full Short or YouTube video.",
    },
  ],
  "mobile/linkedin": [
    ...sharedOpening("LinkedIn update", "LinkedIn"),
    {
      title: "Open the iPhone Camera app",
      body: "Choose Video and frame a clean talking-head shot; you will attach the finished clip to LinkedIn afterward.",
    },
    {
      title: "Keep the frame professional",
      body: "Place CueCard close to the lens, keep the record controls clear, and leave a little space around your face.",
    },
    {
      title: "Review, then post to LinkedIn",
      body: "Watch the saved clip once for pace and eye-line, then attach the strongest take to your LinkedIn post.",
    },
  ],
  "mobile/facebook": [
    ...sharedOpening("Facebook Reel", "Facebook"),
    {
      title: "Open the Facebook Reel camera",
      body: "In Facebook, choose Create Reel and switch to the selfie camera, or record in Camera and upload afterward.",
    },
    {
      title: "Keep Facebook’s controls clear",
      body: "Move CueCard beside the lens without covering the record, camera-switch, or effect controls.",
    },
    {
      title: "Record and review the Reel",
      body: "Test a few lines first, correct the pace or window position, then record the Facebook Reel.",
    },
  ],
  "mobile/snapchat": [
    ...sharedOpening("Snap", "Snapchat"),
    {
      title: "Open the Snapchat camera",
      body: "Switch to Snapchat, choose the selfie camera, and keep the Camera button visible below the floating script.",
    },
    {
      title: "Place the script below the lens",
      body: "Move CueCard near the front camera without covering Snapchat’s Camera button or camera-switch control.",
    },
    {
      title: "Record and check the Snap",
      body: "Press and hold the Camera button, review the Snap, then adjust CueCard before posting to Stories or Spotlight.",
    },
  ],
  "mobile/twitter": [
    ...sharedOpening("video for X", "X"),
    {
      title: "Open the iPhone Camera app",
      body: "Choose Video and record one focused point as a reusable clip before opening X.",
    },
    {
      title: "Keep the words beside the lens",
      body: "Place CueCard close to the front camera and keep the Camera app’s record control uncovered.",
    },
    {
      title: "Review, then attach it in X",
      body: "Check the saved clip for pace and eye-line, then attach the best take to your post in X.",
    },
  ],
  "mobile/twitch": [
    ...sharedOpening("Twitch intro", "Twitch"),
    {
      title: "Open the Twitch stream setup",
      body: "Start a mobile camera broadcast in Twitch and arrange CueCard around the preview, chat, and stream controls.",
    },
    {
      title: "Keep the script near the camera",
      body: "Place CueCard beside the front lens so you can read the intro without looking down at chat.",
    },
    {
      title: "Rehearse before going live",
      body: "Practice the opening in Camera first, then start the Twitch broadcast when the pace feels natural.",
    },
  ],
};

const cameraSteps = () => [
  { title: "Create a script in the Library", body: "Choose Teleprompter, tap +, and type or paste your script. Tap Save at the top to keep your changes." },
  { title: "Rehearse your opening", body: "Open the teleprompter. Set text size and Scroll Speed in Settings, then read a few lines aloud." },
  { title: "Open CueCard’s camera", body: "Tap the camera at the top of the reading view, tapping the screen first if controls are hidden. Allow camera and microphone access." },
  { title: "Frame and record", body: "The camera fills the screen with your script over it and keeps focus on your face. Tap to focus elsewhere and drag the sun to brighten or darken. Tap the red button to record, the pause button beside it to pause, and the red button again to stop and save to Photos. A volume button or AirPods start and stop a take too. Sync with Teleprompter, in the camera's settings, links recording and playback." },
  { title: "Review a take", body: "Open Takes beside the camera's buttons, above the reading controls or from the Library. Play the clip, add a note and favorite the version you want to keep. Deleting a take also deletes it from Photos." },
  { title: "Or use another camera app", body: "Close CueCard’s camera, then tap Start Overlay in the teleprompter or leave CueCard to float the script. Open your recording app and test a short clip. Camera video excludes the script; screen recording can include it." },
];

const ipadSteps = [
  {
    title: "Write and save the script",
    body: "Paste or type the script in CueCard and save a named copy before setting the iPad in place.",
  },
  {
    title: "Choose full screen or floating",
    body: "Use full screen beside a separate camera, or Start Overlay when recording in an app on the iPad.",
  },
  {
    title: "Set the reading distance",
    body: "Place the iPad beside the camera and choose a text size you can read from where you will speak.",
  },
  {
    title: "Set the pace and countdown",
    body: "Choose a comfortable scroll speed, then tap the timer and set a short Countdown so you have time to face the lens.",
  },
  {
    title: "Rehearse from your mark",
    body: "Read the opening once from your actual position and slow the script if you find yourself rushing.",
  },
  {
    title: "Record a short test",
    body: "Check the footage for visible eye movement, then adjust the iPad position before the final take.",
  },
];

// /mobile/ covers the whole app, so its guide starts with choosing a mode.
const hubSteps = [
  {
    title: "Choose Teleprompter or Cards",
    body: "Tap the mode name at the top left of the Library. Teleprompter scrolls a whole script; Cards shows it one card at a time. Each keeps its own script and settings.",
  },
  {
    title: "Write, then save",
    body: "Type or paste your script, or tap Create New Card for each card of a deck. Type [ or tap + Cue for reminders, and tap Save at the top.",
  },
  {
    title: "Set the timer",
    body: "Tap the timer beside the play button. Set a Duration and a Warn in Last time, and for the teleprompter a Countdown before it starts to scroll.",
  },
  {
    title: "Press play, or Read Cards",
    body: "In Teleprompter, the green play button opens the script full screen; tap Start Overlay or leave CueCard to float it over your camera app. In Cards, Read Cards opens the deck to swipe through.",
  },
  {
    title: "Take it to the Lock Screen or your watch",
    body: "Turn on Show on Lock Screen in Cards Settings to turn cards with the phone locked. With the Apple Watch app installed, the teleprompter's controls and your cards are on your wrist too.",
  },
  {
    title: "Rehearse and adjust",
    body: "Run it once out loud. Slow the Scroll Speed if you rush, shorten any card you have to squint at, and move the floating window closer to the lens.",
  },
];

function forApp(app) {
  if (!app || !app.guide) return null;

  const steps = appSteps[app.slug]
    || (app.slug === "mobile" ? hubSteps : app.slug === "mobile/ipad" ? ipadSteps : cameraSteps());

  const intro = app.subject
    ? `Use CueCard with ${app.subject} in six short steps, from the saved script to the final take.`
    : app.guide.intro;

  const sampleIds = {
    'mobile/instagram': 'instagram-reel',
    'mobile/tiktok': 'tiktok-demo',
    'mobile/snapchat': 'snapchat-story',
    'mobile/youtube': 'youtube-short'
  };
  const links = (app.guide.links || []).filter(link => !link.href.startsWith(`/${app.slug}/`));
  // The partial displays six links: put the useful sample and delivery article
  // before the larger list of other recording apps.
  const resourceLink = { href: '/teleprompter-scripts/' + (sampleIds[app.slug] ? `#${sampleIds[app.slug]}` : ''), label: 'Free teleprompter scripts to copy or download' };
  const prioritized = [resourceLink, ...links.filter(link => link.href.startsWith('/blog/')), ...links.filter(link => !link.href.startsWith('/blog/'))];
  return { ...app.guide, intro, steps, links: prioritized };
}

function forRole(role) {
  if (!role || !role.guide) return null;
  const audience = (role.targetAudience || role.name).toLowerCase();
  const useCase = (role.useCases && role.useCases[0]) || "next video";
  return {
    ...role.guide,
    steps: [
      {
        title: `Shape the script for ${useCase}`,
        body: `Write the lines ${audience} need word-perfect, keep each one short, and save the script in CueCard.`,
      },
      {
        title: "Rehearse one short take",
        body: "Float CueCard beside the lens, record the opening, then adjust the pace before filming the full version.",
      },
    ],
  };
}

module.exports = { forApp, forRole };
