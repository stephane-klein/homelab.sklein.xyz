#!/usr/bin/env python3
"""Download a set of landscape photos for the TV screensaver.

Two sources are supported:

- wikimedia (default): featured pictures from Wikimedia Commons. No API key.
- unsplash: a random set of landscape photos from Unsplash. Needs the
  UNSPLASH_ACCESS_KEY environment variable.

Both write .screensaver/manifest.json and the pictures in .screensaver/photos.
scripts/screensaver-publish.sh then pushes that directory to the tv-browser
instance. The pictures stay out of git.
"""
import argparse
import hashlib
import html
import json
import os
import random
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / ".screensaver"
PHOTOS = OUT / "photos"
UA = {"User-Agent": "homelab-tv-screensaver/1.0 (contact@stephane-klein.info)"}

TARGET = 24
THUMB_WIDTH = 3840
MIN_WIDTH = 3840
MIN_RATIO = 1.25
MAX_RATIO = 3.0

WIKIMEDIA_API = "https://commons.wikimedia.org/w/api.php"
OPENVERSE_API = "https://api.openverse.org/v1/images/"
WIKIMEDIA_CATEGORIES = [
    "Featured pictures of landscapes",
    "Featured pictures of mountains",
    "Featured pictures of lakes",
    "Featured pictures of bodies of water",
    "Featured pictures of national parks",
    "Featured pictures of waterfalls",
    "Featured pictures of beaches",
    "Commons featured widescreen desktop backgrounds",
]
WIKIMEDIA_PER_CATEGORY = 8

# One landscape per place. The label is the French caption shown on the TV.
FRANCE_PLACES = [
    ("Calanques de Piana", "Calanques de Piana, Corse"),
    ("Gorges du Verdon", "Gorges du Verdon, Provence"),
    ("Lac d'Annecy", "Lac d'Annecy, Haute-Savoie"),
    ("Cirque de Gavarnie", "Cirque de Gavarnie, Pyrénées"),
    ("Falaises d'Etretat", "Falaises d'Étretat, Normandie"),
    ("Dune du Pilat", "Dune du Pilat, Gironde"),
    ("Pointe du Raz", "Pointe du Raz, Bretagne"),
    ("Cap Frehel", "Cap Fréhel, Bretagne"),
    ("Camargue", "Camargue, Provence"),
    ("Gorges du Tarn", "Gorges du Tarn, Lozère"),
    ("Mont Ventoux", "Mont Ventoux, Provence"),
    ("Lac de Sainte-Croix", "Lac de Sainte-Croix, Verdon"),
    ("Cascades du Herisson", "Cascades du Hérisson, Jura"),
    ("Chaine des Puys", "Chaîne des Puys, Auvergne"),
    ("Puy de Dome", "Puy de Dôme, Auvergne"),
    ("Cirque de Navacelles", "Cirque de Navacelles, Cévennes"),
    ("Pic du Midi d'Ossau", "Pic du Midi d'Ossau, Pyrénées"),
    ("Vallee de la Claree", "Vallée de la Clarée, Hautes-Alpes"),
    ("Bonifacio", "Bonifacio, Corse"),
    ("Calanques de Marseille", "Calanques de Marseille, Provence"),
    ("Bassin d'Arcachon", "Bassin d'Arcachon, Gironde"),
    ("Mercantour", "Mercantour, Alpes-Maritimes"),
    ("Vanoise", "Vanoise, Savoie"),
    ("Queyras", "Queyras, Hautes-Alpes"),
    ("Mont Aigoual", "Mont Aigoual, Cévennes"),
    ("Gorges de l'Ardeche", "Gorges de l'Ardèche, Ardèche"),
    ("Aiguille du Midi", "Aiguille du Midi, Chamonix"),
    ("Lac Blanc", "Lac Blanc, Vosges"),
    ("Lac du Bourget", "Lac du Bourget, Savoie"),
    ("Cirque du Fer-a-Cheval", "Cirque du Fer-à-Cheval, Haute-Savoie"),
    ("Mer de Glace", "Mer de Glace, Chamonix"),
    ("Lac des Cheserys", "Lac des Chéserys, Chamonix"),
    ("Aiguilles de Chamonix", "Aiguilles de Chamonix"),
    ("Vallee de Chamonix", "Vallée de Chamonix"),
    ("Mont Blanc", "Mont Blanc"),
    ("Puy de Sancy", "Puy de Sancy, Auvergne"),
    ("Lac Pavin", "Lac Pavin, Auvergne"),
    ("Monts du Cantal", "Monts du Cantal, Auvergne"),
    ("Puy Mary", "Puy Mary, Auvergne"),
    ("Aubrac", "Aubrac, Lozère"),
    ("Gorges de la Jonte", "Gorges de la Jonte, Lozère"),
    ("Mont Lozere", "Mont Lozère, Cévennes"),
    ("Causse Mejean", "Causse Méjean, Cévennes"),
    ("Gorges de l'Herault", "Gorges de l'Hérault, Cévennes"),
    ("Mont Canigou", "Mont Canigou, Pyrénées-Orientales"),
    ("Vallee de la Roya", "Vallée de la Roya, Alpes-Maritimes"),
    ("Gorges de Daluis", "Gorges de Daluis, Alpes-Maritimes"),
    ("Lac de Serre-Poncon", "Lac de Serre-Ponçon, Hautes-Alpes"),
    ("Lac d'Allos", "Lac d'Allos, Alpes-de-Haute-Provence"),
    ("Montagne Sainte-Victoire", "Montagne Sainte-Victoire, Provence"),
    ("Dentelles de Montmirail", "Dentelles de Montmirail, Vaucluse"),
    ("Gorges de la Nesque", "Gorges de la Nesque, Vaucluse"),
    ("Baie de Somme", "Baie de Somme, Picardie"),
    ("Cap Gris-Nez", "Cap Gris-Nez, Pas-de-Calais"),
    ("Presqu'ile de Crozon", "Presqu'île de Crozon, Bretagne"),
    ("Pointe de Pen-Hir", "Pointe de Pen-Hir, Bretagne"),
    ("Golfe du Morbihan", "Golfe du Morbihan, Bretagne"),
    ("Lac de Gerardmer", "Lac de Gérardmer, Vosges"),
    ("Hohneck", "Hohneck, Vosges"),
    ("Ballon d'Alsace", "Ballon d'Alsace, Vosges"),
    ("Route des Cretes", "Route des Crêtes, Alsace"),
    ("Cirque de Mafate", "Cirque de Mafate, La Réunion"),
    ("Piton de la Fournaise", "Piton de la Fournaise, La Réunion"),
    ("Lagon de l'Ermitage", "Lagon de l'Ermitage, La Réunion"),
]

UNSPLASH_API = "https://api.unsplash.com"
UNSPLASH_QUERIES = [
    "mountain landscape",
    "lake landscape",
    "coast landscape",
    "forest landscape",
    "desert landscape",
    "fjord landscape",
    "valley landscape",
    "national park landscape",
]
UNSPLASH_PER_QUERY = 4


def get_json(url, headers=None):
    request = urllib.request.Request(url, headers={**UA, **(headers or {})})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.loads(response.read())


def get_bytes(url):
    request = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(request, timeout=120) as response:
        return response.read()


def strip_html(value):
    text = re.sub(r"<[^>]+>", " ", value or "")
    text = html.unescape(text)
    text = re.sub(r"\s+", " ", text).strip()
    return re.sub(r"\s+([,.;:!?»”’])", r"\1", text)


def first_sentence(text, limit=60):
    text = re.sub(r"^\s*English:\s*", "", text or "", flags=re.I)
    text = re.split(r"(?<=[.!?])\s|\n", text, maxsplit=1)[0].strip()
    if len(text) > limit:
        text = text[:limit].rsplit(" ", 1)[0].rstrip(",;:") + "…"
    return text.rstrip(".")


def clean_title(title, limit=90):
    name = os.path.splitext(title)[0]
    name = re.sub(r"^File:", "", name)
    name = re.sub(r"^[\d\-_. ]+", "", name)
    name = re.sub(r"[_]+", " ", name)
    name = re.sub(r"\s+", " ", name).strip(" -_.")
    if len(name) > limit:
        name = name[:limit].rsplit(" ", 1)[0] + "…"
    return name


def slugify(title, index):
    name = os.path.splitext(title)[0].replace("File:", "")
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:60]
    return f"{index:02d}-{slug or 'photo'}.jpg"


def write_manifest(manifest):
    keep = {Path(item["src"]).name for item in manifest}
    for path in PHOTOS.iterdir():
        if path.is_file() and path.name not in keep:
            path.unlink()

    (OUT / "manifest.json").write_text(
        json.dumps({"interval": 60, "fade": 1.5, "clock": True, "photos": manifest},
                   indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    print(f"\n{len(manifest)} pictures in {OUT / 'manifest.json'}")
    for item in manifest:
        print(f"  {item['src']}  {item['place']}")


# ---------------------------------------------------------------- Wikimedia

NOISY_DESCRIPTION = re.compile(
    r"(this is a photo of a monument|this is a photography of protected area|"
    r"identified by the id|crfop|\bq\d{3,}\b|this stunning|even though)",
    re.I,
)

NON_LANDSCAPE = re.compile(r"\b(buoy|cave|algar|seaweed|fucus|macro|close-up)\b", re.I)

# Search results for a place also return maps, paintings, animals and
# documents. The place itself is the caption, so skip the rest.
BAD_FRANCE = re.compile(
    r"(map|carte|plan|osm|painting|art project|sotheby|museum|musée|goat|"
    r"animal|bird|flower|insect|portrait|blason|logo|diagram|chart|satellite|"
    r"poster|stamp|banknote|sculpture|statue|drawing|engraving|lithograph|"
    r"aquarelle|tableau|peinture|gravure|baigneuse|courbet|flamingo|horse|"
    r"cheval|chamois|wolf|loup|antenn|antenna|station|gare|cable car|"
    r"télécabine|téléphérique|yacht|bateau|boat|egret|heron|oiseau|bird)",
    re.I,
)

QUALITY = re.compile(
    r"(featured pictures|quality images|wiki loves earth|picture of the year|"
    r"commons featured)",
    re.I,
)

LANDSCAPE_WORDS = (
    "panorama", "panoramic", "landscape", "view", "vue", "paysage",
    "aerial", "sunset", "sunrise", "mountain", "lake", "gorge", "valley",
    "coast", "cliff", "forest", "river", "peak", "summit", "dune", "beach",
)


def wikimedia_api(params):
    params = {"format": "json", "formatversion": "2", **params}
    return get_json(WIKIMEDIA_API + "?" + urllib.parse.urlencode(params))


def wikimedia_category(category):
    data = wikimedia_api({
        "action": "query",
        "list": "categorymembers",
        "cmtitle": "Category:" + category,
        "cmtype": "file",
        "cmlimit": "50",
    })
    return [m["title"] for m in data.get("query", {}).get("categorymembers", [])]


def wikimedia_image_info(titles):
    pages = []
    for start in range(0, len(titles), 20):
        data = wikimedia_api({
            "action": "query",
            "titles": "|".join(titles[start:start + 20]),
            "prop": "imageinfo",
            "iiprop": "url|size|extmetadata",
            "iiurlwidth": str(THUMB_WIDTH),
        })
        pages.extend(data.get("query", {}).get("pages", []))
    return pages


def wikimedia_search(query):
    data = wikimedia_api({
        "action": "query",
        "generator": "search",
        "gsrsearch": f"{query} filetype:bitmap",
        "gsrnamespace": "6",
        "gsrlimit": "20",
        "prop": "imageinfo",
        "iiprop": "url|size|extmetadata",
        "iiurlwidth": str(THUMB_WIDTH),
    })
    pages = data.get("query", {}).get("pages", []) or []
    return sorted(pages, key=lambda page: page.get("index", 999))


def em_value(extmetadata, key):
    return extmetadata.get(key, {}).get("value", "")


def clean_artist(value):
    text = strip_html(value)
    text = re.sub(r"^User:\s*", "", text, flags=re.I)
    text = re.sub(r"This file was uploaded with.*$", "", text, flags=re.I)
    text = re.sub(r"Feel free to use my photos.*$", "", text, flags=re.I)
    text = re.sub(r"If you .*$", "", text, flags=re.I)
    text = text.strip(" .,;:-")
    if not text or len(text) > 70:
        return ""
    return text


def fetch_wikimedia():
    titles = []
    seen = set()
    for category in WIKIMEDIA_CATEGORIES:
        try:
            files = wikimedia_category(category)
        except Exception as exc:
            print(f"category failed: {category}: {exc}", file=sys.stderr)
            continue
        random.Random(7).shuffle(files)
        for title in files[:WIKIMEDIA_PER_CATEGORY]:
            if title not in seen:
                seen.add(title)
                titles.append(title)

    if not titles:
        sys.exit("no pictures found")

    pages = wikimedia_image_info(titles)
    by_title = {p["title"]: p for p in pages}

    manifest = []
    seen_places = set()
    for title in titles:
        if len(manifest) >= TARGET:
            break
        page = by_title.get(title)
        if not page:
            continue
        info = (page.get("imageinfo") or [{}])[0]
        thumb = info.get("thumburl") or ""
        orig_width = info.get("width") or 0
        orig_height = info.get("height") or 0
        if not thumb or not orig_width or not orig_height:
            continue
        if orig_width < MIN_WIDTH:
            continue
        ratio = orig_width / orig_height
        if ratio < MIN_RATIO or ratio > MAX_RATIO:
            continue

        extmetadata = info.get("extmetadata", {})
        place = first_sentence(strip_html(em_value(extmetadata, "ImageDescription")))
        if NOISY_DESCRIPTION.search(place) or len(place) < 4:
            fallback = clean_title(title)
            if len(re.findall(r"[A-Za-z]", fallback)) < 4:
                continue
            place = fallback
        if NON_LANDSCAPE.search(title + " " + place):
            continue
        key = place.casefold()
        if key in seen_places:
            continue
        seen_places.add(key)

        artist = clean_artist(em_value(extmetadata, "Artist"))
        if not artist:
            artist = clean_artist(em_value(extmetadata, "Credit"))
        artist = artist or "Wikimedia Commons"
        license_name = strip_html(em_value(extmetadata, "LicenseShortName")) or "CC"
        license_name = re.sub(r"\s+at$", "", license_name, flags=re.I)

        filename = slugify(title, len(manifest) + 1)
        path = PHOTOS / filename
        if not path.exists() or path.stat().st_size < 100_000:
            try:
                path.write_bytes(get_bytes(thumb))
                print(f"downloaded {filename} ({path.stat().st_size // 1024} KiB)")
            except Exception as exc:
                print(f"download failed: {title}: {exc}", file=sys.stderr)
                continue
        else:
            print(f"cached {filename}")

        source = "https://commons.wikimedia.org/wiki/" + urllib.parse.quote(
            page["title"].replace(" ", "_"))
        manifest.append({
            "src": f"photos/{filename}",
            "place": place,
            "credit": f"Photo : {artist} · {license_name}",
            "license": license_name,
            "source": source,
        })

    if not manifest:
        sys.exit("no downloadable picture")
    write_manifest(manifest)


# ---------------------------------------------------------------- Unsplash

def unsplash_photo_place(photo):
    location = photo.get("location") or {}
    name = (location.get("name") or "").strip()
    if name:
        return first_sentence(name)
    parts = [location.get("city"), location.get("country")]
    joined = ", ".join(part for part in parts if part)
    if joined:
        return first_sentence(joined)
    description = strip_html(photo.get("alt_description") or photo.get("description") or "")
    return first_sentence(description) or "Unsplash"


def fetch_unsplash():
    access_key = os.environ.get("UNSPLASH_ACCESS_KEY", "").strip()
    if not access_key:
        sys.exit("UNSPLASH_ACCESS_KEY is missing (run through fnox exec)")

    headers = {"Authorization": f"Client-ID {access_key}"}
    photos = []
    seen = set()
    for query in UNSPLASH_QUERIES:
        url = (f"{UNSPLASH_API}/photos/random?query={urllib.parse.quote(query)}"
               f"&orientation=landscape&count={UNSPLASH_PER_QUERY}")
        try:
            data = get_json(url, headers)
        except Exception as exc:
            print(f"query failed: {query}: {exc}", file=sys.stderr)
            continue
        if isinstance(data, dict):
            data = [data]
        for photo in data:
            if photo.get("id") not in seen:
                seen.add(photo.get("id"))
                photos.append(photo)

    if not photos:
        sys.exit("no Unsplash photos")

    random.Random(11).shuffle(photos)

    manifest = []
    seen_places = set()
    for photo in photos:
        if len(manifest) >= TARGET:
            break
        width = int(photo.get("width") or 0)
        height = int(photo.get("height") or 0)
        if not width or not height:
            continue
        if width < MIN_WIDTH:
            continue
        ratio = width / height
        if ratio < MIN_RATIO or ratio > MAX_RATIO:
            continue

        place = unsplash_photo_place(photo)
        key = place.casefold()
        if key and key in seen_places:
            continue
        if key:
            seen_places.add(key)

        raw = (photo.get("urls") or {}).get("raw") or ""
        if not raw:
            continue
        separator = "&" if "?" in raw else "?"
        image_url = f"{raw}{separator}w={THUMB_WIDTH}&q=85&fm=jpg&fit=max"

        filename = f"unsplash-{len(manifest) + 1:02d}-{photo['id']}.jpg"
        path = PHOTOS / filename
        if not path.exists() or path.stat().st_size < 100_000:
            try:
                path.write_bytes(get_bytes(image_url))
                print(f"downloaded {filename} ({path.stat().st_size // 1024} KiB)")
            except Exception as exc:
                print(f"download failed: {photo.get('id')}: {exc}", file=sys.stderr)
                continue
        else:
            print(f"cached {filename}")

        user = (photo.get("user") or {}).get("name") or "Unsplash"
        manifest.append({
            "src": f"photos/{filename}",
            "place": place,
            "credit": f"Photo : {user} · Unsplash",
            "license": "Unsplash License",
            "source": (photo.get("links") or {}).get("html") or "https://unsplash.com",
        })

    if not manifest:
        sys.exit("no downloadable picture")
    write_manifest(manifest)


def france_score(page, info):
    """Score one search result for the French series.

    Curated quality labels win, then a 16:9-ish framing, then landscape words
    in the title or the description. Returns None when the picture cannot be
    used at all.
    """
    thumb = info.get("thumburl") or ""
    orig_width = info.get("width") or 0
    orig_height = info.get("height") or 0
    if not thumb or not orig_width or not orig_height or orig_width < MIN_WIDTH:
        return None
    ratio = orig_width / orig_height
    if ratio < MIN_RATIO or ratio > MAX_RATIO:
        return None

    extmetadata = info.get("extmetadata", {})
    title = page.get("title", "")
    description = strip_html(em_value(extmetadata, "ImageDescription"))
    text = (title + " " + description).lower()
    if BAD_FRANCE.search(text) or NON_LANDSCAPE.search(text):
        return None

    score = 0.0
    categories = strip_html(em_value(extmetadata, "Categories"))
    if QUALITY.search(categories):
        score += 10
    if 1.6 <= ratio <= 2.0:
        score += 2
    elif 1.4 <= ratio <= 2.2:
        score += 1
    for word in LANDSCAPE_WORDS:
        if word in text:
            score += 0.5
    return score


def fetch_france():
    candidates = []
    for query, label in FRANCE_PLACES:
        try:
            pages = wikimedia_search(query)
        except Exception as exc:
            print(f"search failed: {query}: {exc}", file=sys.stderr)
            continue

        best = None
        best_score = -1.0
        for page in pages:
            info = (page.get("imageinfo") or [{}])[0]
            score = france_score(page, info)
            if score is None or score <= best_score:
                continue
            best = (page, info)
            best_score = score

        if not best:
            print(f"skipped: {query} (no 4K landscape)", file=sys.stderr)
            continue
        candidates.append((best_score, query, label, best[0], best[1]))

    if not candidates:
        sys.exit("no French picture")

    # Curated quality labels score 10 and more, so they come first. The rest
    # fills the set when a place has no quality-rated picture.
    candidates.sort(key=lambda item: item[0], reverse=True)
    chosen = []
    seen_titles = set()
    for candidate in candidates:
        title = candidate[3].get("title", "")
        if title in seen_titles:
            continue
        seen_titles.add(title)
        chosen.append(candidate)
        if len(chosen) >= TARGET:
            break

    manifest = []
    for score_value, query, label, page, info in chosen:
        extmetadata = info.get("extmetadata", {})
        artist = (clean_artist(em_value(extmetadata, "Artist"))
                  or clean_artist(em_value(extmetadata, "Credit"))
                  or "Wikimedia Commons")
        license_name = strip_html(em_value(extmetadata, "LicenseShortName")) or "CC"
        license_name = re.sub(r"\s+at$", "", license_name, flags=re.I)
        categories = strip_html(em_value(extmetadata, "Categories"))
        quality = "quality" if QUALITY.search(categories) else "plain"

        slug = re.sub(r"[^a-z0-9]+", "-", label.casefold()).strip("-")[:50]
        digest = hashlib.sha1(page["title"].encode("utf-8")).hexdigest()[:8]
        filename = f"france-{len(manifest) + 1:02d}-{slug}-{digest}.jpg"
        path = PHOTOS / filename
        if not path.exists() or path.stat().st_size < 100_000:
            try:
                path.write_bytes(get_bytes(info["thumburl"]))
                print(f"downloaded {filename} ({path.stat().st_size // 1024} KiB) "
                      f"{label} [{quality}, score {score_value:.1f}]")
            except Exception as exc:
                print(f"download failed: {query}: {exc}", file=sys.stderr)
                continue
        else:
            print(f"cached {filename} {label} [{quality}]")

        source = "https://commons.wikimedia.org/wiki/" + urllib.parse.quote(
            page["title"].replace(" ", "_"))
        manifest.append({
            "src": f"photos/{filename}",
            "place": label,
            "credit": f"Photo : {artist} · {license_name}",
            "license": license_name,
            "source": source,
        })

    if not manifest:
        sys.exit("no French picture")
    write_manifest(manifest)


def fetch_openverse_france():
    """Search Openverse, keep its Wikimedia results, score them on Commons.

    Most Openverse results are Flickr images at 1024 px. The 4K filter keeps
    the Wikimedia files, and the Commons metadata brings back the quality
    labels used by the French series.
    """
    places = []
    pageids = set()
    for query, label in FRANCE_PLACES:
        params = {
            "q": label.replace(",", " "),
            "source": "wikimedia",
            "license": "cc0,by,by-sa",
            "page_size": "20",
        }
        try:
            results = get_json(OPENVERSE_API + "?" + urllib.parse.urlencode(params))
        except Exception as exc:
            print(f"openverse failed: {label}: {exc}", file=sys.stderr)
            continue

        candidates = []
        for result in results.get("results", []):
            width = int(result.get("width") or 0)
            height = int(result.get("height") or 0)
            if not width or not height or width < MIN_WIDTH:
                continue
            match = re.search(r"[?&]curid=(\d+)", result.get("foreign_landing_url") or "")
            if not match:
                continue
            pageid = int(match.group(1))
            text = " ".join([
                result.get("title") or "",
                result.get("description") or "",
                " ".join(result.get("tags") or []),
            ])
            if BAD_FRANCE.search(text) or NON_LANDSCAPE.search(text):
                continue
            candidates.append(pageid)
            pageids.add(pageid)
        places.append((query, label, candidates))

    if not pageids:
        sys.exit("no Openverse candidate")

    pages = commons_metadata(pageids)

    selected = []
    for query, label, candidate_ids in places:
        best = None
        best_score = -1.0
        for pageid in candidate_ids:
            page = pages.get(pageid)
            if not page:
                continue
            info = (page.get("imageinfo") or [{}])[0]
            score = france_score(page, info)
            if score is None or score <= best_score:
                continue
            best = (page, info)
            best_score = score
        if best:
            selected.append((best_score, query, label, best[0], best[1]))
        else:
            print(f"skipped: {label} (no 4K landscape on Openverse)", file=sys.stderr)

    if not selected:
        sys.exit("no French picture on Openverse")

    selected.sort(key=lambda item: item[0], reverse=True)
    chosen = []
    seen_titles = set()
    for candidate in selected:
        title = candidate[3].get("title", "")
        if title in seen_titles:
            continue
        seen_titles.add(title)
        chosen.append(candidate)
        if len(chosen) >= TARGET:
            break

    manifest = []
    for score_value, query, label, page, info in chosen:
        extmetadata = info.get("extmetadata", {})
        artist = (clean_artist(em_value(extmetadata, "Artist"))
                  or clean_artist(em_value(extmetadata, "Credit"))
                  or "Wikimedia Commons")
        license_name = strip_html(em_value(extmetadata, "LicenseShortName")) or "CC"
        license_name = re.sub(r"\s+at$", "", license_name, flags=re.I)
        categories = strip_html(em_value(extmetadata, "Categories"))
        quality = "quality" if QUALITY.search(categories) else "plain"

        slug = re.sub(r"[^a-z0-9]+", "-", label.casefold()).strip("-")[:50]
        digest = hashlib.sha1(page["title"].encode("utf-8")).hexdigest()[:8]
        filename = f"openverse-{len(manifest) + 1:02d}-{slug}-{digest}.jpg"
        path = PHOTOS / filename
        if not path.exists() or path.stat().st_size < 100_000:
            try:
                path.write_bytes(get_bytes(info["thumburl"]))
                print(f"downloaded {filename} ({path.stat().st_size // 1024} KiB) "
                      f"{label} [{quality}, score {score_value:.1f}]")
            except Exception as exc:
                print(f"download failed: {label}: {exc}", file=sys.stderr)
                continue
        else:
            print(f"cached {filename} {label} [{quality}]")

        source = "https://commons.wikimedia.org/wiki/" + urllib.parse.quote(
            page["title"].replace(" ", "_"))
        manifest.append({
            "src": f"photos/{filename}",
            "place": label,
            "credit": f"Photo : {artist} · {license_name}",
            "license": license_name,
            "source": source,
        })

    if not manifest:
        sys.exit("no French picture on Openverse")
    write_manifest(manifest)


def commons_metadata(pageids):
    pages = {}
    ids = sorted(pageids)
    for start in range(0, len(ids), 50):
        data = wikimedia_api({
            "action": "query",
            "pageids": "|".join(str(pageid) for pageid in ids[start:start + 50]),
            "prop": "imageinfo",
            "iiprop": "url|size|extmetadata",
            "iiurlwidth": str(THUMB_WIDTH),
        })
        for page in data.get("query", {}).get("pages", []) or []:
            pages[page.get("pageid")] = page
    return pages


def main():
    PHOTOS.mkdir(parents=True, exist_ok=True)
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source",
                        choices=("wikimedia", "france", "openverse", "unsplash"),
                        default="wikimedia")
    args = parser.parse_args()
    if args.source == "france":
        fetch_france()
    elif args.source == "openverse":
        fetch_openverse_france()
    elif args.source == "unsplash":
        fetch_unsplash()
    else:
        fetch_wikimedia()


if __name__ == "__main__":
    main()
