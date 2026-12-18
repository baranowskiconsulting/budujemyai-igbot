"""SEO dla igbot.budujemyai.pl: meta, Open Graph, ikony, JSON-LD (z FAQ na stronie), robots.txt, sitemap.xml.
Idempotentne: blok między <!-- SEO:START --> i <!-- SEO:END --> jest za każdym razem budowany od nowa.
Użycie: python -I seo.py C:/dev/budujemyai-igbot/strona
"""
import html
import json
import re
import sys
from datetime import date
from pathlib import Path

D = Path(sys.argv[1])
URL = "https://igbot.budujemyai.pl/"
DZIS = date.today().isoformat()
TYTUL = "Automat Instagram: komentarz → wiadomość → link | własny ManyChat na n8n"
OPIS = ("Własny zamiennik ManyChata na n8n: odpowiedź na każdy komentarz na Instagramie, hasło w wiadomości i link dla obserwujących. 0 zł abonamentu, wdrożenie z Claude.")
OG_TYTUL = "BudujemyAI IG Bot — własny ManyChat na n8n"
OG_OPIS = "Komentarz na Instagramie → wiadomość → hasło → link. Bez abonamentu, na oficjalnym API Meta. Wdrożenie krok po kroku z Claude."

p = D / "index.html"
s = p.read_text(encoding="utf-8")
s = re.sub(r"\n?<!-- SEO:START -->.*?<!-- SEO:END -->\n?", "\n", s, flags=re.S)

# usuwamy stare pojedyncze znaczniki, które blok SEO zastępuje
for wzor in [r'<meta name="description"[^>]*>\n?', r'<meta property="og:[^"]+"[^>]*>\n?', r'<link rel="canonical"[^>]*>\n?',
             r'<meta name="twitter:[^"]+"[^>]*>\n?', r'<meta name="robots"[^>]*>\n?', r'<meta name="author"[^>]*>\n?',
             r'<meta name="theme-color"[^>]*>\n?', r'<link rel="apple-touch-icon"[^>]*>\n?', r'<link rel="icon" type="image/png"[^>]*>\n?']:
    s = re.sub(wzor, "", s)
s = re.sub(r"<title>.*?</title>", f"<title>{html.escape(TYTUL, quote=False)}</title>", s, count=1)

# FAQ ze strony -> FAQPage
faq = []
for q, a in re.findall(r'<details><summary>(.*?)</summary><div class="a">(.*?)</div></details>', s, re.S):
    tekst = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", a))).strip()
    faq.append({"@type": "Question", "name": html.unescape(re.sub(r"<[^>]+>", "", q)).strip(),
                "acceptedAnswer": {"@type": "Answer", "text": tekst}})

autor = {"@type": "Person", "@id": "https://danielbaranowski.pl/#osoba", "name": "Daniel Baranowski",
         "url": "https://danielbaranowski.pl/", "jobTitle": "Wdrożenia AI w firmach",
         "worksFor": {"@id": "https://budujemyai.pl/#organizacja"}}
graf = [
    {"@type": "Organization", "@id": "https://budujemyai.pl/#organizacja", "name": "BudujemyAI", "url": "https://budujemyai.pl/",
     "founder": {"@id": "https://danielbaranowski.pl/#osoba"},
     "sameAs": ["https://www.youtube.com/@budujemyai", "https://www.instagram.com/budujemyai/", "https://wiedza.budujemyai.pl/"]},
    autor,
    {"@type": "WebSite", "@id": URL + "#witryna", "url": URL, "name": "BudujemyAI IG Bot", "inLanguage": "pl-PL",
     "publisher": {"@id": "https://budujemyai.pl/#organizacja"}},
    {"@type": "WebPage", "@id": URL + "#strona", "url": URL, "name": TYTUL, "description": OPIS, "inLanguage": "pl-PL",
     "isPartOf": {"@id": URL + "#witryna"}, "about": {"@id": URL + "#aplikacja"}, "author": {"@id": "https://danielbaranowski.pl/#osoba"},
     "primaryImageOfPage": {"@type": "ImageObject", "url": URL + "og.jpg", "width": 1200, "height": 630},
     "datePublished": "2026-12-02", "dateModified": DZIS},
    {"@type": "SoftwareApplication", "@id": URL + "#aplikacja", "name": "BudujemyAI IG Bot",
     "description": "Automat do Instagrama na n8n: odpowiedź pod komentarzem, wiadomość z prośbą o hasło, sprawdzenie obserwowania, "
                    "przycisk z linkiem do materiału i stałe przyciski. Własny zamiennik ManyChata.",
     "applicationCategory": "BusinessApplication", "applicationSubCategory": "Automatyzacja marketingu w social media",
     "operatingSystem": "Linux (Docker), n8n 2.45+, PostgreSQL", "inLanguage": "pl-PL",
     "license": "https://www.apache.org/licenses/LICENSE-2.0", "isAccessibleForFree": True,
     "offers": {"@type": "Offer", "price": "0", "priceCurrency": "PLN"},
     "codeRepository": "https://github.com/baranowskiconsulting/budujemyai-igbot",
     "author": {"@id": "https://danielbaranowski.pl/#osoba"}, "publisher": {"@id": "https://budujemyai.pl/#organizacja"},
     "image": URL + "og.jpg", "url": URL},
]
if faq:
    graf.append({"@type": "FAQPage", "@id": URL + "#faq", "mainEntity": faq})
ld = json.dumps({"@context": "https://schema.org", "@graph": graf}, ensure_ascii=False, indent=1).replace("</", "<\\/")

e = lambda t: html.escape(t, quote=True)
blok = f"""<!-- SEO:START -->
<meta name="description" content="{e(OPIS)}">
<meta name="robots" content="index, follow, max-image-preview:large, max-snippet:-1">
<meta name="author" content="Daniel Baranowski">
<meta name="theme-color" content="#0f141c">
<link rel="canonical" href="{URL}">
<link rel="author" href="https://danielbaranowski.pl/">
<meta property="og:type" content="website">
<meta property="og:url" content="{URL}">
<meta property="og:site_name" content="BudujemyAI IG Bot">
<meta property="og:locale" content="pl_PL">
<meta property="og:title" content="{e(OG_TYTUL)}">
<meta property="og:description" content="{e(OG_OPIS)}">
<meta property="og:image" content="{URL}og.jpg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="Makieta rozmowy w wiadomościach Instagrama: prośba o hasło, odpowiedź „baza” i dwie wiadomości z przyciskami">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{e(OG_TYTUL)}">
<meta name="twitter:description" content="{e(OG_OPIS)}">
<meta name="twitter:image" content="{URL}og.jpg">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="icon" type="image/png" sizes="192x192" href="/icon-192.png">
<script type="application/ld+json">
{ld}
</script>
<!-- SEO:END -->
"""
i = s.index("</title>") + len("</title>")
s = s[:i] + "\n" + blok.rstrip("\n") + s[i:]
s = re.sub(r"\n{3,}", "\n\n", s)
p.write_text(s, encoding="utf-8", newline="\n")

(D / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {URL}sitemap.xml\n", encoding="utf-8", newline="\n")
(D / "sitemap.xml").write_text(f"""<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>{URL}</loc><lastmod>{DZIS}</lastmod></url>
</urlset>
""", encoding="utf-8", newline="\n")
print(f"OK: tytuł {len(TYTUL)} zn., opis {len(OPIS)} zn., pytań FAQ {len(faq)}")
