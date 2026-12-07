# ChatGPT wording test — December 2026

ChatGPT sends most of the site's iPhone visitors, mostly to `/mobile/ios`.
Its visits fell by more than half on Nov 13, about 12 hours after the Nov 12
refresh rewrote the opening wording of the homepage and `/mobile/ios`. This
test puts that wording back to see whether ChatGPT's visits recover.

## What changed back

- Homepage: meta and social description, headline ("Your free teleprompter.
  Your cue cards.") and opening paragraph.
- `/mobile/ios`: opening paragraph (`appDescription` in `apps.json`).
- `site.products.mobile.description`: the app description in the structured
  data on every page that carries it.

Left as they are: the help pages, the corrected setup steps, the new
screenshots, the homepage's "See how it works" button and workflow section,
the homepage feature list removed on Nov 12, and the `/mobile` and
`/mobile/ipad` openings. If this test shows nothing, restoring those is the
next step before ruling the refresh out.

## Baseline (Google Analytics, sessions per day from chatgpt.com)

| Period | All pages | `/mobile/ios` | Homepage |
| --- | --- | --- | --- |
| Oct 12–24 | 133 | 81 | 7 |
| Nov 6–12, before the drop | 181 | 111 | 28 |
| Nov 20 – Dec 6, now | 77 | 31 | 12 |

## Reading the result

Compare the 14 days after the deploy with the "now" row, on `/mobile/ios`
plus the homepage (43 a day now, 139 before the drop):

- 70 a day or more: the wording matters. Keep it, and build the
  answer-first `/mobile/ios` rewrite on it.
- 50 a day or less: the wording was not the cause. ChatGPT changed on its
  side; move on to being mentioned elsewhere.
- In between: run two more weeks.

Check App Store Connect's cuecard.dev referrals over the same days. Count
App Store taps on the site with `product_download_click`: GA's automatic
outbound `click` undercounts from Nov 21.
