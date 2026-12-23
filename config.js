// ATTOB Shared Supabase Config & Helpers
// Replace SUPABASE_URL and SUPABASE_ANON_KEY with your actual Supabase project credentials.
const SUPABASE_CONFIG = {
  url: "https://pozzzzhfcmuqebexiblg.supabase.co",
  anonKey: "sb_publishable_hhe_vRftzPjKpm9HB0NoNg_VfysI9iQ"
};

const ADMIN_FEE = 1300;
const LEADER_FEE = 700;
const MAX_LEADERS = 10;
const DEFAULT_GROUPS = ["গৃহত্যাগী ট্যুর এন্ড ট্রাভেল"];
const DEFAULT_PAYMENT_INFO = {
  bkash: "",
  nagad: "",
  rocket: "",
  dbbl: "",
  city_bank: ""
};

const toBn = (n) => String(n).replace(/\d/g, d => "০১২৩৪৫৬৭৮৯"[d]);

function escapeHtml(str) {
  return String(str ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function isSupabaseConfigured() {
  return (
    SUPABASE_CONFIG.url &&
    SUPABASE_CONFIG.anonKey &&
    !SUPABASE_CONFIG.url.includes("YOUR_PROJECT_REF") &&
    !SUPABASE_CONFIG.anonKey.includes("YOUR_SUPABASE_ANON_KEY")
  );
}

function showToast(msg) {
  const t = document.getElementById('toast');
  if (!t) return;
  t.textContent = msg;
  t.classList.add('show');
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => t.classList.remove('show'), 2200);
}

function fallbackCopy(text) {
  const ta = document.createElement('textarea');
  ta.value = text;
  ta.style.position = 'fixed';
  ta.style.top = '-9999px';
  document.body.appendChild(ta);
  ta.select();
  let ok = false;
  try { ok = document.execCommand('copy'); } catch (e) {}
  document.body.removeChild(ta);
  return ok;
}

function copyText(text, btn) {
  const onSuccess = () => {
    const old = btn.textContent;
    btn.textContent = "Copied!";
    btn.classList.add('copied');
    showToast("কপি হয়েছে: " + text);
    setTimeout(() => { btn.textContent = old; btn.classList.remove('copied'); }, 1500);
  };
  if (navigator.clipboard && window.isSecureContext) {
    navigator.clipboard.writeText(text).then(onSuccess).catch(() => fallbackCopy(text) && onSuccess());
  } else if (fallbackCopy(text)) onSuccess();
}

async function sbRequest(path, { method = "GET", body = null, token = null, prefer = null } = {}) {
  if (!isSupabaseConfigured()) {
    throw new Error("Supabase কনফিগারেশন সেট করা হয়নি (config.js দেখুন)।");
  }
  const headers = {
    "apikey": SUPABASE_CONFIG.anonKey,
    "Authorization": `Bearer ${token || SUPABASE_CONFIG.anonKey}`,
    "Content-Type": "application/json"
  };
  if (prefer) headers["Prefer"] = prefer;

  const res = await fetch(`${SUPABASE_CONFIG.url}${path}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : null
  });

  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch (e) { json = text; }

  if (!res.ok) {
    const msg = (json && (json.message || json.msg || json.error_description)) || `HTTP ${res.status}`;
    throw new Error(msg);
  }
  return json;
}

async function sha256Hex(str) {
  const val = String(str ?? "").trim();
  if (window.crypto && window.crypto.subtle && window.isSecureContext) {
    const enc = new TextEncoder().encode(val);
    const buf = await crypto.subtle.digest("SHA-256", enc);
    return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, "0")).join("");
  }
  let h1 = 0x811c9dc5, h2 = 0x01000193;
  for (let i = 0; i < val.length; i++) {
    const c = val.charCodeAt(i);
    h1 ^= c; h1 = Math.imul(h1, 0x01000193);
    h2 ^= c; h2 = Math.imul(h2, 0x85ebca6b);
  }
  return ("local_" + (h1 >>> 0).toString(16).padStart(8, "0") + (h2 >>> 0).toString(16).padStart(8, "0"));
}

function normalizePhone(phone) {
  const bnMap = { "০":"0","১":"1","২":"2","৩":"3","৪":"4","৫":"5","৬":"6","৭":"7","৮":"8","৯":"9" };
  const converted = String(phone || "").replace(/[০-৯]/g, d => bnMap[d]);
  return converted.replace(/[^0-9+]/g, "").trim();
}

function formatBnDate(isoOrStr) {
  if (!isoOrStr) return "-";
  const d = new Date(isoOrStr);
  if (Number.isNaN(d.getTime())) return String(isoOrStr);
  return d.toLocaleString("bn-BD");
}
