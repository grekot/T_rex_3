// Strona WWW na tym komputerze: budowa i serwer tylko na localhost (nic nie publikuje).
//   node tools/www.mjs --config <firebase_options.dart>   prawdziwe konto
//   node tools/www.mjs --demo                             wymyślony dom, bez konta i internetu huba
//   dodatkowo: --port 8787, --no-build (serwuje ostatnią budowę), --build-only
// Konfiguracja z --config wchodzi na czas budowy w miejsce lib/firebase_options.dart, a potem wraca poprzednia.
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, extname, join, normalize, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const APP = join(dirname(fileURLToPath(import.meta.url)), "..");
const OPTIONS = join(APP, "lib", "firebase_options.dart");
const args = process.argv.slice(2);
const has = (k) => args.includes(k);
const value = (k) => (has(k) ? args[args.indexOf(k) + 1] : undefined);
const demo = has("--demo");
const port = Number(value("--port") ?? 8787);
const out = join(APP, "build", demo ? "web_demo" : "web");

function build() {
  const config = value("--config");
  if (has("--config") && !(config && existsSync(config))) {
    console.error("Nie ma pliku konfiguracji: " + config);
    process.exit(1);
  }
  const before = existsSync(OPTIONS) ? readFileSync(OPTIONS) : null;
  const swap = config && resolve(config) !== resolve(OPTIONS);
  try {
    if (swap) copyFileSync(config, OPTIONS);
    else if (!before) spawnSync(process.execPath, [join(APP, "tools", "configure.mjs")], { stdio: "ignore" });
    const target = demo ? "tool/web_demo/main.dart" : "lib/main_web.dart";
    const r = spawnSync(`flutter build web --release -t ${target} -o "${out}"`, { cwd: APP, stdio: "inherit", shell: true });
    if (r.status !== 0) process.exitCode = r.status ?? 1;
    else if (demo) copyFileSync(join(APP, "tool", "web_demo", "demo-ewelink.html"), join(out, "demo-ewelink.html"));
    return r.status === 0;
  } finally {
    if (swap) before ? writeFileSync(OPTIONS, before) : rmSync(OPTIONS, { force: true });
  }
}

const TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".png": "image/png",
  ".otf": "font/otf",
  ".ttf": "font/ttf",
};

// Te same nagłówki co na witrynie, żeby zablokowany skrypt albo adres wyszedł już tutaj.
const HEADERS = Object.fromEntries(
  JSON.parse(readFileSync(join(APP, "firebase.json"), "utf8"))
    .hosting.headers.find((h) => h.source === "**")
    .headers.map((h) => [h.key, h.value]),
);

function serve() {
  createServer((req, res) => {
    let path;
    try {
      path = decodeURIComponent(new URL(req.url, "http://localhost").pathname);
    } catch {
      path = "/";
    }
    let file = normalize(join(out, path));
    if (file !== out && !file.startsWith(out + sep)) return res.writeHead(403).end();
    if (existsSync(file) && statSync(file).isDirectory()) file = join(file, "index.html");
    if (!existsSync(file)) return res.writeHead(404).end();
    const headers = { ...HEADERS, "Content-Type": TYPES[extname(file)] ?? "application/octet-stream" };
    if (demo && file.endsWith("demo-ewelink.html")) delete headers["Content-Security-Policy"];   // Udawana obca strona
    res.writeHead(200, headers);
    res.end(readFileSync(file));
  })
    .on("error", (e) => {
      console.error(e.code === "EADDRINUSE" ? `Port ${port} jest zajęty, podaj inny: --port 8788` : String(e));
      process.exit(1);
    })
    .listen(port, "127.0.0.1", () => console.log(`\nOtwórz http://localhost:${port}/  (koniec: Ctrl+C)`));
}

if ((has("--no-build") || build()) && !has("--build-only")) serve();
