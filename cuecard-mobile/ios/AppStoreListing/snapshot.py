#!/usr/bin/env python3
"""Snapshot CueCard's public App Store listing into snapshots/<date>/.

    python3 snapshot.py            # snapshot under today's date
    python3 snapshot.py 2026-12-07 # or under a given date

Reads only public pages (apps.apple.com and the iTunes lookup API), so it
needs no login. Keywords are not public: copy them from App Store Connect
into each language's file by hand (see README.md).
"""

import datetime
import html
import json
import os
import re
import sys
import urllib.request

APP_ID = "6757321325"
SLUG = "cuecard-teleprompter"

# Storefront and language pairs to read. A language the listing has no text
# for falls back to English, and the snapshot records it as using en-US.
PROBES = [
    ("us", "en-US"), ("gb", "en-GB"), ("ca", "en-CA"), ("au", "en-AU"),
    ("us", "es-MX"), ("es", "es-ES"), ("fr", "fr-FR"), ("ca", "fr-CA"),
    ("br", "pt-BR"), ("pt", "pt-PT"), ("ru", "ru"), ("de", "de-DE"),
    ("it", "it"), ("jp", "ja"), ("kr", "ko"), ("cn", "zh-Hans-CN"),
    ("tw", "zh-Hant-TW"), ("in", "en-IN"),
]

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "ignore")


def items(shelves, key):
    shelf = shelves.get(key) or {}
    return shelf.get("items") or []


def image_url(art):
    t = art["template"]
    return t.replace("{w}", str(art["width"])).replace("{h}", str(art["height"])).replace("{c}", "bb").replace("{f}", "png")


def read_listing(storefront, lang):
    url = f"https://apps.apple.com/{storefront}/app/{SLUG}/id{APP_ID}?l={lang}"
    page = fetch(url)
    data = json.loads(re.search(r'id="serialized-server-data">(.*?)</script>', page, re.S).group(1))
    d = data["data"][0]["data"]
    s = d["shelfMapping"]
    sub = re.search(r'<p class="subtitle[^"]*">(.*?)</p>', page, re.S)

    shown = items(s, "description")[0]["paragraph"]["text"] if items(s, "description") else ""
    # The page shows the promotional text above the description. The lookup
    # API returns the description alone, in the storefront's own language,
    # which tells the two apart; split_promotional_text() covers the rest.
    lookup = json.loads(fetch(f"https://itunes.apple.com/lookup?id={APP_ID}&country={storefront}"))["results"]
    plain = lookup[0]["description"] if lookup else ""
    promo, description = "", shown
    if plain and shown.endswith(plain) and len(shown) > len(plain):
        promo, description = shown[: -len(plain)].strip(), plain

    version = items(s, "mostRecentVersion")[0] if items(s, "mostRecentVersion") else {}
    info = {i.get("title"): i.get("summary") for i in items(s, "information")}
    ratings = items(s, "productRatings")[0] if items(s, "productRatings") else {}
    return {
        "url": url,
        "storefront": storefront,
        "requested_language": lang,
        "served_language": d.get("pageRenderMetrics", {}).get("language"),
        "name": d.get("title"),
        "subtitle": html.unescape(sub.group(1)).strip() if sub else None,
        "promotional_text": promo,
        "description": description,
        "shown_text": shown,
        "whats_new": version.get("text"),
        "version": version.get("primarySubtitle"),
        "information": info,
        "rating": {"average": ratings.get("ratingAverage"), "count": ratings.get("totalNumberOfRatings"),
                   "counts_5_to_1": ratings.get("ratingCounts")},
        "screenshots": {k.split("_")[2]: [image_url(i["screenshot"]) for i in items(s, k) if i.get("screenshot")]
                        for k in ("product_media_phone_", "product_media_pad_", "product_media_watch_")},
        "also_viewed": [{"name": i.get("title"), "subtitle": i.get("subtitle")} for i in items(s, "similarItems")],
    }


def split_promotional_text(listings):
    """Split the promotional text off where the lookup API couldn't.

    A storefront whose default language differs from the page's (Spanish on
    the US store, French on the Canadian one) gets an English lookup, so the
    split fails. Another storefront showing the same language has the plain
    description, and the shown text ends with it.
    """
    descriptions = [x["description"] for x in listings if x["promotional_text"]]
    for x in listings:
        if x["promotional_text"]:
            continue
        for d in descriptions:
            if x["shown_text"].endswith(d) and len(x["shown_text"]) > len(d):
                x["promotional_text"], x["description"] = x["shown_text"][: -len(d)].strip(), d
                break


def text_key(x):
    return (x["name"], x["subtitle"], x["promotional_text"], x["description"])


def previous_keywords(snapshots, date, lang):
    """The Keywords section of the latest earlier snapshot of this language.

    Keywords are not public, so each snapshot carries the last pasted ones
    forward, marked with their date, until someone pastes newer ones.
    """
    for earlier in sorted((d for d in os.listdir(snapshots) if d < date), reverse=True):
        path = os.path.join(snapshots, earlier, f"{lang}.md")
        if os.path.exists(path):
            m = re.search(r"^## Keywords[^\n]*\n\n(.*?)\n\n## ", open(path).read(), re.S | re.M)
            if m and m.group(1).strip():
                return earlier, m.group(1).strip()
    return None, ""


def markdown(x, date, also, fallbacks, keywords=(None, "")):
    lines = [
        f"# {x['requested_language']} — {date}",
        "",
        f"Read from {x['url']}" + (f". The same text is served for: {', '.join(also)}." if also else "."),
        "",
    ]
    if fallbacks:
        lines += [
            "These storefronts have no listing in their language and show this one's name and",
            "description instead, without the promotional text, and with the category name in",
            "place of the subtitle:",
            "",
            *[f"- {f['storefront']}/{f['requested_language']}: subtitle line shows \"{f['subtitle']}\"" for f in fallbacks],
            "",
        ]
    lines += [
        f"## Name ({len(x['name'] or '')}/30)", "", x["name"] or "", "",
        f"## Subtitle ({len(x['subtitle'] or '')}/30)", "", x["subtitle"] or "", "",
        *(
            [f"## Keywords ({len(keywords[1].splitlines()[0])}/100)", "", keywords[1], "",
             f"Carried over from {keywords[0]}: confirm against App Store Connect.", ""]
            if keywords[1] else
            ["## Keywords (not public: paste from App Store Connect, 100 characters max)", "", "", ""]
        ),
        f"## Promotional text ({len(x['promotional_text'])}/170)", "", x["promotional_text"] or "(none shown)", "",
        f"## Description ({len(x['description'])}/4000)", "", x["description"], "",
        f"## What's New ({x['version']})", "", x["whats_new"] or "", "",
    ]
    return "\n".join(lines)


def main():
    date = sys.argv[1] if len(sys.argv) > 1 else datetime.date.today().isoformat()
    snapshots = os.path.join(os.path.dirname(os.path.abspath(__file__)), "snapshots")
    out = os.path.join(snapshots, date)
    os.makedirs(out, exist_ok=True)

    listings = []
    for storefront, lang in PROBES:
        try:
            listings.append(read_listing(storefront, lang))
            print(f"read {storefront}/{lang}")
        except Exception as e:  # keep going: one storefront failing shouldn't lose the rest
            print(f"skipped {storefront}/{lang}: {e}", file=sys.stderr)

    split_promotional_text(listings)

    # A non-English page showing the English description has no listing of
    # its own: note it in the English file rather than writing a copy.
    english = next((x for x in listings if x["requested_language"] == "en-US"), None)
    fallbacks = [x for x in listings if english and x["served_language"] != "en"
                 and x["description"] == english["description"]]
    for x in listings:
        x["falls_back_to_english"] = x in fallbacks

    # One file per distinct text, named for the first language that shows it.
    groups = {}
    for x in listings:
        if x not in fallbacks:
            groups.setdefault(text_key(x), []).append(x)
    for group in groups.values():
        first = group[0]
        also = [f"{g['storefront']}/{g['requested_language']}" for g in group[1:]]
        with open(os.path.join(out, f"{first['requested_language']}.md"), "w") as f:
            f.write(markdown(first, date, also, fallbacks if first is english else [],
                             previous_keywords(snapshots, date, first["requested_language"])))

    with open(os.path.join(out, "listing.json"), "w") as f:
        json.dump({"date": date, "app_id": APP_ID, "listings": listings}, f, indent=2, ensure_ascii=False)
    print(f"{len(groups)} distinct listing text(s) written to {out}")


if __name__ == "__main__":
    main()
