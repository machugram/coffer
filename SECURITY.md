# Security

## Report a vulnerability

Prefer a **private GitHub security advisory** on [machugram/coffer](https://github.com/machugram/coffer/security/advisories/new) when that form is available.

If you cannot use advisories, describe the issue privately to the maintainer listed on [coffer.magio.ie](https://coffer.magio.ie) or in the GitHub profile for [@machugram](https://github.com/machugram).

Include:

- What you found and how to reproduce it
- Impact (for example Accessibility abuse, MCP token theft, install-script tampering)
- Your preferred credit name, if any

Do not file a public issue for a vulnerability until there is a fix or we agree it is safe to discuss in the open.

## Scope

In scope: the Coffer Mac app, `scripts/coffer-mcp` / `coffer-mcp-agent`, the static site under `site/`, and the install scripts.

Out of scope: third-party apps Coffer places, Sidecar or Continuity itself, and machines that already granted Accessibility to a malicious build of Coffer.

## Secrets

Never commit App Store Connect `.p8` keys, `mcp.token`, or Cloudflare tokens. Use repository secrets. See `.env.example` for names only.
