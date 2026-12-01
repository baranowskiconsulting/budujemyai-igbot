"""Ręczne próby API Instagrama na serwerze z n8n (token z bazy "instagram"; token nigdy nie jest wypisywany).

Uruchomienie na serwerze:  python3 -I ~/apps/n8n/zrodla/ig-proba.py <polecenie> [argumenty]
  konto                              — kto jest zalogowany tokenem (id i nazwa konta)
  subskrybuj                         — zapisuje konto na powiadomienia: comments, messages, messaging_postbacks
  subskrypcje                        — jakie powiadomienia są włączone
  strona                             — strona FB połączona z kontem + czy jest zapisana do aplikacji (zapisuje page_id)
  subskrybuj-strone                  — zapisuje stronę FB do aplikacji (bez tego Meta NIE wysyła powiadomień;
                                       wymaga pages_manage_metadata w tokenie)
  obserwuje <user_id>                — czy osoba obserwuje konto (tokenem strony, tak jak automat)
  zdarzenia [n]                      — ostatnie n powiadomień (skrót, domyślnie 10)
  publicznie <comment_id> <tekst>    — publiczna odpowiedź pod komentarzem
  prywatna <comment_id> <tekst>      — wiadomość prywatna po komentarzu (sam tekst)
  prywatna-szybkie <comment_id>      — wiadomość po komentarzu z szybkimi odpowiedziami (czy Meta pozwala?)
  prywatna-przyciski <comment_id>    — wiadomość po komentarzu z przyciskami (czy Meta pozwala?)
  szybkie <user_id>                  — zwykła wiadomość z szybkimi odpowiedziami
  przyciski <user_id>                — zwykła wiadomość z przyciskami (link + wybór)
"""
import json
import os
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

PG = ["docker", "exec", "-i", os.environ.get("PG_C", "n8n-postgres"), "psql", "-U", "instagram", "-d", "instagram", "-tA", "-F", "\t"]


def sql(q):
    return subprocess.run(PG + ["-c", q], check=True, capture_output=True, text=True).stdout.strip()


def ustawienia():
    w = sql("select api_url, coalesce(ig_user_id,''), coalesce(access_token,'') from ustawienia where id = 1")
    api, ig_id, token = w.split("\t")
    if not token:
        sys.exit("Brak tokenu w bazie (właściciel: narzedzia\\instagram-sekrety.ps1, opcja 2).")
    return api, ig_id, token


def meta(metoda, sciezka, cialo=None, zapytanie=None):
    api, _, token = ustawienia()
    url = f"{api}/{sciezka}"
    if zapytanie:
        url += "?" + urllib.parse.urlencode(zapytanie)
    dane = json.dumps(cialo).encode() if cialo is not None else None
    req = urllib.request.Request(url, data=dane, method=metoda,
                                 headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            wynik = r.read().decode()
            print(f"HTTP {r.status}: {wynik}")
            return json.loads(wynik or "{}")
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code}: {e.read().decode()[:1500]}")
        return None


SZYBKIE = [{"content_type": "text", "title": t, "payload": p} for t, p in
           [("Sprzedaż", "wybor:sprzedaz"), ("Obsługa klienta", "wybor:obsluga"), ("Marketing", "wybor:marketing")]]
PRZYCISKI = {"attachment": {"type": "template", "payload": {
    "template_type": "button", "text": "Próba: przyciski. Który materiał wysłać?",
    "buttons": [{"type": "postback", "title": "Sprzedaż", "payload": "wybor:sprzedaz"},
                {"type": "postback", "title": "Marketing", "payload": "wybor:marketing"},
                {"type": "web_url", "title": "Strona", "url": "https://example.com"}]}}}


def strona():
    """Id strony FB połączonej z kontem i jej token (z bazy albo z /me/accounts). Token nie jest wypisywany."""
    _, ig_id, _ = ustawienia()
    pid = sql("select coalesce(page_id, '') from ustawienia where id = 1")
    if not pid:
        r = meta("GET", "me/accounts", zapytanie={"fields": "id,name,instagram_business_account"}) or {}
        pasujace = [x["id"] for x in r.get("data", []) if (x.get("instagram_business_account") or {}).get("id") == ig_id]
        if not pasujace:
            sys.exit("Nie widzę strony połączonej z kontem Instagram. Instagram -> Edytuj profil -> Strona -> połącz.")
        pid = pasujace[0]
        if pid.isdigit():
            sql(f"update ustawienia set page_id = '{pid}' where id = 1")
    api, _, token = ustawienia()
    req = urllib.request.Request(f"{api}/{pid}?fields=access_token", headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return pid, json.loads(r.read().decode())["access_token"]


def tokenem_strony(metoda, sciezka, zapytanie=None):
    api = ustawienia()[0]
    _, pt = strona()
    url = f"{api}/{sciezka}" + ("?" + urllib.parse.urlencode(zapytanie) if zapytanie else "")
    req = urllib.request.Request(url, method=metoda, headers={"Authorization": f"Bearer {pt}"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            print(f"HTTP {r.status}: {r.read().decode()}")
    except urllib.error.HTTPError as e:
        print(f"HTTP {e.code}: {e.read().decode()[:1500]}")


def wyslij(odbiorca, wiadomosc):
    _, ig_id, _ = ustawienia()
    if not ig_id:
        sys.exit("Brak ig_user_id w bazie (uruchom skrypt z kluczami jeszcze raz, opcja 2).")
    return meta("POST", f"{ig_id}/messages", {"recipient": odbiorca, "message": wiadomosc})


def main(a):
    if not a:
        sys.exit(__doc__)
    p = a[0]
    # Unified login (graph.facebook.com): /me to użytkownik systemowy; konto Instagram z assigned_instagram_accounts.
    if p == "konto":
        meta("GET", "me/assigned_instagram_accounts", zapytanie={"fields": "id,username"})
    elif p == "subskrybuj":
        meta("POST", f"{ustawienia()[1]}/subscribed_apps",
             zapytanie={"subscribed_fields": "comments,messages,messaging_postbacks"})
    elif p == "subskrypcje":
        meta("GET", f"{ustawienia()[1]}/subscribed_apps")
    elif p == "strona":
        pid, _ = strona()
        print("strona:", pid)
        tokenem_strony("GET", f"{pid}/subscribed_apps")
    elif p == "subskrybuj-strone":
        pid, _ = strona()
        # Dowolne pole wystarcza, żeby aplikacja była „zainstalowana” na stronie; obiekt webhooka w aplikacji to instagram.
        tokenem_strony("POST", f"{pid}/subscribed_apps", {"subscribed_fields": "feed"})
        tokenem_strony("GET", f"{pid}/subscribed_apps")
    elif p == "obserwuje" and len(a) == 2:
        tokenem_strony("GET", a[1], {"fields": "username,is_user_follow_business"})
    elif p == "zdarzenia":
        n = int(a[1]) if len(a) > 1 else 10
        print(sql(f"""select id, to_char(odebrano, 'MM-DD HH24:MI:SS'), pole, podpis,
            coalesce(tresc#>>'{{entry,0,changes,0,value,id}}', tresc#>>'{{entry,0,messaging,0,sender,id}}', '-'),
            left(coalesce(tresc#>>'{{entry,0,changes,0,value,text}}',
                          tresc#>>'{{entry,0,messaging,0,postback,payload}}',
                          tresc#>>'{{entry,0,messaging,0,message,quick_reply,payload}}',
                          tresc#>>'{{entry,0,messaging,0,message,text}}', ''), 60)
            from zdarzenia order by id desc limit {n}"""))
    elif p == "publicznie" and len(a) >= 3:
        meta("POST", f"{a[1]}/replies", {"message": " ".join(a[2:])})
    elif p == "prywatna" and len(a) >= 3:
        wyslij({"comment_id": a[1]}, {"text": " ".join(a[2:])})
    elif p == "prywatna-szybkie" and len(a) == 2:
        wyslij({"comment_id": a[1]}, {"text": "Próba: szybkie odpowiedzi. Czego szukasz?", "quick_replies": SZYBKIE})
    elif p == "prywatna-przyciski" and len(a) == 2:
        wyslij({"comment_id": a[1]}, PRZYCISKI)
    elif p == "szybkie" and len(a) == 2:
        wyslij({"id": a[1]}, {"text": "Próba: szybkie odpowiedzi. Czego szukasz?", "quick_replies": SZYBKIE})
    elif p == "przyciski" and len(a) == 2:
        wyslij({"id": a[1]}, PRZYCISKI)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
