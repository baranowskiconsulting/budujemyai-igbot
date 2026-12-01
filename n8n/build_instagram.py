"""Generator workflowów n8n: Instagram — komentarz -> wiadomość -> hasło -> link.

Wynik: ig1-odbior.json, ig2-rozmowa.json, ig3-porzadki.json.
Uruchomienie (na serwerze z n8n): python3 -I build_instagram.py ~/apps/n8n/zrodla
Rozmowa: docs/rozmowa.md. Ścieżka webhooka jest losowa
(ig-odbior-path.txt, 0600) — po zmianie trzeba ją zmienić w Meta.

ig1 Odbiór: GET = potwierdzenie subskrypcji (hub.verify_token z bazy); POST = podpis X-Hub-Signature-256 (HMAC SHA-256
  surowej treści, sekret A albo B) -> zapis do `zdarzenia` -> 200 -> ig2 w tle. Zły podpis -> 401, nic nie zapisujemy.
ig2 Rozmowa: komentarz (nie własny, pierwszy tej osoby pod postem) -> odpowiedź publiczna + wiadomość po komentarzu;
  wiadomość -> funkcja `decyzja()` w bazie -> materiał (po sprawdzeniu obserwowania) + stałe przyciski / prośba
  o obserwację / „nie znam hasła” / nic. Nieudane wysyłki trafiają do `wysylki` (alarm z ig3, bez danych osób).
  Echo ręcznej odpowiedzi właściciela wyłącza automat dla tej osoby.
ig3 Alarmy i porządki: co 5 minut nieudane wysyłki -> błąd -> workflow błędów (np. ntfy; bez danych osób); codziennie 04:40 `porzadki()`.
Tokeny Meta są w poświadczeniach n8n (instagram-tokeny.sh), nie w danych wykonań.
IG_POWIADOM_ID = id workflowu błędów (puste = brak); IG_BEZ_POWIADOM=1 pomija go (próba). Udawane API Meta do próby: mock_meta.js.
"""
import json
import os
import secrets
import sys
import uuid
from pathlib import Path

OUT = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
OUT.mkdir(parents=True, exist_ok=True)

# Workflow błędów n8n (np. powiadomienie ntfy/e-mail). Puste = bez workflowu błędów.
ID_POWIADOM = os.environ.get("IG_POWIADOM_ID", "").strip()
ID_ODBIOR, ID_ROZMOWA, ID_PORZADKI = "instagram1odbior", "instagram2rozmow", "instagram3porzad"
CRED_PG = {"postgres": {"id": "igPostgresBaza01", "name": "Instagram — baza (Postgres)"}}
CRED_A = {"crypto": {"id": "igSekretAplikA01", "name": "Instagram — sekret A (aplikacja Instagram)"}}
CRED_B = {"crypto": {"id": "igSekretAplikB01", "name": "Instagram — sekret B (aplikacja Meta)"}}
CRED_TOKEN = {"httpHeaderAuth": {"id": "igMetaToken00001", "name": "Instagram — token Meta (użytkownik systemowy)"}}
CRED_STRONA = {"httpHeaderAuth": {"id": "igMetaStrona0001", "name": "Instagram — token strony FB"}}


def sciezka(plik, prefiks):
    p = OUT / plik
    if not p.exists():
        old = os.umask(0o077)
        try:
            p.write_text(prefiks + secrets.token_hex(12))
        finally:
            os.umask(old)
    return p.read_text().strip()


PATH_ODBIOR = sciezka("ig-odbior-path.txt", "instagram-")

SETTINGS = {"executionOrder": "v1", "timezone": "Europe/Warsaw", "callerPolicy": "workflowsFromSameOwner",
            "saveDataErrorExecution": "all", "saveDataSuccessExecution": "all", "saveManualExecutions": True}
if ID_POWIADOM and os.environ.get("IG_BEZ_POWIADOM") != "1":
    SETTINGS["errorWorkflow"] = ID_POWIADOM


class WF:
    def __init__(self, wid, name):
        self.wid, self.name, self.nodes, self.conn = wid, name, [], {}

    def add(self, name, ntype, version, params, x, y, **extra):
        node = {"id": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{self.wid}/{name}")), "name": name, "type": ntype,
                "typeVersion": version, "position": [x, y], "parameters": params}
        node.update(extra)
        self.nodes.append(node)
        return name

    def link(self, src, dst, out=0, inp=0):
        outs = self.conn.setdefault(src, {"main": []})["main"]
        while len(outs) <= out:
            outs.append([])
        outs[out].append({"node": dst, "type": "main", "index": inp})

    def chain(self, *names):
        for a, b in zip(names, names[1:]):
            self.link(a, b)

    def save(self, fname):
        data = {"id": self.wid, "name": self.name, "nodes": self.nodes, "connections": self.conn,
                "settings": SETTINGS, "active": False, "pinData": {}}
        (OUT / fname).write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")


def code(wf, name, js, x, y, **extra):
    return wf.add(name, "n8n-nodes-base.code", 2, {"jsCode": js.strip()}, x, y, **extra)


def filtr(wf, name, warunek, x, y):
    """Przepuszcza elementy spełniające warunek JS (zmienna j = json), z jawnym parowaniem do wejścia."""
    return code(wf, name, f"""
return $input.all().map((it, i) => ({{ json: it.json, pairedItem: {{ item: i }} }}))
  .filter(({{ json: j }}) => {warunek});
""", x, y, alwaysOutputData=False)


def jesli(wf, name, wyrazenie, x, y):
    """If: wyjście 0 = prawda, 1 = fałsz."""
    return wf.add(name, "n8n-nodes-base.if", 2.2, {
        "conditions": {"options": {"caseSensitive": True, "leftValue": "", "typeValidation": "loose", "version": 2},
                       "conditions": [{"id": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{wf.wid}/{name}/w")),
                                       "leftValue": "={{ " + wyrazenie + " }}", "rightValue": True,
                                       "operator": {"type": "boolean", "operation": "true", "singleValue": True}}],
                       "combinator": "and"}, "options": {}}, x, y)


def pg(wf, name, query, params, x, y, **extra):
    """Wersja 2.8: każde {{ }} w parametrach to jedna wartość (przecinki w danych nie dzielą, pusty tekst zostaje
    pustym tekstem). Starsze wersje dzielą wynik po przecinkach i gubią puste wartości — nie zmieniać wersji w dół."""
    opts = {"queryReplacement": params} if params else {}
    return wf.add(name, "n8n-nodes-base.postgres", 2.8,
                  {"operation": "executeQuery", "query": query.strip(), "options": opts}, x, y,
                  credentials=CRED_PG, **extra)


def meta(wf, name, method, url, x, y, body=None, cred=CRED_TOKEN):
    """Wywołanie Graph API. Błąd nie zatrzymuje gałęzi: element dostaje pole `error`, a wynik idzie do dziennika."""
    p = {"method": method, "url": url, "authentication": "genericCredentialType", "genericAuthType": "httpHeaderAuth",
         "options": {"timeout": 20000}}
    if body is not None:
        p.update(sendBody=True, contentType="json", specifyBody="json", jsonBody=body)
    # Bez ponowień: wysyłka po przekroczonym czasie mogła już dojść (ponowienie = dubel), a przy onError=continue
    # n8n i tak nie ponawia. Błąd trafia do elementu (pole `error`) -> dziennik -> alarm z ig3.
    return wf.add(name, "n8n-nodes-base.httpRequest", 4.2, p, x, y, credentials=cred, onError="continueRegularOutput")


def odpowiedz_tekst(wf, name, tekst, kod, x, y):
    return wf.add(name, "n8n-nodes-base.respondToWebhook", 1.1,
                  {"respondWith": "text", "responseBody": tekst, "options": {"responseCode": kod}}, x, y)


def podpis(wf, name, pole, cred, x, y):
    return wf.add(name, "n8n-nodes-base.crypto", 2,
                  {"action": "hmac", "binaryData": True, "binaryPropertyName": "data", "type": "SHA256",
                   "dataPropertyName": pole, "encoding": "hex"}, x, y, credentials=cred,
                  onError="continueRegularOutput")  # pusta/zła treść -> brak podpisu -> 401, bez alarmu


# =====================================================================
# 1. Odbiór powiadomień Meta
# =====================================================================
WH = "Meta (powiadomienia)"
w = WF(ID_ODBIOR, "Instagram · 1 Odbiór powiadomień")
w.add(WH, "n8n-nodes-base.webhook", 2.1,
      {"multipleMethods": True, "httpMethod": ["GET", "POST"], "path": PATH_ODBIOR, "responseMode": "responseNode",
       "options": {"rawBody": True}}, 0, 300, webhookId=str(uuid.uuid5(uuid.NAMESPACE_URL, PATH_ODBIOR)))

# --- GET: potwierdzenie subskrypcji ---
pg(w, "Token weryfikacyjny", "select verify_token from ustawienia where id = 1", None, 240, 100)
code(w, "Sprawdź token", r"""
// Meta: ?hub.mode=subscribe&hub.verify_token=…&hub.challenge=…  (parser może zwrócić klucze z kropką albo obiekt hub)
const q = $(%s).first().json.query ?? {};
const pobierz = (k) => String(q['hub.' + k] ?? q.hub?.[k] ?? '');
const vt = String($input.first().json.verify_token ?? '');
const challenge = pobierz('challenge');
const ok = pobierz('mode') === 'subscribe' && vt.length >= 16 && pobierz('verify_token') === vt
  && /^[A-Za-z0-9_.-]{1,200}$/.test(challenge);
return [{ json: { ok, challenge: ok ? challenge : '' } }];
""" % json.dumps(WH), 460, 100)
jesli(w, "Token OK?", "$json.ok === true", 680, 100)
odpowiedz_tekst(w, "Odpowiedz challenge", "={{ $json.challenge }}", 200, 900, 20)
odpowiedz_tekst(w, "Odmowa (token)", "forbidden", 403, 900, 180)
w.link(WH, "Token weryfikacyjny", out=0)
w.chain("Token weryfikacyjny", "Sprawdź token", "Token OK?")
w.link("Token OK?", "Odpowiedz challenge", out=0)
w.link("Token OK?", "Odmowa (token)", out=1)

# --- POST: powiadomienie ---
podpis(w, "Podpis A", "podpis_a", CRED_A, 240, 400)
podpis(w, "Podpis B", "podpis_b", CRED_B, 240, 560)
w.add("Oba podpisy", "n8n-nodes-base.merge", 3.2,
      {"mode": "combine", "combineBy": "combineByPosition", "options": {}}, 460, 480)
code(w, "Sprawdź podpis", r"""
const wh = $(%s).first().json;
const m = $input.first().json;
const naglowek = String((wh.headers ?? {})['x-hub-signature-256'] ?? '');
// Porównanie w stałym czasie (bez modułu crypto w Code).
const rowne = (x, y) => {
  if (x.length !== y.length) return false;
  let r = 0;
  for (let i = 0; i < x.length; i++) r |= x.charCodeAt(i) ^ y.charCodeAt(i);
  return r === 0;
};
const a = 'sha256=' + String(m.podpis_a ?? ''), b = 'sha256=' + String(m.podpis_b ?? '');
const dobry = /^sha256=[0-9a-f]{64}$/.test(naglowek);
const podpis = dobry && rowne(naglowek, a) ? 'a' : (dobry && rowne(naglowek, b) ? 'b' : '');
const body = wh.body ?? {};
const obiekt = String(body.object ?? 'brak').toLowerCase().replace(/[^a-z_]/g, '').slice(0, 40) || 'brak';
// Rodzaj zdarzenia z pierwszego wpisu: changes[].field (komentarze) albo messaging[] (wiadomości, kliknięcia).
const e = (body.entry ?? [])[0] ?? {};
let pole = 'inne';
if (e.changes?.[0]?.field) pole = String(e.changes[0].field);
else if (e.messaging?.[0]) {
  const mm = e.messaging[0];
  pole = mm.postback ? 'messaging:postback' : mm.message?.is_echo ? 'messaging:echo'
    : mm.message?.quick_reply ? 'messaging:quick_reply' : mm.message ? 'messaging:message'
    : mm.reaction ? 'messaging:reaction' : mm.read ? 'messaging:read' : 'messaging:inne';
}
pole = pole.toLowerCase().replace(/[^a-z_:]/g, '').slice(0, 60) || 'inne';
// Treść jako base64: parametry zapytania n8n dzieli po przecinkach, a JSON je zawiera.
const tresc = Buffer.from(JSON.stringify(body), 'utf8').toString('base64');
return [{ json: { ok: podpis !== '', podpis, obiekt, pole, tresc } }];
""" % json.dumps(WH), 680, 480)
jesli(w, "Podpis OK?", "$json.ok === true", 900, 480)
pg(w, "Zapisz zdarzenie", """
insert into zdarzenia (obiekt, pole, podpis, tresc)
values ($1, $2, $3, convert_from(decode($4, 'base64'), 'UTF8')::jsonb)
returning id
""", "={{ $json.obiekt }},{{ $json.pole }},{{ $json.podpis }},{{ $json.tresc }}", 1120, 400)
odpowiedz_tekst(w, "Odpowiedz OK", "EVENT_RECEIVED", 200, 1340, 400)
# Meta dostaje 200 od razu; rozmowa liczy się w osobnym wykonaniu (bez czekania).
w.add("Rozmowa (w tle)", "n8n-nodes-base.executeWorkflow", 1.1,
      {"source": "database", "workflowId": {"__rl": True, "value": ID_ROZMOWA, "mode": "id"},
       "mode": "each", "options": {"waitForSubWorkflow": False}}, 1560, 400)
odpowiedz_tekst(w, "Odmowa (podpis)", "invalid signature", 401, 1120, 580)
w.link(WH, "Podpis A", out=1)
w.link(WH, "Podpis B", out=1)
w.link("Podpis A", "Oba podpisy", inp=0)
w.link("Podpis B", "Oba podpisy", inp=1)
w.chain("Oba podpisy", "Sprawdź podpis", "Podpis OK?")
w.link("Podpis OK?", "Zapisz zdarzenie", out=0)
w.link("Podpis OK?", "Odmowa (podpis)", out=1)
w.chain("Zapisz zdarzenie", "Odpowiedz OK", "Rozmowa (w tle)")
w.save("ig1-odbior.json")

# =====================================================================
# 2. Rozmowa: komentarze i wiadomości
# =====================================================================
U = "Zdarzenie i ustawienia"
w = WF(ID_ROZMOWA, "Instagram · 2 Rozmowa (komentarz → hasło → link)")
w.add("Z odbioru", "n8n-nodes-base.executeWorkflowTrigger", 1.1, {"inputSource": "passthrough"}, 0, 400)
# Oznaczenie „przetworzono” w tym samym zapytaniu: drugie uruchomienie dla tego samego zdarzenia nic nie zwróci.
pg(w, U, """
with z as (update zdarzenia set przetworzono = now() where id = $1 and przetworzono is null returning tresc)
select z.tresc, s.ig_user_id, coalesce(s.ig_username, '') as ig_username, s.api_url,
       (select json_object_agg(klucz, tresc) from teksty) as teksty,
       (select json_agg(json_build_object('type', 'web_url', 'title', napis, 'url', link) order by kolejnosc)
          from przyciski_stale) as stale
  from z, ustawienia s where s.id = 1
""", "={{ $json.id }}", 220, 400, executeOnce=True)
code(w, "Rozłóż", r"""
const z = $input.first().json;
const ig = String(z.ig_user_id ?? '');
const igName = String(z.ig_username ?? '').toLowerCase();
const liczba = (v) => /^\d{1,30}$/.test(String(v ?? '')) ? String(v) : '';
const out = [];
for (const e of (z.tresc?.entry ?? [])) {
  for (const c of (e.changes ?? [])) {
    if (c.field !== 'comments') continue;
    const v = c.value ?? {};
    const od = liczba(v.from?.id), cid = liczba(v.id), mid = liczba(v.media?.id);
    const username = String(v.from?.username ?? '').replace(/[^A-Za-z0-9._]/g, '').slice(0, 40);
    // Własne komentarze (także ręczne odpowiedzi właściciela) pomijamy po id konta, id wpisu i nazwie; niepełne dane też.
    if (!od || !cid || !mid || od === ig || od === String(e.id ?? '') || (igName && username.toLowerCase() === igName)) continue;
    out.push({ json: { typ: 'komentarz', igsid: od, comment_id: cid, media_id: mid, username } });
  }
  for (const m of (e.messaging ?? [])) {
    const tekst = m.message?.text;
    if (typeof tekst !== 'string' || !tekst.trim()) continue;
    const b64 = Buffer.from(tekst.slice(0, 1000), 'utf8').toString('base64');
    if (m.message?.is_echo) {
      // Echo = wiadomość wysłana z Twojego konta: przez automat albo ręcznie przez właściciela (sprawdza to funkcja reczna()).
      const do_ = liczba(m.recipient?.id);
      if (do_ && do_ !== ig) out.push({ json: { typ: 'echo', igsid: do_, tekst_b64: b64 } });
      continue;
    }
    const od = liczba(m.sender?.id);
    if (!od || od === ig) continue;
    out.push({ json: { typ: 'wiadomosc', igsid: od, mid: String(m.message?.mid ?? '').slice(0, 300), tekst_b64: b64 } });
  }
}
return out;
""", 440, 400)
filtr(w, "Komentarze", "j.typ === 'komentarz'", 660, 240)
filtr(w, "Wiadomości", "j.typ === 'wiadomosc'", 660, 620)
filtr(w, "Echa", "j.typ === 'echo'", 660, 1000)
pg(w, "Ręczna odpowiedź?", "select reczna($1, convert_from(decode($2, 'base64'), 'UTF8')) as reczna",
   "={{ $json.igsid }},{{ $json.tekst_b64 }}", 880, 1000)
w.chain("Echa", "Ręczna odpowiedź?")
w.chain("Z odbioru", U, "Rozłóż")
w.link("Rozłóż", "Komentarze")
w.link("Rozłóż", "Wiadomości")
w.link("Rozłóż", "Echa")

# Wspólne: kontekst do wysyłek (adres API, konto, teksty, stałe przyciski).
KONTEKST = r"""
const u = $(%s).first().json;
const t = u.teksty ?? {};
const ctx = { api: u.api_url, ig: u.ig_user_id, t, stale: u.stale ?? [] };
""" % json.dumps(U)

# --- komentarz ---
pg(w, "Pierwszy pod postem?", """
select nowy_komentarz($1, $2, $3, nullif($4, '')) as nowy, $2::text as igsid, $3::text as comment_id
""", "={{ $json.media_id }},{{ $json.igsid }},{{ $json.comment_id }},{{ $json.username }}", 880, 240)
code(w, "Do wysłania (komentarz)", KONTEKST + r"""
const odp = [t.odp_1, t.odp_2, t.odp_3].filter(Boolean);
return $input.all().map((it, i) => ({ json: { ...ctx, igsid: it.json.igsid, comment_id: it.json.comment_id,
  nowy: it.json.nowy, odp: odp[Math.floor(Math.random() * odp.length)] }, pairedItem: { item: i } }))
  .filter(({ json: j }) => j.nowy === true);
""", 1100, 240)
meta(w, "Odpowiedź publiczna", "POST", "={{ $json.api }}/{{ $json.comment_id }}/replies", 1320, 240,
     body="={{ JSON.stringify({ message: $json.odp }) }}")
meta(w, "Wiadomość po komentarzu", "POST", "={{ $('Do wysłania (komentarz)').item.json.api }}/{{ $('Do wysłania (komentarz)').item.json.ig }}/messages",
     1540, 240, body="={{ JSON.stringify({ recipient: { comment_id: $('Do wysłania (komentarz)').item.json.comment_id }, "
                     "message: { text: $('Do wysłania (komentarz)').item.json.t.powitanie } }) }}")
code(w, "Wynik (komentarz)", r"""
const blad = (e) => e ? [e.message, e.description].filter(Boolean).join(' / ').replace(/[\r\n]/g, ' ').slice(0, 300) || 'blad' : '';
return $input.all().map((it, i) => {
  const ctx = $('Do wysłania (komentarz)').itemMatching(i).json;
  const pub = $('Odpowiedź publiczna').itemMatching(i).json;
  const b = [blad(pub.error) && ('publiczna: ' + blad(pub.error)), blad(it.json.error) && ('wiadomosc: ' + blad(it.json.error))]
    .filter(Boolean).join(' | ');
  return { json: { igsid: ctx.igsid, rodzaj: 'komentarz', haslo: '', ok: b === '', blad: b }, pairedItem: { item: i } };
});
""", 1760, 240)

# --- wiadomość ---
pg(w, "Decyzja", """
select d.akcja, coalesce(d.haslo, '') as haslo, d.przycisk, d.link, $1::text as igsid
  from decyzja($1, convert_from(decode($2, 'base64'), 'UTF8'), $3) d
""", "={{ $json.igsid }},{{ $json.tekst_b64 }},{{ $json.mid }}", 880, 620)
code(w, "Materiał?", KONTEKST + r"""
return $input.all().map((it, i) => ({ json: { ...ctx, ...it.json }, pairedItem: { item: i } }))
  .filter(({ json: j }) => j.akcja === 'material');
""", 1100, 520)
code(w, "Nieznane hasło?", KONTEKST + r"""
return $input.all().map((it, i) => ({ json: { ...ctx, ...it.json }, pairedItem: { item: i } }))
  .filter(({ json: j }) => j.akcja === 'nieznane');
""", 1100, 820)
meta(w, "Obserwuje?", "GET", "={{ $json.api }}/{{ $json.igsid }}?fields=is_user_follow_business", 1320, 520,
     cred=CRED_STRONA)
code(w, "Obserwujący", r"""
// Nieudane sprawdzenie (błąd albo brak pola) nie blokuje materiału — lepiej wysłać link niż zgubić osobę —
// ale wysyłka trafia do dziennika jako nieudana, więc alarm (ig3) da znać, że sprawdzanie nie działa.
return $input.all().map((it, i) => {
  const f = it.json.is_user_follow_business;
  const zle = it.json.error || typeof f !== 'boolean';
  return { json: { ...$('Materiał?').itemMatching(i).json, obs: f !== false || !!it.json.error,
    sprawdzenie_blad: zle ? String(it.json.error?.description ?? it.json.error?.message ?? 'brak pola is_user_follow_business').slice(0, 150) : '' },
    pairedItem: { item: i } };
}).filter(({ json: j }) => j.obs);
""", 1540, 440)
code(w, "Nieobserwujący", r"""
return $input.all().map((it, i) => ({ json: { ...$('Materiał?').itemMatching(i).json,
    nie: !it.json.error && it.json.is_user_follow_business === false }, pairedItem: { item: i } }))
  .filter(({ json: j }) => j.nie);
""", 1540, 620)

PRZYCISKI = ("={{ JSON.stringify({ recipient: { id: $json.igsid }, message: { attachment: { type: 'template', payload: "
             "{ template_type: 'button', text: %s, buttons: %s } } } }) }}")
meta(w, "Materiał (A)", "POST", "={{ $json.api }}/{{ $json.ig }}/messages", 1760, 440,
     body=PRZYCISKI % ("$json.t.material", "[{ type: 'web_url', url: $json.link, title: $json.przycisk }]"))
meta(w, "Dalej (B)", "POST", "={{ $('Obserwujący').item.json.api }}/{{ $('Obserwujący').item.json.ig }}/messages", 1980, 440,
     body=PRZYCISKI.replace("$json.", "$('Obserwujący').item.json.") % (
         "$('Obserwujący').item.json.t.dalej", "$('Obserwujący').item.json.stale"))
code(w, "Wynik (materiał)", r"""
const blad = (e) => e ? [e.message, e.description].filter(Boolean).join(' / ').replace(/[\r\n]/g, ' ').slice(0, 300) || 'blad' : '';
return $input.all().map((it, i) => {
  const c = $('Obserwujący').itemMatching(i).json;
  const a = $('Materiał (A)').itemMatching(i).json;
  const b = [blad(a.error) && ('A: ' + blad(a.error)), blad(it.json.error) && ('B: ' + blad(it.json.error)),
             c.sprawdzenie_blad && ('obserwowanie: ' + c.sprawdzenie_blad)].filter(Boolean).join(' | ');
  // Materiał (A) doszedł = osoba obsłużona, nawet gdy B albo sprawdzenie zawiodło.
  return { json: { igsid: c.igsid, rodzaj: 'material', haslo: c.haslo, ok: !a.error && !it.json.error && !c.sprawdzenie_blad,
                   obsluzony: !a.error, blad: b }, pairedItem: { item: i } };
});
""", 2200, 440)
pg(w, "Obsłużony", "select obsluzony($1)", "={{ $json.igsid }}", 2640, 260)
filtr(w, "Tylko obsłużeni", "j.obsluzony === true", 2420, 260)
filtr(w, "Materiał nie doszedł", "j.obsluzony === false", 2420, 340)
# Rezerwacja materiału (10 min) zwalniana, gdy nie poszedł: osoba może napisać hasło jeszcze raz od razu.
pg(w, "Zwolnij (błąd)", "select zwolnij($1, $2)", "={{ $json.igsid }},{{ $json.haslo }}", 2640, 340)
pg(w, "Zwolnij (nieobserwujący)", "select zwolnij($1, $2)", "={{ $json.igsid }},{{ $json.haslo }}", 1760, 720)

meta(w, "Prośba o obserwację", "POST", "={{ $json.api }}/{{ $json.ig }}/messages", 1760, 620,
     body="={{ JSON.stringify({ recipient: { id: $json.igsid }, message: { text: $json.t.obserwuj } }) }}")
code(w, "Wynik (obserwuj)", r"""
const blad = (e) => e ? [e.message, e.description].filter(Boolean).join(' / ').replace(/[\r\n]/g, ' ').slice(0, 300) || 'blad' : '';
return $input.all().map((it, i) => ({ json: { igsid: $('Nieobserwujący').itemMatching(i).json.igsid, rodzaj: 'obserwuj',
  haslo: $('Nieobserwujący').itemMatching(i).json.haslo, ok: !it.json.error, blad: blad(it.json.error) }, pairedItem: { item: i } }));
""", 1980, 620)

meta(w, "Nie znam hasła", "POST", "={{ $json.api }}/{{ $json.ig }}/messages", 1320, 820,
     body=PRZYCISKI % ("$json.t.nieznane", "$json.stale"))
code(w, "Wynik (nieznane)", r"""
const blad = (e) => e ? [e.message, e.description].filter(Boolean).join(' / ').replace(/[\r\n]/g, ' ').slice(0, 300) || 'blad' : '';
return $input.all().map((it, i) => ({ json: { igsid: $('Nieznane hasło?').itemMatching(i).json.igsid, rodzaj: 'nieznane',
  haslo: '', ok: !it.json.error, blad: blad(it.json.error) }, pairedItem: { item: i } }));
""", 1540, 820)

# Dziennik. Alarm o nieudanych wysyłkach daje ig3 co 5 minut (rzucenie błędu tutaj przerwałoby resztę zdarzenia).
for n, (x, y) in {"Dziennik (komentarz)": (1980, 240), "Dziennik (materiał)": (2640, 440),
                  "Dziennik (obserwuj)": (2200, 620), "Dziennik (nieznane)": (1760, 820)}.items():
    pg(w, n, "insert into wysylki (igsid, rodzaj, haslo, ok, blad) values ($1, $2, nullif($3, ''), $4, nullif($5, '')) "
             "returning ok",
       "={{ $json.igsid }},{{ $json.rodzaj }},{{ $json.haslo }},{{ $json.ok }},{{ $json.blad }}", x, y)

w.chain("Komentarze", "Pierwszy pod postem?", "Do wysłania (komentarz)", "Odpowiedź publiczna", "Wiadomość po komentarzu",
        "Wynik (komentarz)", "Dziennik (komentarz)")
w.chain("Wiadomości", "Decyzja")
w.link("Decyzja", "Materiał?")
w.link("Decyzja", "Nieznane hasło?")
w.chain("Materiał?", "Obserwuje?")
w.link("Obserwuje?", "Obserwujący")
w.link("Obserwuje?", "Nieobserwujący")
w.chain("Obserwujący", "Materiał (A)", "Dalej (B)", "Wynik (materiał)", "Dziennik (materiał)")
w.chain("Wynik (materiał)", "Tylko obsłużeni", "Obsłużony")
w.chain("Wynik (materiał)", "Materiał nie doszedł", "Zwolnij (błąd)")
w.link("Nieobserwujący", "Zwolnij (nieobserwujący)")
w.chain("Nieobserwujący", "Prośba o obserwację", "Wynik (obserwuj)", "Dziennik (obserwuj)")
w.chain("Nieznane hasło?", "Nie znam hasła", "Wynik (nieznane)", "Dziennik (nieznane)")
w.save("ig2-rozmowa.json")

# =====================================================================
# 3. Porządki (codziennie)
# =====================================================================
w = WF(ID_PORZADKI, "Instagram · 3 Alarmy i porządki")
w.add("Co 5 minut", "n8n-nodes-base.scheduleTrigger", 1.2, {"rule": {"interval": [{"field": "minutes", "minutesInterval": 5}]}}, 0, 0)
pg(w, "Nieudane wysyłki", "select * from do_zgloszenia()", None, 220, 0)
code(w, "Alarm", r"""
// Bez danych osób: liczba, rodzaje i treść pierwszego błędu Meta. Rzucony błąd -> workflow błędów (IG_POWIADOM_ID), jeśli jest ustawiony.
const z = $input.first()?.json;
if (z && Number(z.ile) > 0) throw new Error(`Instagram: ${z.ile} nieudanych wysyłek (${z.rodzaje}): ${z.pierwszy_blad ?? ''}`);
return [];
""", 440, 0)
w.chain("Co 5 minut", "Nieudane wysyłki", "Alarm")
w.add("Codziennie 04:40", "n8n-nodes-base.scheduleTrigger", 1.2,
      {"rule": {"interval": [{"field": "days", "daysInterval": 1, "triggerAtHour": 4, "triggerAtMinute": 40}]}}, 0, 200)
pg(w, "Porządki", "select porzadki() as wynik", None, 220, 200)
w.chain("Codziennie 04:40", "Porządki")
w.save("ig3-porzadki.json")

print("workflowy OK:", ", ".join(sorted(p.name for p in OUT.glob("ig[0-9]-*.json"))))
