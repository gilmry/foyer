// Client ttyd minimal (gate `cockpit-console`) : ouvre le terminal, s'authentifie, tape une ligne,
// attend, ferme. ttyd exige l'en-tête Authorization dès la poignée de main WebSocket, que le client
// WebSocket de node n'envoie pas : la poignée de main et les trames sont écrites ici (RFC 6455).
// Protocole ttyd : sous-protocole « tty », premier message JSON {AuthToken, columns, rows}, puis
// « 0 » + données pour l'entrée clavier.
//   node - <url ws> <utilisateur> <mot de passe> <ligne à taper>   (script sur l'entrée standard)
const http = require("node:http");
const crypto = require("node:crypto");
const [url, user, pass, ligne] = process.argv.slice(2);
const jeton = Buffer.from(`${user}:${pass}`).toString("base64");
const echec = (m) => { console.error(`session : ${m}`); process.exit(1); };
setTimeout(() => echec("délai dépassé"), 15000);

function trame(texte) {  // trame texte masquée (client → serveur)
  const charge = Buffer.from(texte);
  const n = charge.length;
  const entete = n < 126 ? Buffer.from([0x81, 0x80 | n])
    : Buffer.from([0x81, 0x80 | 126, n >> 8, n & 0xff]);
  const masque = crypto.randomBytes(4);
  const corps = Buffer.alloc(n);
  for (let i = 0; i < n; i++) corps[i] = charge[i] ^ masque[i % 4];
  return Buffer.concat([entete, masque, corps]);
}

const u = new URL(url.replace(/^ws/, "http"));
const req = http.request({
  host: u.hostname, port: u.port, path: u.pathname, headers: {
    Connection: "Upgrade", Upgrade: "websocket", "Sec-WebSocket-Version": "13",
    "Sec-WebSocket-Key": crypto.randomBytes(16).toString("base64"),
    "Sec-WebSocket-Protocol": "tty", Authorization: `Basic ${jeton}`,
  },
});
req.on("response", (r) => echec(`poignée de main refusée : HTTP ${r.statusCode}`));
req.on("error", (e) => echec(e.message));
req.on("upgrade", (_r, socket) => {
  socket.on("data", () => {});  // la sortie du terminal n'est pas lue
  socket.write(trame(JSON.stringify({ AuthToken: jeton, columns: 120, rows: 30 })));
  // tmux met un instant à s'attacher : la ligne part après.
  setTimeout(() => socket.write(trame("0" + ligne + "\r")), 2500);
  setTimeout(() => { socket.write(Buffer.from([0x88, 0x80, 0, 0, 0, 0])); socket.end(); process.exit(0); }, 5000);
});
req.end();
