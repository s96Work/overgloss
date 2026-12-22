#!/usr/bin/env python3
"""Spike: how well does Tesseract read UI text in scripts Apple Vision lacks?

Results and limits: docs/09-language-support.md. Written for Ubuntu.

  apt-get install tesseract-ocr libpango1.0-bin fonts-noto-core fonts-noto-cjk python3-pil
  apt-get download language-pack-gnome-XX-base    # XX = each key of LANGS
  dpkg-deb -x <each .deb> WORK/x
  WORK/td: eng and every model in LANGS from tesseract-ocr/tessdata_fast,
           except ben, which comes from tesseract-ocr/tessdata_best

  ocr_scripts.py WORK clean    # error rate at 26 px, 150 lines per language
  ocr_scripts.py WORK small    # the same at 13 px, enlarged 2x before reading
  ocr_scripts.py WORK mixed    # lines containing English or digits
  ocr_scripts.py WORK digits   # are appended numbers read exactly?
  ocr_scripts.py WORK pick     # does OCR confidence identify the script?

Add a comma-separated list, such as "ko,bn", to test only those languages.

The input strings belong to GTK (LGPL) and GNOME Files (GPL). Never commit them,
or pictures of them, to this repository.
"""
import gettext, glob, os, random, re, subprocess, sys, unicodedata
from concurrent.futures import ThreadPoolExecutor

from PIL import Image

LANGS = {  # language: (Tesseract model, Noto font)
    "bn": ("ben", "Bengali"), "as": ("asm", "Bengali"), "hi": ("hin", "Devanagari"),
    "mr": ("mar", "Devanagari"), "ne": ("nep", "Devanagari"), "ta": ("tam", "Tamil"),
    "te": ("tel", "Telugu"), "kn": ("kan", "Kannada"), "ml": ("mal", "Malayalam"),
    "gu": ("guj", "Gujarati"), "pa": ("pan", "Gurmukhi"), "or": ("ori", "Oriya"),
    "si": ("sin", "Sinhala"), "he": ("heb", "Hebrew"), "fa": ("fas", "Arabic"),
    "el": ("ell", ""), "ka": ("kat", "Georgian"), "am": ("amh", "Ethiopic"),
    "km": ("khm", "Khmer"), "my": ("mya", "Myanmar"), "ko": ("kor", "CJK KR"),
}
# One model per script; a pick is right if the language is in the model's list.
SCRIPTS = {"ben": "bn as", "hin": "hi mr ne", "tam": "ta", "tel": "te", "kan": "kn",
           "mal": "ml", "guj": "gu", "pan": "pa", "ori": "or", "sin": "si", "heb": "he",
           "fas": "fa", "ell": "el", "kat": "ka", "amh": "am", "khm": "km", "mya": "my",
           "kor": "ko", "eng": "en"}
WORK, MODE = os.path.abspath(sys.argv[1]), sys.argv[2]
if len(sys.argv) > 3:
    LANGS = {k: LANGS[k] for k in sys.argv[3].split(",")}
for _, script in LANGS.values():  # a missing font would silently be replaced by another
    family = f"Noto Sans {script}".strip()
    found = subprocess.run(["fc-match", family, "family"], capture_output=True, text=True).stdout
    assert family in found, f"font not installed: {family}"
ENV = dict(os.environ, OMP_THREAD_LIMIT="1", TESSDATA_PREFIX=f"{WORK}/td")
os.makedirs(f"{WORK}/img", exist_ok=True)


def norm(s):
    s = "".join(c for c in unicodedata.normalize("NFC", s) if unicodedata.category(c) != "Cf")
    return re.sub(r"\s+", " ", s).strip()


def distance(a, b):
    prev = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        cur = [i]
        for j, y in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[-1] + 1, prev[j - 1] + (x != y)))
        prev = cur
    return prev[-1]


def samples(lang, count, mixed=False):
    found = set()
    for f in glob.glob(f"{WORK}/x/usr/share/locale-langpack/{lang}/LC_MESSAGES/*.mo"):
        if re.search(r"/(gtk[34]0|nautilus)", f):
            for v in gettext.GNUTranslations(open(f, "rb"))._catalog.values():
                if (isinstance(v, str) and 12 <= len(v) <= 60
                        and not re.search(r'[%{}<>_&\n\\|"“”„«»/…]', v)
                        and bool(re.search("[A-Za-z0-9]", v)) == mixed
                        and re.search(r"[^\W\d_A-Za-z]", v)):
                    found.add(norm(v))
    out = sorted(found)
    random.Random(1).shuffle(out)
    return out[:count]


def render(lang, i, text, px, enlarge=False):
    path = f"{WORK}/img/{MODE}-{lang}-{i}-{px}.png"
    font = f"Noto Sans {LANGS[lang][1]}".strip()
    subprocess.run(["pango-view", "--no-display", "-q", f"--font={font} {px}px", "--dpi=96",
                    "--margin=8", "-t", text, "-o", path], check=True, stderr=subprocess.DEVNULL)
    if enlarge:
        im = Image.open(path).convert("L")
        im.resize((im.width * 2, im.height * 2), Image.LANCZOS).save(path)
    return path


def tesseract(path, model, *extra, psm="7"):
    # psm 7 = one line. psm 6 invents junk from marks above and below the line.
    return subprocess.run(["tesseract", path, "-", "-l", model, "--psm", psm, *extra],
                          env=ENV, capture_output=True, text=True, check=True).stdout


def read(path, model):
    # psm 7 sometimes returns nothing for a perfectly clear line; psm 13 rescues most.
    return norm(tesseract(path, model)) or norm(tesseract(path, model, psm="13"))


def interval(pairs):
    """95% bootstrap interval of the error rate, resampling lines."""
    rng = random.Random(2)
    rates = []
    for _ in range(500):
        pick_ = rng.choices(pairs, k=len(pairs))
        rates.append(100 * sum(e for e, _ in pick_) / sum(n for _, n in pick_))
    rates.sort()
    return rates[12], rates[487]


def error_rates(jobs, variants):
    def run(job):
        lang, path, text, name, model = job
        return lang, name, distance(text, read(path, model)), len(text)
    out = {}
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for lang, name, e, n in pool.map(run, jobs):
            out.setdefault(lang, {}).setdefault(name, []).append((e, n))
    print("lang lines  " + "  ".join(f"{v:>18}" for v in variants) + "   error rate %, 95% interval")
    for lang, res in out.items():
        cells = []
        for v in variants:
            lo, hi = interval(res[v])
            rate = 100 * sum(e for e, _ in res[v]) / sum(n for _, n in res[v])
            cells.append(f"{rate:5.1f} [{lo:4.1f}-{hi:4.1f}]")
        print(f"{lang:4} {len(res[variants[0]]):4}  " + "  ".join(f"{c:>18}" for c in cells))


def clean(px=26, enlarge=False):
    jobs = []
    for l in LANGS:
        for i, s in enumerate(samples(l, 150)):
            p = render(l, i, s, px, enlarge)
            jobs += [(l, p, s, "alone", LANGS[l][0]), (l, p, s, "+eng", LANGS[l][0] + "+eng")]
    error_rates(jobs, ["alone", "+eng"])


def small():
    clean(13, True)


def mixed():
    jobs = []
    for l in LANGS:
        for i, s in enumerate(samples(l, 40, mixed=True)):
            p = render(l, i, s, 26)
            jobs += [(l, p, s, "alone", LANGS[l][0]), (l, p, s, "+eng", LANGS[l][0] + "+eng")]
    error_rates(jobs, ["alone", "+eng"])


def digits():
    def run(job):
        lang, path, name, model = job
        got = read(path, model)
        return lang, name, "27.3" in got and "1,540" in got
    jobs = []
    for l in LANGS:
        for i, s in enumerate(samples(l, 40)):
            p = render(l, i, s + " 27.3 (1,540)", 26)
            jobs += [(l, p, "alone", LANGS[l][0]), (l, p, "+eng", LANGS[l][0] + "+eng")]
    out = {}
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for lang, name, ok in pool.map(run, jobs):
            out.setdefault(lang, {}).setdefault(name, []).append(ok)
    print("lang  alone  +eng   lines of 40 with both numbers right")
    for lang, r in out.items():
        print(f"{lang:4} {sum(r['alone']):5} {sum(r['+eng']):5}")


def pick():
    def run(job):
        key, path, model = job
        rows = [r.split("\t") for r in tesseract(path, model, "-c", "tessedit_create_tsv=1").splitlines()[1:]]
        words = [(float(r[10]), len(r[11])) for r in rows if len(r) > 11 and r[11].strip()]
        chars = sum(n for _, n in words)
        return key, (sum(c * n for c, n in words) / chars if chars else 0), model
    jobs = [((l, i), render(l, i, s, 26), m) for l in LANGS
            for i, s in enumerate(samples(l, 6)) for m in SCRIPTS]
    best = {}
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        for key, conf, model in pool.map(run, jobs):
            best[key] = max(best.get(key, (-1, "")), (conf, model))
    wrong = [(k[0], m) for k, (_, m) in best.items() if k[0] not in SCRIPTS[m].split()]
    print(f"right script: {len(best) - len(wrong)} of {len(best)}; wrong: {wrong}")


{"clean": clean, "small": small, "mixed": mixed, "digits": digits, "pick": pick}[MODE]()
