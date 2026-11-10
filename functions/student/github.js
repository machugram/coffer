import { callbackURL, githubConfigured, redirect, stateCookie } from "../_lib/session.js";

export async function onRequestGet(context) {
  const { request, env } = context;
  if (!githubConfigured(env)) {
    return redirect("/student/?notice=unconfigured");
  }
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  const state = [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const authorize = new URL("https://github.com/login/oauth/authorize");
  authorize.searchParams.set("client_id", env.GITHUB_CLIENT_ID);
  authorize.searchParams.set("redirect_uri", callbackURL(env));
  authorize.searchParams.set("scope", "read:user");
  authorize.searchParams.set("state", state);
  authorize.searchParams.set("allow_signup", "false");
  return redirect(authorize.toString(), [stateCookie(state, env)]);
}
