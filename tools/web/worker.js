// Download page of Noom Remote: https://noomremote.prawutnoom.workers.dev
//   GET /                    the page
//   GET /download/setup      302 -> the latest file on GitHub, also /portable, /source and /checksums
// A new version needs no change here: tools/publish.ps1 uploads it together with latest.json.
const RELEASES = 'https://github.com/prawutnoom/noomremote-releases/releases';
const LATEST = `${RELEASES}/latest/download/`;
const FILES = {
  setup: 'NoomRemote-Setup.exe',
  portable: 'NoomRemote-Portable.exe',
  'mac-arm64': 'NoomRemote-mac-arm64.dmg',
  'mac-x86_64': 'NoomRemote-mac-x86_64.dmg',
  source: 'NoomRemote-source.zip',
  checksums: 'SHA256SUMS.txt',
};

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const size = (n) => (n > 0 ? ` · ${(n / 1048576).toFixed(1)} MB` : '');

async function latest() {
  try {
    const r = await fetch(`${LATEST}latest.json`, { cf: { cacheTtl: 60, cacheEverything: true } });
    return r.ok ? await r.json() : {};
  } catch {
    return {};
  }
}

// Only when the version has the file. Both are shown, because a browser does not tell the chip.
const mac = (r) => [['arm64', 'ชิป Apple (M1 ขึ้นไป)'], ['x86_64', 'ชิป Intel']].filter(([arch]) => r[`mac_${arch}_size`] > 0);

const page = (r) => `<!doctype html><html lang="th"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Noom Remote</title>
<meta name="description" content="รีโมทคอมพิวเตอร์ของตัวเองสำหรับ Windows 10/11 และ Mac ภาพลื่น คัดลอกและลากไฟล์ข้ามเครื่องได้">
<link rel="icon" href="/icon.svg"><style>
*{box-sizing:border-box}body{margin:0;padding:24px 0;min-height:100vh;display:grid;place-items:center;background:#121315;color:#f0f2f4;font:16px/1.6 "Segoe UI","Noto Sans Thai",sans-serif}
main{width:min(560px,92vw);padding:36px;border:1px solid #2f3338;border-radius:18px;background:#1b1d20}
header{display:flex;gap:14px;align-items:center}header img{width:46px;height:46px}
h1{margin:0;font-size:1.7rem;line-height:1.2}h1 span{color:#3dd6a5}.ver{margin:0;color:#9aa0a6;font-size:.95rem}.notes{margin:1.1rem 0 0;color:#d3d7db}
.btns{display:grid;gap:12px;margin:22px 0}.btn{display:flex;justify-content:space-between;align-items:center;gap:12px;padding:14px 18px;border-radius:12px;background:#3dd6a5;color:#0b1512;font-weight:600;text-decoration:none}
.btn:hover{background:#63e6be}.btn small{font-weight:500;opacity:.75;white-space:nowrap}.btn.ghost{background:transparent;color:#3dd6a5;border:1px solid #2b6b5c}.btn.ghost:hover{border-color:#3dd6a5}
a:focus-visible{outline:2px solid #f0f2f4;outline-offset:2px}
ol{margin:0;padding-left:1.2rem;color:#9aa0a6;font-size:.92rem}li+li{margin-top:.35rem}b{color:#f0f2f4}
footer{margin-top:22px;padding-top:16px;border-top:1px solid #2f3338;color:#9aa0a6;font-size:.82rem}footer a{color:#9aa0a6}ol a{color:#3dd6a5}footer p{margin:0 0 .35rem}
@media(max-width:480px){main{padding:26px 20px}}
</style></head><body><main>
<header><img src="/icon.svg" alt=""><div><h1><span>Noom</span> Remote</h1>
<p class="ver">${r.version ? `เวอร์ชัน ${esc(r.version)} · ` : ''}Windows 10/11 (64 บิต)${mac(r).length ? ' และ Mac' : ''}</p></div></header>
<p class="notes">${esc(r.notes || 'รีโมทคอมพิวเตอร์ของตัวเอง ภาพลื่น คัดลอกและลากไฟล์ข้ามเครื่องได้')}</p>
<div class="btns">
<a class="btn" href="/download/setup">ดาวน์โหลดสำหรับ Windows<small>.exe${size(r.setup_size)}</small></a>
<a class="btn ghost" href="/download/portable">Windows แบบไม่ต้องติดตั้ง<small>.exe${size(r.portable_size)}</small></a>
${mac(r).map(([arch, chip]) => `<a class="btn" href="/download/mac-${arch}">ดาวน์โหลดสำหรับ Mac ${chip}<small>.dmg${size(r[`mac_${arch}_size`])}</small></a>`).join('\n')}
</div>
<ol>
<li>ลงโปรแกรมนี้ <b>ทั้งสองเครื่อง</b> ใช้กับ RustDesk หรือโปรแกรมรีโมทอื่นไม่ได้</li>
<li>ถ้า Windows เตือน ให้กด “ข้อมูลเพิ่มเติม” → “เรียกใช้ต่อไป”</li>
${mac(r).length ? '<li>Mac: เปิดไฟล์ .dmg แล้วลาก NoomRemote ไปที่ Applications ถ้า Mac ไม่ยอมเปิด ให้ไปที่ <b>System Settings</b> → <b>Privacy &amp; Security</b> → <b>Open Anyway</b> ดูรุ่นชิปได้ที่เมนู Apple → <b>About This Mac</b></li>' : ''}
<li>ลง <a href="https://tailscale.com/download">Tailscale</a> ทั้งสองเครื่อง แล้วเข้าระบบด้วยบัญชีเดียวกัน</li>
<li>คัดลอกเลข Tailscale ที่ขึ้นต้นด้วย 100 จากหน้าหลักของอีกเครื่องมาใส่ แล้วกด <b>เชื่อมต่อ</b> ไม่ต้องใส่กุญแจหรือรหัสผ่าน</li>
<li>ทุกเครื่องในเครือข่าย Tailscale ของคุณควบคุมกันได้ ปิดได้ที่ <b>ตั้งค่า</b> → <b>การเข้าถึงผ่าน Tailscale</b></li>
</ol>
<footer>
<p>Windows: ถ้าเคยโหลดแล้วและไฟล์ใหม่ชื่อลงท้ายด้วย (1) ให้ลบไฟล์เก่าแล้วโหลดใหม่ ไม่อย่างนั้นจะเปิดแบบไม่ติดตั้ง</p>
<p>ดัดแปลงจาก <a href="https://github.com/rustdesk/rustdesk">RustDesk</a> 1.5.5 ไม่ใช่โปรแกรมทางการและไม่เกี่ยวข้องกับ Purslane Tech Pte. Ltd. สัญญาอนุญาต AGPL-3.0 ไม่มีการรับประกัน</p>
<p><a href="/download/source">Source code ของรุ่นนี้</a> · <a href="/download/checksums">SHA-256</a> · <a href="${RELEASES}">รุ่นก่อนหน้า</a></p>
</footer></main></body></html>`;

const ICON = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" fill="none" stroke-width="9" stroke-linecap="round">
  <rect width="64" height="64" rx="14" fill="#1b1d20"/>
  <path d="M19 18L45 46" stroke="#1f9d78"/>
  <path d="M19 18L19 46" stroke="#3dd6a5"/>
  <path d="M45 18L45 46" stroke="#3dd6a5"/>
</svg>`;

const headers = (type, cache) => ({
  'content-type': `${type}; charset=utf-8`,
  'cache-control': cache,
  'content-security-policy': "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  'x-content-type-options': 'nosniff',
  'referrer-policy': 'no-referrer',
});

export default {
  async fetch(request) {
    if (request.method !== 'GET' && request.method !== 'HEAD') return new Response('Method not allowed', { status: 405 });
    const path = new URL(request.url).pathname;
    if (path === '/') return new Response(page(await latest()), { headers: headers('text/html', 'no-cache') });
    if (path === '/icon.svg') return new Response(ICON, { headers: headers('image/svg+xml', 'public, max-age=86400') });
    const file = path.startsWith('/download/') && Object.hasOwn(FILES, path.slice(10)) && FILES[path.slice(10)];
    if (file) return new Response(null, { status: 302, headers: { location: LATEST + file, 'cache-control': 'no-store' } });
    return new Response('Not found', { status: 404 });
  },
};
