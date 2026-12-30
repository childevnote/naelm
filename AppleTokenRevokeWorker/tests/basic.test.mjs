import test from "node:test";
import assert from "node:assert/strict";
import { handleRequest, decodeJwtPayload } from "../src/index.mjs";

function makeMemoryKV() {
  const map = new Map();
  return {
    get: async (k) => (map.has(k) ? map.get(k) : null),
    put: async (k, v) => { map.set(k, v); },
    delete: async (k) => { map.delete(k); },
    _map: map,
  };
}

function base64url(input) {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

async function createRS256Fixtures() {
  const keyPair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"]
  );
  const publicJwk = await crypto.subtle.exportKey("jwk", keyPair.publicKey);
  publicJwk.kid = "test-kid-1";
  publicJwk.alg = "RS256";
  publicJwk.use = "sig";

  const signJwt = async (payload, kid = "test-kid-1") => {
    const header = base64url(JSON.stringify({ alg: "RS256", kid, typ: "JWT" }));
    const body = base64url(JSON.stringify(payload));
    const sig = await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      keyPair.privateKey,
      new TextEncoder().encode(`${header}.${body}`)
    );
    return `${header}.${body}.${base64url(new Uint8Array(sig))}`;
  };

  return { publicJwk, signJwt };
}

async function createECPrivateKeyPem() {
  const keyPair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"]
  );
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", keyPair.privateKey));
  let binary = "";
  for (const b of pkcs8) binary += String.fromCharCode(b);
  return `-----BEGIN PRIVATE KEY-----\n${btoa(binary)}\n-----END PRIVATE KEY-----`;
}

function makeBaseEnv(kv = makeMemoryKV(), pem = "-----BEGIN PRIVATE KEY-----\nREPLACE\n-----END PRIVATE KEY-----") {
  return {
    APPLE_CLIENT_ID: "kdj.Naelm",
    APPLE_TEAM_ID: "TEAMID1234",
    APPLE_KEY_ID: "KEYID1234",
    APPLE_PRIVATE_KEY: pem,
    APPLE_TOKEN_KV: kv,
  };
}

test("returns 400 on invalid json", async () => {
  const request = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: "not-json",
  });
  const response = await handleRequest(request, makeBaseEnv());
  assert.equal(response.status, 400);
  const body = await response.json();
  assert.equal(body.error, "Invalid JSON");
});

test("returns 500 without leaking env binding names", async () => {
  const request = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ userID: "u1" }),
  });
  const response = await handleRequest(request, {});
  assert.equal(response.status, 500);
  const body = await response.json();
  assert.equal(body.error, "Server misconfigured");
  assert.equal(body.details, undefined);
});

test("returns 405 on non-POST requests", async () => {
  const request = new Request("http://localhost/apple/revoke", { method: "GET" });
  const response = await handleRequest(request, makeBaseEnv());
  assert.equal(response.status, 405);
});

test("returns 401 when identityToken is missing or forged", async () => {
  const { publicJwk, signJwt } = await createRS256Fixtures();
  const options = { jwksProvider: async () => [publicJwk], now: 1_800_000_000_000 };

  const missingReq = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ userID: "apple_u1" }),
  });
  assert.equal((await handleRequest(missingReq, makeBaseEnv(), options)).status, 401);

  const valid = await signJwt({
    iss: "https://appleid.apple.com",
    aud: "kdj.Naelm",
    sub: "apple_u1",
    exp: 1_800_000_600,
  });
  const [h, p] = valid.split(".");
  const forgedReq = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ userID: "apple_u1", identityToken: `${h}.${p}.AAAA` }),
  });
  assert.equal((await handleRequest(forgedReq, makeBaseEnv(), options)).status, 401);
});

test("returns 403 when identityToken sub does not match userID", async () => {
  const { publicJwk, signJwt } = await createRS256Fixtures();
  const options = { jwksProvider: async () => [publicJwk], now: 1_800_000_000_000 };
  const token = await signJwt({
    iss: "https://appleid.apple.com",
    aud: "kdj.Naelm",
    sub: "other_user",
    exp: 1_800_000_600,
  });
  const req = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ userID: "victim_user", identityToken: token }),
  });
  assert.equal((await handleRequest(req, makeBaseEnv(), options)).status, 403);
});

test("stores and revokes token with valid RS256 identityToken", async () => {
  const { publicJwk, signJwt } = await createRS256Fixtures();
  const pem = await createECPrivateKeyPem();
  const kv = makeMemoryKV();
  const env = makeBaseEnv(kv, pem);
  const now = 1_800_000_000_000;
  const options = { jwksProvider: async () => [publicJwk], now };
  const idToken = await signJwt({
    iss: "https://appleid.apple.com",
    aud: "kdj.Naelm",
    sub: "apple_u1",
    exp: 1_800_000_600,
  });

  const origFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    if (String(url).includes("/auth/token")) {
      return new Response(JSON.stringify({ refresh_token: "rt_123", id_token: idToken }), { status: 200 });
    }
    if (String(url).includes("/auth/revoke")) {
      return new Response("", { status: 200 });
    }
    throw new Error(`Unexpected fetch: ${url}`);
  };

  try {
    const storeReq = new Request("http://localhost/apple/store-token", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ userID: "apple_u1", authorizationCode: "code_abc", identityToken: idToken }),
    });
    const storeRes = await handleRequest(storeReq, env, options);
    assert.equal(storeRes.status, 200);
    assert.equal((await storeRes.json()).stored, true);

    const revokeReq = new Request("http://localhost/apple/revoke", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ userID: "apple_u1", identityToken: idToken }),
    });
    const revokeRes = await handleRequest(revokeReq, env, options);
    assert.equal(revokeRes.status, 200);
    assert.equal((await revokeRes.json()).revoked, true);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test("enforces rate limit returning 429", async () => {
  const kv = makeMemoryKV();
  const env = makeBaseEnv(kv);
  const now = 1_800_000_000_000;
  let lastStatus = 0;
  for (let i = 0; i < 11; i += 1) {
    const req = new Request("http://localhost/apple/revoke", {
      method: "POST",
      headers: { "content-type": "application/json", "cf-connecting-ip": "1.2.3.4" },
      body: JSON.stringify({ userID: "rate_user" }),
    });
    const res = await handleRequest(req, env, { now });
    lastStatus = res.status;
  }
  assert.equal(lastStatus, 429);
});

test("decodeJwtPayload extracts sub claim safely", () => {
  const payload = btoa(JSON.stringify({ sub: "apple_user_123" })).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  assert.equal(decodeJwtPayload(`hdr.${payload}.sig`)?.sub, "apple_user_123");
  assert.equal(decodeJwtPayload("invalid-jwt"), null);
});
