#!/usr/bin/env python3
"""Builds assets/data/free_books.json: the free edition of the library, from
Sefaria's public data export (https://github.com/Sefaria/Sefaria-Export).

For each book: its Sefaria title and place in the export, the Hebrew and the
English edition used, with their licences, and how many sections it has. The
texts themselves are fetched by the app (lib/core/free_texts.dart).

An edition is used only if its own licence lets a free app show it (LICENCES);
the first of the preferences below that is there, is so licensed and covers
the book wins.

    python3 tool/build_free_books.py <cache directory>
"""
import concurrent.futures, hashlib, json, os, re, sys, urllib.parse, urllib.request

EXPORT = 'https://storage.googleapis.com/sefaria-export/'
LICENCES = {'Public Domain': 'Public Domain', 'PD': 'Public Domain', 'CC0': 'CC0', 'CC-BY': 'CC BY', 'CC-BY-SA': 'CC BY-SA', 'CC-BY-NC': 'CC BY-NC'}
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
cache = sys.argv[1]
os.makedirs(cache, exist_ok=True)

WD = 'William Davidson Edition - English'
EDITIONS = {  # shelf: (Hebrew, English), best first
    'talmud-bavli': (['William Davidson Edition - Vocalized Aramaic'], [WD]),
    'mishnios': (['Torat Emet 357', 'Mishnah, ed. Romm, Vilna 1913'], [WD, 'The Mishna with Obadiah Bartenura by Rabbi Shraga Silverstein', 'Mishnah Yomit by Dr. Joshua Kulp']),
    'torah': (['Miqra according to the Masorah', "Tanach with Ta'amei Hamikra"], ['Metsudah Chumash, Metsudah Publications, 2009', 'The Koren Jerusalem Bible']),
    'nach': (['Miqra according to the Masorah', "Tanach with Ta'amei Hamikra"], ['The Koren Jerusalem Bible', 'The Holy Scriptures: A New Translation (JPS 1917)']),
    'rambam': (['Torat Emet 363', 'Torat Emet 370', 'Wikisource Mishneh Torah'], ['Mishneh Torah, trans. by Eliyahu Touger. Jerusalem, Moznaim Pub. c1986-c2007']),
    'halachah': (['Torat Emet 357', 'Wikisource Kitzur Shulchan Aruch - Menukad'], ['Kitzur Shulchan Aruch, trans. Rabbi Avrohom Davis, Metsudah Pub., 1996']),
}


def get(path):
    local = os.path.join(cache, hashlib.sha1(path.encode()).hexdigest() + '.json')
    if not os.path.exists(local):
        with urllib.request.urlopen(EXPORT + urllib.parse.quote(path), timeout=90) as r:
            data = r.read()
        with open(local, 'wb') as f:
            f.write(data)
    with open(local) as f:
        return json.load(f)


def listing(prefix):
    local = os.path.join(cache, 'list-' + hashlib.sha1(prefix.encode()).hexdigest() + '.json')
    if not os.path.exists(local):
        names, token = [], ''
        while True:
            url = 'https://storage.googleapis.com/storage/v1/b/sefaria-export/o?fields=nextPageToken,items(name)&prefix=' + urllib.parse.quote(prefix) + (f'&pageToken={token}' if token else '')
            with urllib.request.urlopen(url, timeout=60) as r:
                page = json.load(r)
            names += [i['name'] for i in page.get('items', [])]
            token = page.get('nextPageToken')
            if not token:
                break
        with open(local, 'w') as f:
            json.dump(names, f)
    with open(local) as f:
        return json.load(f)


# The catalog's spelling of a name, from Sefaria's.
BAVLI = dict(zip(
    'Berakhot Shabbat Eruvin Pesachim Yoma Sukkah Beitzah Rosh_Hashanah Taanit Megillah Moed_Katan Chagigah Yevamot Ketubot Nedarim Nazir Sotah Gittin Kiddushin Bava_Kamma Bava_Metzia Bava_Batra Sanhedrin Makkot Shevuot Avodah_Zarah Horayot Zevachim Menachot Chullin Bekhorot Arakhin Temurah Keritot Meilah Tamid Niddah'.split(),
    'berachos shabbos eruvin pesachim yoma succah beitzah rosh_hashanah taanis megillah moed_katan chagigah yevamos kesubos nedarim nazir sotah gittin kiddushin bava_kamma bava_metzia bava_basra sanhedrin makkos shevuos avodah_zarah horayos zevachim menachos chullin bechoros arachin temurah kereisos meilah tamid niddah'.split()))
MISHNAH = dict(zip(
    'Berakhot Peah Demai Kilayim Sheviit Terumot Maasrot Maaser_Sheni Challah Orlah Bikkurim Shabbat Eruvin Pesachim Shekalim Yoma Sukkah Beitzah Rosh_Hashanah Taanit Megillah Moed_Katan Chagigah Yevamot Ketubot Nedarim Nazir Sotah Gittin Kiddushin Bava_Kamma Bava_Metzia Bava_Batra Sanhedrin Makkot Shevuot Eduyot Avodah_Zarah Avot Horayot Zevachim Menachot Chullin Bekhorot Arakhin Temurah Keritot Meilah Tamid Middot Kinnim Kelim Oholot Negaim Parah Tahorot Mikvaot Niddah Makhshirin Zavim Tevul_Yom Yadayim Oktzin'.split(),
    'berachos peah demai kilayim sheviis terumos maasros maaser-sheni challah orlah bikkurim shabbos eruvin pesachim shekalim yoma succah beitzah rosh-hashana taanis megillah moed-katan chagigah yevamos kesubos nedarim nazir sotah gittin kiddushin bava-kamma bava-metzia bava-basra sanhedrin makkos shevuos eduyos avodah-zarah avos horayos zevachim menachos chullin bechoros arachin temurah kereisos meilah tamid middos kinnim keilim oholos negaim parah tohoros mikvaos niddah machshirin zavim tvul-yom yadayim uktzin'.split()))
TANACH = [('Genesis', 'Bereishis'), ('Exodus', 'Shemos'), ('Leviticus', 'Vayikra'), ('Numbers', 'Bamidbar'), ('Deuteronomy', 'Devarim'),
          ('Joshua', 'Yehoshua'), ('Judges', 'Shoftim'), ('I Samuel', 'Shmuel I'), ('II Samuel', 'Shmuel II'), ('I Kings', 'Melachim I'), ('II Kings', 'Melachim II'),
          ('Isaiah', 'Yeshayah'), ('Jeremiah', 'Yirmiyah'), ('Ezekiel', 'Yechezkel'), ('Hosea', 'Hoshea'), ('Joel', 'Yoel'), ('Amos', 'Amos'), ('Obadiah', 'Ovadiah'),
          ('Jonah', 'Yonah'), ('Micah', 'Michah'), ('Nahum', 'Nachum'), ('Habakkuk', 'Chavakuk'), ('Zephaniah', 'Tzephaniah'), ('Haggai', 'Chaggai'), ('Zechariah', 'Zechariah'), ('Malachi', 'Malachi'),
          ('Psalms', 'Tehillim'), ('Proverbs', 'Mishlei'), ('Job', 'Iyov'), ('Song of Songs', 'Shir HaShirim'), ('Ruth', 'Rus'), ('Lamentations', 'Eichah'), ('Ecclesiastes', 'Koheles'), ('Esther', 'Esther'),
          ('Daniel', 'Daniel'), ('Ezra', 'Ezra'), ('Nehemiah', 'Nechemiah'), ('I Chronicles', 'Divrei HaYamim I'), ('II Chronicles', 'Divrei HaYamim II')]

catalog = json.load(open(os.path.join(HERE, 'assets/data/books.json')))['books']
titles = {(b['category'], b['slug']): b['title'] for b in catalog if b['lang'] in ('english', 'hebrew')}
dirs = {}
for top in ['json/Talmud/Bavli/Seder ', 'json/Mishnah/Seder ', 'json/Tanakh/Torah/', 'json/Tanakh/Prophets/', 'json/Tanakh/Writings/', 'json/Halakhah/Mishneh Torah/', 'json/Halakhah/Kitzur Shulchan Arukh/']:
    for n in listing(top):
        m = re.match(r'(.*)/([^/]+)/(Hebrew|English)/([^/]+)\.json$', n)
        if m:
            dirs.setdefault((top.split('/')[1] + '/' + top.split('/')[2].split(' ')[0], m[2]), {'dir': m[1] + '/' + m[2], 'Hebrew': [], 'English': []})[m[3]].append(m[4])

jobs = []
def job(shelf, key, title, slug, name, editions, id_):
    d = next((v for (t, s), v in dirs.items() if s == title and t.startswith(key)), None)
    if d is None:
        print('MISSING', shelf, title, file=sys.stderr)
        return
    jobs.append(dict(shelf=shelf, title=title, slug=slug, name=name, editions=editions, id=id_, dir=d))

for i, (s, f) in enumerate(BAVLI.items(), 1):
    job('talmud-bavli', 'Talmud', s.replace('_', ' '), f.replace('_', '-'), titles.get(('talmud-bavli', f.replace('_', '-')), f.replace('_', ' ').title()), 'talmud-bavli', f'SEF-T{i:02}')
for i, (s, f) in enumerate(MISHNAH.items(), 1):
    job('mishnios', 'Mishnah', 'Pirkei Avot' if s == 'Avot' else 'Mishnah ' + {'Taanit': "Ta'anit"}.get(s, s.replace('_', ' ')), f, titles[('mishnios', f)], 'mishnios', f'SEF-M{i:02}')
for i, (s, n) in enumerate(TANACH, 1):
    job('torah-chumash', 'Tanakh', s, re.sub('[^a-z]+', '-', n.lower()), n, 'torah' if i <= 5 else 'nach', f'SEF-N{i:02}')
r = sorted(s for (t, s) in dirs if t.startswith('Halakhah/Mishneh') and s.startswith('Mishneh Torah, ') and 'Overview' not in s)
for i, s in enumerate(r, 1):
    n = s[len('Mishneh Torah, '):]
    job('rambam', 'Halakhah/Mishneh', s, re.sub('[^a-z0-9]+', '-', n.lower()).strip('-'), n, 'rambam', f'SEF-R{i:02}')
job('halachah', 'Halakhah/Kitzur', 'Kitzur Shulchan Arukh', 'kitzur-shulchan-aruch', 'Kitzur Shulchan Aruch', 'halachah', 'SEF-K01')


def size(section):
    return sum(1 for s in section if (s if isinstance(s, str) else ''.join(map(str, s))).strip()) if isinstance(section, list) else 0


def pick(d, side, wanted):
    for name in wanted:
        # The export shortens and strips names now and then.
        # Itself before any that only begins like it: another edition may.
        found = next((v for v in d[side] if v == name), None) or next((v for v in d[side] if v.startswith(name) or name.replace('"', '').startswith(v[:60])), None)
        if not found:
            continue
        data = get(f"{d['dir']}/{side}/{found}.json")
        if not isinstance(data.get('text'), list) or data.get('license') not in LICENCES:
            continue
        lengths = [size(s) for s in data['text']]
        if sum(lengths):
            return {'file': f'{side}/{found}', 'version': data['versionTitle'], 'licence': LICENCES[data['license']]}, lengths, data
    return None, None, None


def build(j):
    he, hl, hd = pick(j['dir'], 'Hebrew', EDITIONS[j['editions']][0])
    en, el, _ = pick(j['dir'], 'English', EDITIONS[j['editions']][1])
    if he is None:
        return j, None
    sections = [i for i, n in enumerate(hl) if n]
    matched = sum(1 for i in sections if el and i < len(el) and el[i] and abs(el[i] - hl[i]) <= max(1, hl[i] // 4))
    out = {'sku': j['id'], 'shelf': j['shelf'], 'slug': j['slug'], 'title': j['name'], 'heTitle': hd.get('heTitle', ''), 'sefaria': j['title'], 'dir': j['dir']['dir'], 'he': he}
    if en:
        out['en'] = en
    runs, start = [], None
    for i in sections:
        if start is None or i != prev + 1:
            if start is not None:
                runs.append([start, prev])
            start = i
        prev = i
    runs.append([start, prev])
    out['sections'] = runs
    return j, (out, matched, len(sections))


with concurrent.futures.ThreadPoolExecutor(4) as pool:
    done = list(pool.map(build, jobs))
books = []
for j, result in done:
    if result is None:
        print('NO TEXT', j['shelf'], j['title'], j['dir']['Hebrew'][:6], file=sys.stderr)
        continue
    b, matched, total = result
    if 'en' not in b or matched < total * 0.9:
        print(f"PARTIAL {b['shelf']} {b['sefaria']}: English for {matched}/{total}", None if 'en' in b else j['dir']['English'][:8], file=sys.stderr)
    books.append(b)
with open(os.path.join(HERE, 'assets/data/free_books.json'), 'w') as f:
    f.write('[\n' + ',\n'.join(json.dumps(b, ensure_ascii=False) for b in books) + '\n]\n')
from collections import Counter
print(Counter(b['shelf'] for b in books), Counter((b['shelf'], b[s]['version'][:46], b[s]['licence']) for b in books for s in ('he', 'en') if s in b))
