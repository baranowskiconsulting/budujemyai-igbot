// Udawane API Meta (Graph) do próby lokalnej automatu — kontener igproba-mock w sieci próbnej (bez dostępu z zewnątrz).
// Uruchamia proba-lokalna.sh (obraz n8n, sam Node, bez zależności). Każde wywołanie -> linia JSON w /log/mock.jsonl.
//   POST /mockmeta/<id>/replies   -> {"id": "r<id>"}
//   POST /mockmeta/<id>/messages  -> {"recipient_id": …, "message_id": "m1"}; odbiorca 777 -> HTTP 400 (udany błąd)
//   GET  /mockmeta/<id>?fields=…  -> {"id": <id>, "is_user_follow_business": <id> !== "999"}
const http = require('http');
const fs = require('fs');
const LOG = '/log/mock.jsonl';

http.createServer((req, res) => {
  let dane = '';
  req.on('data', (c) => { dane += c; });
  req.on('end', () => {
    const sciezka = (req.url || '').split('?')[0];
    const auth = String(req.headers.authorization || '');
    let body = {};
    try { body = dane ? JSON.parse(dane) : {}; } catch (e) { body = { niepoprawny: dane.slice(0, 200) }; }
    let m, kod = 200, odp, rodzaj, obiekt;
    if (req.method === 'GET' && (m = sciezka.match(/^\/mockmeta\/(\d+)$/))) {
      rodzaj = 'profil'; obiekt = m[1];
      odp = { id: m[1], is_user_follow_business: m[1] !== '999' };
    } else if (req.method === 'POST' && (m = sciezka.match(/^\/mockmeta\/(\d+)\/(replies|messages)$/))) {
      rodzaj = m[2]; obiekt = m[1];
      const odbiorca = String((body.recipient || {}).id || '');
      if (rodzaj === 'replies') odp = { id: 'r' + m[1] };
      else if (odbiorca === '777') { kod = 400; odp = { error: { message: 'udany blad testowy', type: 'OAuthException', code: 100 } }; }
      else odp = { recipient_id: odbiorca || String((body.recipient || {}).comment_id || ''), message_id: 'm1' };
    } else {
      rodzaj = 'nieznane'; obiekt = sciezka; kod = 404; odp = { error: { message: 'brak' } };
    }
    fs.appendFileSync(LOG, JSON.stringify({ rodzaj, obiekt, auth, body }) + '\n');
    res.writeHead(kod, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify(odp));
  });
}).listen(8080, () => console.log('mock gotowy'));
