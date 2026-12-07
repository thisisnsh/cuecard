# App Store listing snapshots

A record of what the App Store showed for CueCard on a given day, so a change
to the name, subtitle, keywords, promotional text, description or screenshots
can be compared with the downloads that followed.

## Take a snapshot

```
python3 snapshot.py              # writes snapshots/<today>/
```

Take one before submitting a version that changes the listing, and again once
it is live. The script reads the public store pages for 18 storefronts and
writes one Markdown file per language the listing has text in, plus
`listing.json` with screenshots, rating, information rows and the "You Might
Also Like" apps shown beside CueCard.

Keywords are not public. Copy each language's keyword field from App Store
Connect (App Store → the version → each localization) into the Keywords
section of that language's file. Each new snapshot carries the last pasted
keywords forward, marked with their date: replace them when they change.

## Propose a change

Copy the latest snapshot's files for the languages that change into
`proposed/<date>/`, edit the fields, and say at the top of each file what
changes and why. A `README.md` in the folder gives the release order. Once it
is live, take a snapshot and log it below.

## What the listing has (2026-12-07)

- Listing text in English (U.S.), Spanish (Mexico), French, Portuguese (Brazil)
  and Russian. Spain, Canada (French) and Portugal show the closest of these.
- Germany, Italy, Japan, Korea, China and Taiwan have no listing in their
  language: they show the English name and description, no promotional text,
  and the category name where the subtitle goes.

## Change log

Write one entry per listing change: the date it went live, what changed, and
the daily numbers before and after (App Store Connect → App Analytics, by
Source Type), read over at least two weeks either side.

### 2026-12-07 — baseline (no change)

Snapshot: `snapshots/2026-12-07/`. Read by eye from App Store Connect charts,
Nov 14 to Dec 6:

| Measure | Per day |
| --- | --- |
| Total downloads | ~230 |
| from App Store Search | ~150 |
| from cuecard.dev | ~40 |
| from App Referrer | ~30 |
| Unique impressions (non-release days) | ~1,150 |
| Conversion rate | ~20% |
