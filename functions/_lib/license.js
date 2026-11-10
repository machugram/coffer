// Canonical bytes must match CofferLicenseVerifier.canonicalMessage.

export function canonicalMessage({ plan, github, expires, seats }) {
  const seatList = normalizedSeats(seats).join(",");
  const expiry = expires && String(expires).trim() ? String(expires).trim() : "-";
  return new TextEncoder().encode(
    `v1\nplan ${plan}\ngithub ${github}\nexpires ${expiry}\nseats ${seatList}\n`,
  );
}

export function normalizedSeats(seats) {
  return [...new Set(seats.map((seat) => String(seat).trim().toLowerCase()).filter(Boolean))].sort();
}

export function studentExpiry(now = new Date()) {
  const date = new Date(now.getTime());
  date.setUTCFullYear(date.getUTCFullYear() + 2);
  const year = date.getUTCFullYear();
  const month = String(date.getUTCMonth() + 1).padStart(2, "0");
  const day = String(date.getUTCDate()).padStart(2, "0");
  return `${year}-${month}-${day}T00:00:00Z`;
}

export function decodeSigningKey(secret) {
  const text = String(secret || "").trim();
  if (!text) return null;
  if (/^[0-9a-f]{64}$/i.test(text)) {
    const bytes = new Uint8Array(32);
    for (let index = 0; index < 32; index += 1) {
      bytes[index] = Number.parseInt(text.slice(index * 2, index * 2 + 2), 16);
    }
    return bytes;
  }
  const raw = Uint8Array.from(atob(text), (char) => char.charCodeAt(0));
  return raw.byteLength === 32 ? raw : null;
}

export async function signStudentLicense(secret, github, seats, now = new Date()) {
  const raw = decodeSigningKey(secret);
  if (!raw) return null;
  const expires = studentExpiry(now);
  const message = canonicalMessage({ plan: "student", github, expires, seats });
  const key = await crypto.subtle.importKey("raw", raw, { name: "Ed25519" }, false, ["sign"]);
  const signature = new Uint8Array(await crypto.subtle.sign("Ed25519", key, message));
  let binary = "";
  for (const byte of signature) binary += String.fromCharCode(byte);
  return {
    v: 1,
    plan: "student",
    github,
    expires,
    seats: normalizedSeats(seats),
    signature: btoa(binary),
  };
}
