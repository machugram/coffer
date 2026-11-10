const SESSION = "coffer_student";
const STATE = "coffer_oauth_state";

const DEFAULT_ORIGIN = "https://coffer.magio.ie";

export function githubConfigured(env) {
  return Boolean(env.GITHUB_CLIENT_ID && env.GITHUB_CLIENT_SECRET);
}

export function siteOrigin(env) {
  const configured = String((env && env.COFFER_SITE_ORIGIN) || DEFAULT_ORIGIN).trim();
  try {
    const url = new URL(configured);
    const local = url.hostname === "localhost" || url.hostname === "127.0.0.1";
    if (url.protocol === "https:" || (url.protocol === "http:" && local)) return url.origin;
  } catch {
    // Fall through to the public site.
  }
  return DEFAULT_ORIGIN;
}

export function callbackURL(env) {
  return new URL("/student/github/callback", siteOrigin(env)).toString();
}

export function readCookie(request, name) {
  const header = request.headers.get("cookie") || "";
  for (const part of header.split(";")) {
    const separator = part.indexOf("=");
    if (separator === -1) continue;
    const key = part.slice(0, separator).trim();
    if (key !== name) continue;
    return decodeURIComponent(part.slice(separator + 1).trim());
  }
  return "";
}

function bytesToBase64Url(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function base64UrlToBytes(text) {
  const base64 = text.replaceAll("-", "+").replaceAll("_", "/");
  const padded = base64 + (base64.length % 4 === 0 ? "" : "=".repeat(4 - (base64.length % 4)));
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes;
}

async function hmac(secret, value) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value)));
}

function safeEqual(left, right) {
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let index = 0; index < a.length; index += 1) diff |= a[index] ^ b[index];
  return diff === 0;
}

function cookie(name, value, { maxAge, secure, path }) {
  const parts = [
    `${name}=${encodeURIComponent(value)}`,
    "HttpOnly",
    "SameSite=Lax",
    `Path=${path}`,
    `Max-Age=${maxAge}`,
  ];
  if (secure) parts.push("Secure");
  return parts.join("; ");
}

export function stateCookie(state, env) {
  return cookie(STATE, state, { maxAge: 600, secure: siteOrigin(env).startsWith("https:"), path: "/student/github" });
}

export function readState(request) {
  return readCookie(request, STATE);
}

export function clearStateCookie(env) {
  return cookie(STATE, "", { maxAge: 0, secure: siteOrigin(env).startsWith("https:"), path: "/student/github" });
}

export async function sessionCookie(env, session) {
  const payload = bytesToBase64Url(new TextEncoder().encode(JSON.stringify(session)));
  const signature = bytesToBase64Url(await hmac(env.GITHUB_CLIENT_SECRET, payload));
  return cookie(SESSION, `${payload}.${signature}`, {
    maxAge: 60 * 60 * 12,
    secure: siteOrigin(env).startsWith("https:"),
    path: "/",
  });
}

export function clearSessionCookie(env) {
  return cookie(SESSION, "", { maxAge: 0, secure: siteOrigin(env).startsWith("https:"), path: "/" });
}

export async function readSession(env, request) {
  if (!githubConfigured(env)) return null;
  const value = readCookie(request, SESSION);
  const separator = value.lastIndexOf(".");
  if (separator <= 0) return null;
  const payload = value.slice(0, separator);
  const signature = value.slice(separator + 1);
  const expected = bytesToBase64Url(await hmac(env.GITHUB_CLIENT_SECRET, payload));
  if (!safeEqual(signature, expected)) return null;
  try {
    const session = JSON.parse(new TextDecoder().decode(base64UrlToBytes(payload)));
    if (!session || session.v !== 1 || !/^[0-9]+$/.test(session.github || "")) return null;
    if (!session.login || typeof session.token !== "string" || session.token.length < 8) return null;
    if (session.exp <= Math.floor(Date.now() / 1000)) return null;
    return session;
  } catch {
    return null;
  }
}

export function redirect(location, setCookies = []) {
  const headers = new Headers({ Location: location });
  for (const item of setCookies) headers.append("Set-Cookie", item);
  return new Response(null, { status: 302, headers });
}
