import test from "node:test";
import assert from "node:assert/strict";
import { handleRequest, decodeJwtPayload } from "../src/index.mjs";

const baseEnv = {
  APPLE_CLIENT_ID: "example.bundle.id",
  APPLE_TEAM_ID: "TEAMID1234",
  APPLE_KEY_ID: "KEYID1234",
  APPLE_PRIVATE_KEY: "-----BEGIN PRIVATE KEY-----\nREPLACE\n-----END PRIVATE KEY-----",
  APPLE_TOKEN_KV: {
    get: async () => null,
    put: async () => {},
    delete: async () => {},
  },
};

test("returns 400 on invalid json", async () => {
  const request = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: "not-json",
  });

  const response = await handleRequest(request, baseEnv);

  assert.equal(response.status, 400);
  const body = await response.json();
  assert.equal(body.error, "Invalid JSON");
});

test("returns 500 when required env bindings are missing", async () => {
  const request = new Request("http://localhost/apple/revoke", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ userID: "u1" }),
  });

  const response = await handleRequest(request, {});
  assert.equal(response.status, 500);
  const body = await response.json();
  assert.equal(body.error, "Server misconfigured");
});

test("returns 405 on non-POST requests", async () => {
  const request = new Request("http://localhost/apple/revoke", { method: "GET" });
  const response = await handleRequest(request, baseEnv);
  assert.equal(response.status, 405);
});

test("decodeJwtPayload extracts sub claim safely", () => {
  const payload = btoa(JSON.stringify({ sub: "apple_user_123" })).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  assert.equal(decodeJwtPayload(`hdr.${payload}.sig`)?.sub, "apple_user_123");
  assert.equal(decodeJwtPayload("invalid-jwt"), null);
});
