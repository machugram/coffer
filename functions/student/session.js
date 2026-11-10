import { githubConfigured, readSession } from "../_lib/session.js";

export async function onRequestGet(context) {
  const { request, env } = context;
  if (!githubConfigured(env)) {
    return Response.json({ configured: false, student: false });
  }
  const session = await readSession(env, request);
  if (!session) return Response.json({ configured: true, student: false });
  return Response.json({
    configured: true,
    student: true,
    login: session.login,
    github: session.github,
  });
}
