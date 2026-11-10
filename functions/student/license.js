import { decodeSigningKey, signStudentLicense } from "../_lib/license.js";
import { clearSessionCookie, githubConfigured, readSession } from "../_lib/session.js";

const SEAT = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function onRequestPost(context) {
  const { request, env } = context;
  if (!githubConfigured(env)) {
    return Response.json({ error: "GitHub sign-in is not configured." }, { status: 503 });
  }
  const session = await readSession(env, request);
  if (!session) {
    return Response.json({ error: "Sign in with GitHub again." }, { status: 401 });
  }
  const text = await request.text();
  if (text.length > 2000) {
    return Response.json({ error: "That request is too large." }, { status: 400 });
  }
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return Response.json({ error: "The seat list is not JSON." }, { status: 400 });
  }
  const seats = Array.isArray(body.seats) ? body.seats.map((seat) => String(seat).trim()) : [];
  const unique = [...new Set(seats.map((seat) => seat.toLowerCase()))];
  if (unique.length < 1 || unique.length > 3 || unique.some((seat) => !SEAT.test(seat))) {
    return Response.json({ error: "Send 1 to 3 Mac seat ids." }, { status: 400 });
  }
  if (!decodeSigningKey(env.COFFER_LICENSE_SIGNING_KEY)) {
    return Response.json({ error: "The license signer is not configured." }, { status: 503 });
  }
  const education = await fetch("https://education.github.com/api/user", {
    headers: {
      Accept: "application/json",
      Authorization: `token ${session.token}`,
      "User-Agent": "Coffer",
      "faculty-check-preview": "true",
    },
  });
  const status = await education.json().catch(() => null);
  if (!education.ok || !status || status.student !== true) {
    return Response.json(
      { error: "GitHub no longer lists this account as a student. Sign in again." },
      { status: 403, headers: { "Set-Cookie": clearSessionCookie(env) } },
    );
  }
  const license = await signStudentLicense(env.COFFER_LICENSE_SIGNING_KEY, session.github, unique);
  return Response.json(license);
}
