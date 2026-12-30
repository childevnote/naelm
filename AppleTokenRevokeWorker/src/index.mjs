const JSON_HEADERS = { "content-type": "application/json; charset=utf-8" };
const APPLE_ISSUER = "https://appleid.apple.com";
const APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys";
const JWKS_CACHE_TTL_MS = 10 * 60 * 1000;
const RATE_LIMIT_MAX_REQUESTS = 10;
const RATE_LIMIT_WINDOW_SECONDS = 60;
const MAX_USER_ID_LENGTH = 256;
const MAX_AUTH_CODE_LENGTH = 2048;
const MAX_IDENTITY_TOKEN_LENGTH = 8192;

let jwksCache = { keys: null, fetchedAt: 0 };

export default {
  fetch: (request, env, ctx) => handleRequest(request, env, ctx),
};

export async function handleRequest(request, env, options = {}) {
  const { pathname } = new URL(request.url);

  if (request.method !== "POST") {
    return jsonResponse(405, { error: "Method Not Allowed" });
  }

  const missingEnv = validateEnv(env);
  if (missingEnv) {
    return jsonResponse(500, { error: "Server misconfigured" });
  }

  if (pathname !== "/apple/store-token" && pathname !== "/apple/revoke") {
    return jsonResponse(404, { error: "Not Found" });
  }

  const body = await parseJson(request);
  if (!body || typeof body !== "object") {
    return jsonResponse(400, { error: "Invalid JSON" });
  }

  const ip = request.headers.get("cf-connecting-ip") || "unknown";
  const rateLimitUserPart = typeof body.userID === "string" ? body.userID.slice(0, MAX_USER_ID_LENGTH) : "anon";
  const allowed = await checkRateLimit(env, pathname, `${ip}|${rateLimitUserPart}`, options.now);
  if (!allowed) {
    return jsonResponse(429, { error: "Too Many Requests" });
  }

  if (pathname === "/apple/store-token") {
    return handleStoreToken(body, env, options);
  }

  return handleRevoke(body, env, options);
}

async function handleStoreToken(body, env, options) {
  const { userID, authorizationCode, identityToken } = body;
  if (!isValidString(userID, MAX_USER_ID_LENGTH) || !isValidString(authorizationCode, MAX_AUTH_CODE_LENGTH)) {
    return jsonResponse(400, { error: "Invalid request parameters" });
  }
  if (!isValidString(identityToken, MAX_IDENTITY_TOKEN_LENGTH)) {
    return jsonResponse(401, { error: "Missing or invalid identityToken" });
  }

  const authCheck = await verifyAppleIdentityToken(identityToken, userID, env, options);
  if (!authCheck.ok) {
    return jsonResponse(authCheck.status, { error: authCheck.error });
  }

  const tokenResponse = await exchangeAuthorizationCode(authorizationCode, env);
  if (!tokenResponse.ok) {
    return jsonResponse(502, { error: "Apple token exchange failed" });
  }

  if (!tokenResponse.refreshToken) {
    return jsonResponse(502, { error: "Apple token exchange failed" });
  }

  if (tokenResponse.idToken) {
    const idCheck = await verifyAppleIdentityToken(tokenResponse.idToken, userID, env, options);
    if (!idCheck.ok) {
      return jsonResponse(idCheck.status === 403 ? 403 : 502, { error: "Invalid Apple token response" });
    }
  }

  const key = await tokenStoreKey(userID);
  await env.APPLE_TOKEN_KV.put(key, tokenResponse.refreshToken);

  return jsonResponse(200, { stored: true });
}

async function handleRevoke(body, env, options) {
  const { userID, authorizationCode, identityToken } = body;
  if (!isValidString(userID, MAX_USER_ID_LENGTH)) {
    return jsonResponse(400, { error: "Invalid request parameters" });
  }
  if (authorizationCode !== undefined && authorizationCode !== null && !isValidString(authorizationCode, MAX_AUTH_CODE_LENGTH)) {
    return jsonResponse(400, { error: "Invalid request parameters" });
  }
  if (!isValidString(identityToken, MAX_IDENTITY_TOKEN_LENGTH)) {
    return jsonResponse(401, { error: "Missing or invalid identityToken" });
  }

  const authCheck = await verifyAppleIdentityToken(identityToken, userID, env, options);
  if (!authCheck.ok) {
    return jsonResponse(authCheck.status, { error: authCheck.error });
  }

  const key = await tokenStoreKey(userID);
  let refreshToken = await env.APPLE_TOKEN_KV.get(key);

  if (!refreshToken && authorizationCode) {
    const tokenResponse = await exchangeAuthorizationCode(authorizationCode, env);
    if (!tokenResponse.ok) {
      return jsonResponse(502, { error: "Apple token exchange failed" });
    }
    if (tokenResponse.idToken) {
      const idCheck = await verifyAppleIdentityToken(tokenResponse.idToken, userID, env, options);
      if (!idCheck.ok) {
        return jsonResponse(idCheck.status === 403 ? 403 : 502, { error: "Invalid Apple token response" });
      }
    }
    refreshToken = tokenResponse.refreshToken || "";
  }

  if (!refreshToken) {
    return jsonResponse(404, { error: "No token available" });
  }

  const revokeResult = await revokeToken(refreshToken, env);
  if (!revokeResult.ok) {
    return jsonResponse(502, { error: "Apple revoke failed" });
  }

  await env.APPLE_TOKEN_KV.delete(key);
  return jsonResponse(200, { revoked: true });
}

export async function verifyAppleIdentityToken(identityToken, expectedUserID, env, options = {}) {
  try {
    const parts = String(identityToken).split(".");
    if (parts.length !== 3) {
      return { ok: false, status: 401, error: "Invalid identityToken" };
    }

    const header = decodeJwtSegment(parts[0]);
    const payload = decodeJwtSegment(parts[1]);
    if (!header || !payload || header.alg !== "RS256" || typeof header.kid !== "string") {
      return { ok: false, status: 401, error: "Invalid identityToken" };
    }

    const nowSeconds = Math.floor((options.now ?? Date.now()) / 1000);
    if (payload.iss !== APPLE_ISSUER) {
      return { ok: false, status: 401, error: "Invalid identityToken" };
    }
    const audValid =
      payload.aud === env.APPLE_CLIENT_ID ||
      (Array.isArray(payload.aud) && payload.aud.includes(env.APPLE_CLIENT_ID));
    if (!audValid) {
      return { ok: false, status: 401, error: "Invalid identityToken" };
    }
    if (typeof payload.exp !== "number" || payload.exp <= nowSeconds - 60) {
      return { ok: false, status: 401, error: "Expired identityToken" };
    }

    const keys = await getAppleJWKS(options);
    const jwk = keys.find((k) => k.kid === header.kid && k.kty === "RSA");
    if (!jwk) {
      return { ok: false, status: 401, error: "Invalid identityToken" };
    }

    const cryptoKey = await crypto.subtle.importKey(
      "jwk",
      jwk,
      { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
      false,
      ["verify"]
    );
    const signingInput = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
    const signature = base64urlDecodeBytes(parts[2]);
    const validSig = await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      cryptoKey,
      signature,
      signingInput
    );
    if (!validSig) {
      return { ok: false, status: 401, error: "Invalid identityToken" };
    }

    if (typeof payload.sub !== "string" || payload.sub !== expectedUserID) {
      return { ok: false, status: 403, error: "Subject mismatch" };
    }

    return { ok: true, claims: payload };
  } catch {
    return { ok: false, status: 401, error: "Invalid identityToken" };
  }
}

async function getAppleJWKS(options = {}) {
  if (typeof options.jwksProvider === "function") {
    return options.jwksProvider();
  }
  const now = options.now ?? Date.now();
  if (jwksCache.keys && now - jwksCache.fetchedAt < JWKS_CACHE_TTL_MS) {
    return jwksCache.keys;
  }
  const response = await fetch(APPLE_JWKS_URL);
  if (!response.ok) {
    throw new Error("Failed to fetch Apple JWKS");
  }
  const data = await response.json();
  if (!data || !Array.isArray(data.keys)) {
    throw new Error("Malformed Apple JWKS");
  }
  jwksCache = { keys: data.keys, fetchedAt: now };
  return data.keys;
}

async function checkRateLimit(env, endpoint, identifier, nowMs) {
  const now = nowMs ?? Date.now();
  const windowBucket = Math.floor(now / 1000 / RATE_LIMIT_WINDOW_SECONDS);
  const digest = await sha256Hex(identifier);
  const key = `ratelimit:${endpoint}:${digest}:${windowBucket}`;
  const raw = await env.APPLE_TOKEN_KV.get(key);
  const count = raw ? Number.parseInt(raw, 10) || 0 : 0;
  if (count >= RATE_LIMIT_MAX_REQUESTS) {
    return false;
  }
  await env.APPLE_TOKEN_KV.put(key, String(count + 1), {
    expirationTtl: RATE_LIMIT_WINDOW_SECONDS * 2,
  });
  return true;
}

async function exchangeAuthorizationCode(code, env) {
  const clientSecret = await createClientSecret(env);
  const body = new URLSearchParams({
    client_id: env.APPLE_CLIENT_ID,
    client_secret: clientSecret,
    grant_type: "authorization_code",
    code,
  });

  const response = await fetch("https://appleid.apple.com/auth/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body,
  });

  if (!response.ok) {
    return { ok: false };
  }

  let payload;
  try {
    payload = await response.json();
  } catch {
    return { ok: false };
  }
  return {
    ok: true,
    refreshToken: payload.refresh_token,
    accessToken: payload.access_token,
    idToken: payload.id_token,
  };
}

async function revokeToken(token, env) {
  const clientSecret = await createClientSecret(env);
  const body = new URLSearchParams({
    client_id: env.APPLE_CLIENT_ID,
    client_secret: clientSecret,
    token,
    token_type_hint: "refresh_token",
  });

  const response = await fetch("https://appleid.apple.com/auth/revoke", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body,
  });

  if (!response.ok) {
    return { ok: false };
  }

  return { ok: true };
}

async function createClientSecret(env) {
  const now = Math.floor(Date.now() / 1000);
  const payload = {
    iss: env.APPLE_TEAM_ID,
    iat: now,
    exp: now + 300,
    aud: APPLE_ISSUER,
    sub: env.APPLE_CLIENT_ID,
  };

  const header = {
    alg: "ES256",
    kid: env.APPLE_KEY_ID,
    typ: "JWT",
  };

  const encodedHeader = base64urlEncode(JSON.stringify(header));
  const encodedPayload = base64urlEncode(JSON.stringify(payload));
  const signingInput = `${encodedHeader}.${encodedPayload}`;

  const key = await importPrivateKey(env.APPLE_PRIVATE_KEY);
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput)
  );

  const encodedSignature = base64urlEncodeBytes(new Uint8Array(signature));
  return `${signingInput}.${encodedSignature}`;
}

async function importPrivateKey(pem) {
  const cleaned = pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");

  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }

  return crypto.subtle.importKey(
    "pkcs8",
    bytes.buffer,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );
}

async function tokenStoreKey(userID) {
  return `refresh:${await sha256Hex(userID)}`;
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value)
  );
  return toHex(new Uint8Array(digest));
}

function isValidString(value, maxLength) {
  return typeof value === "string" && value.length > 0 && value.length <= maxLength;
}

function base64urlEncode(value) {
  const bytes = new TextEncoder().encode(value);
  return base64urlEncodeBytes(bytes);
}

function base64urlEncodeBytes(bytes) {
  let binary = "";
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function base64urlDecodeBytes(segment) {
  const base64 = String(segment).replace(/-/g, "+").replace(/_/g, "/");
  const padded = base64.padEnd(base64.length + ((4 - (base64.length % 4)) % 4), "=");
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function decodeJwtSegment(segment) {
  try {
    const bytes = base64urlDecodeBytes(segment);
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return null;
  }
}

function toHex(bytes) {
  return Array.from(bytes)
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

async function parseJson(request) {
  try {
    return await request.json();
  } catch {
    return null;
  }
}

function validateEnv(env) {
  const required = ["APPLE_CLIENT_ID", "APPLE_TEAM_ID", "APPLE_KEY_ID", "APPLE_PRIVATE_KEY", "APPLE_TOKEN_KV"];
  for (const name of required) {
    if (!env || !env[name]) {
      return name;
    }
  }
  return null;
}

export function decodeJwtPayload(jwt) {
  try {
    const parts = String(jwt).split(".");
    if (parts.length < 2) return null;
    return decodeJwtSegment(parts[1]);
  } catch {
    return null;
  }
}

function jsonResponse(status, body) {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}
