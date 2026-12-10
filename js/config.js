// ═══════════════════════════════════════════════
//  CONFIG — Supabase init + AWS S3 helpers
//  Load AFTER supabase-js CDN, BEFORE all other app scripts.
// ═══════════════════════════════════════════════

/* ── SUPABASE INIT ── */
const SUPABASE_URL = "https://sfzbrygqpodjinhpagaz.supabase.co";
const SUPABASE_KEY = "sb_publishable_h1rmGWdbBlMWPhkKugtOQw_6tP5ArtI";

// Public profile link detect karo
const __profileParam = new URLSearchParams(location.search).get('profile');
window.isPublicProfileView = !!__profileParam;

/* ── AWS S3 HELPERS ── */
const S3_EDGE_URL = 'https://sfzbrygqpodjinhpagaz.supabase.co/functions/v1/get-s3-url';
// Signed URLs belong to the current authenticated account and app session only.
const s3UrlCache = new Map();
let s3CacheAccountId = null;
let s3CacheAppEpoch = null;
let s3CacheGeneration = 0;
let s3AuthGeneration = 0;

function clearS3UrlCache() {
  s3UrlCache.clear();
  s3CacheAccountId = null;
  s3CacheAppEpoch = null;
  s3CacheGeneration++;
  s3AuthGeneration++;
}

async function s3Upload(file, folder) {
  // ✅ FIX: Session token lo, anon key nahi
  const { data: { session } } = await supaClient.auth.getSession();
  if (!session) throw new Error('User not logged in');

  const safeName = file.name.replace(/[^a-zA-Z0-9.-]/g, '_');
  const fileName = `${folder}/${CU.id}_${Date.now()}_${safeName}`;

  // Step 1: Edge Function se presigned upload URL lo
  const res = await fetch(S3_EDGE_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${session.access_token}`
    },
    body: JSON.stringify({ action: 'upload', fileName, fileType: file.type })
  });
  if (!res.ok) throw new Error(`S3 URL Error: ${res.status}`);
  const { uploadUrl, key } = await res.json();

  // Step 2: Directly PUT to S3
  const uploadRes = await fetch(uploadUrl, {
    method: 'PUT',
    headers: { 'Content-Type': file.type },
    body: file
  });
  if (!uploadRes.ok) throw new Error(`S3 Upload Error: ${uploadRes.status}`);

  return key; // ← Yeh DB mein store hoga
}

async function s3GetUrl(fileKey) {
  if (!fileKey) return null;
  if (/\/projects\/[A-Za-z0-9_-]+\/(preview|final|chat|source)\//.test(String(fileKey))) {
    throw Error('Project media must use the project-scoped verified signer.');
  }
  // Never return a cached URL before checking the current session.
  const startGeneration = s3AuthGeneration;
  const appEpoch = window._accountSessionEpoch || 0;
  const { data, error } = await supaClient.auth.getSession();
  if (startGeneration !== s3AuthGeneration || appEpoch !== (window._accountSessionEpoch || 0)) return null;
  const session = data?.session;
  const accountId = session?.user?.id;
  if (error || !accountId || !session.access_token) {
    clearS3UrlCache();
    return null;
  }
  if (s3CacheAccountId !== accountId || s3CacheAppEpoch !== appEpoch) {
    s3UrlCache.clear();
    s3CacheGeneration++;
    s3CacheAccountId = accountId;
    s3CacheAppEpoch = appEpoch;
  }
  const generation = s3CacheGeneration;
  const key = String(fileKey);
  const cached = s3UrlCache.get(key);
  if (cached && cached.expiry > Date.now()) return cached.url;
  s3UrlCache.delete(key);

  const res = await fetch(S3_EDGE_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${session.access_token}`
    },
    body: JSON.stringify({ action: 'download', fileKey })
  });
  if (!res.ok) { console.error('[S3] get-s3-url DOWNLOAD failed — HTTP ' + res.status + ' (check Edge Function CORS / origin allowlist for this domain)'); return null; }
  const { downloadUrl } = await res.json();
  // A response issued to the previous account must never populate the new cache.
  const stillCurrent = () => generation === s3CacheGeneration &&
    accountId === s3CacheAccountId && appEpoch === (window._accountSessionEpoch || 0);
  if (!stillCurrent()) return null;
  const latest = await supaClient.auth.getSession();
  if (!stillCurrent() || latest.error || latest.data?.session?.user?.id !== accountId ||
      !latest.data?.session?.access_token) return null;
  if (typeof downloadUrl !== 'string' || !downloadUrl) return null;
  s3UrlCache.set(key, { url: downloadUrl, expiry: Date.now() + 13 * 60 * 1000 });
  return downloadUrl;
}

// S3 key detect karo (http URL nahi hai to key hai)
function isS3Key(str) {
  return str && !str.startsWith('http') && !str.startsWith('blob:');
}

let supaClient;
try {
  if (!window.supabaseClient) {
    supaClient = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY);
    window.supabaseClient = supaClient;
  } else {
    supaClient = window.supabaseClient;
  }
  // Synchronous callback: do not call Supabase auth methods inside it.
  supaClient.auth.onAuthStateChange((event, session) => {
    if (event === 'SIGNED_OUT' ||
        (s3CacheAccountId !== null && session?.user?.id !== s3CacheAccountId)) {
      clearS3UrlCache();
    }
  });
  console.log("✅ Supabase client initialized");
} catch (e) {
  console.warn("Supabase init failed:", e);
  supaClient = null;
}