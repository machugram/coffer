import {
  callbackURL,
  clearSessionCookie,
  clearStateCookie,
  githubConfigured,
  readState,
  redirect,
  sessionCookie,
} from "../../_lib/session.js";

export async function onRequestGet(context) {
  const { request, env } = context;
  if (!githubConfigured(env)) {
    return redirect("/student/?notice=unconfigured");
  }
  const url = new URL(request.url);
  const code = url.searchParams.get("code") || "";
  const state = url.searchParams.get("state") || "";
  const expected = readState(request);
  const clearState = clearStateCookie(env);
  if (!code || !state || state !== expected) {
    return redirect("/student/?notice=state", [clearState, clearSessionCookie(env)]);
  }
  if (url.searchParams.get("error")) {
    return redirect("/student/?notice=denied", [clearState, clearSessionCookie(env)]);
  }

  const tokenResponse = await fetch("https://github.com/login/oauth/access_token", {
    method: "POST",
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      "User-Agent": "Coffer",
    },
    body: JSON.stringify({
      client_id: env.GITHUB_CLIENT_ID,
      client_secret: env.GITHUB_CLIENT_SECRET,
      code,
      redirect_uri: callbackURL(env),
      state,
    }),
  });
  const tokenBody = await tokenResponse.json().catch(() => null);
  const token = tokenBody && tokenBody.access_token;
  if (!tokenResponse.ok || !token) {
    return redirect("/student/?notice=error", [clearState, clearSessionCookie(env)]);
  }

  const userResponse = await fetch("https://api.github.com/user", {
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${token}`,
      "User-Agent": "Coffer",
      "X-GitHub-Api-Version": "2022-11-28",
    },
  });
  const user = await userResponse.json().catch(() => null);
  const github = user && String(user.id || "");
  const login = user && String(user.login || "");
  if (!userResponse.ok || !/^[0-9]+$/.test(github) || !/^[A-Za-z0-9-]+$/.test(login)) {
    return redirect("/student/?notice=error", [clearState, clearSessionCookie(env)]);
  }

  const education = await fetch("https://education.github.com/api/user", {
    headers: {
      Accept: "application/json",
      Authorization: `token ${token}`,
      "User-Agent": "Coffer",
      "faculty-check-preview": "true",
    },
  });
  const status = await education.json().catch(() => null);
  if (!education.ok || !status || status.student !== true) {
    return redirect("/student/?notice=not-student", [clearState, clearSessionCookie(env)]);
  }

  const session = await sessionCookie(env, {
    v: 1,
    github,
    login,
    token,
    exp: Math.floor(Date.now() / 1000) + 60 * 60 * 12,
  });
  return redirect("/student/?notice=student", [clearState, session]);
}
