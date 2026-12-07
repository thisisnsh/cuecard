# Proposal — 2026-12-07

Keyword and name changes, compared with `snapshots/2026-12-07/`. Each file
holds the full listing for one language with only the proposed fields
changed, so `diff snapshots/2026-12-07/<lang>.md proposed/2026-12-07/<lang>.md`
shows exactly what to type into App Store Connect. Russian is unchanged.

## Order

1. **Stage 1, next release:** Spanish (Mexico), Portuguese (Brazil) and French
   keywords. First confirm the live Spanish keywords: the list pasted on
   2026-12-07 was the Russian one, and if App Store Connect holds it, fixing it
   matters most.
2. **Stage 2, at least two weeks after stage 1 is live:** the English name and
   keywords. Two weeks apart keeps the effect of each stage readable.

Before submitting, check each new word's search popularity in Apple Ads.

## Measuring

Take a snapshot the day each stage goes live, and log it in the README's
change log. Compare App Store Search downloads (App Analytics → Total
Downloads → by Source Type) over the two weeks before and after, and filter by
territory for stage 1: Mexico, Spain, Brazil, Portugal, France and Canada.
Website and ChatGPT traffic move App Store Search too, so check that
chatgpt.com sessions in Google Analytics held steady over the same weeks.
