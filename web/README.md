# InIt web (Vercel)

A static site: landing page, privacy policy (DRAFT) and support page. No build step, no JavaScript, no analytics, no third-party requests.

- Vercel project settings: **Framework preset: Other**, **Root Directory: `web`**, no build command, output directory `.` (the default for a static folder).
- Deploy from the CLI: `cd web && npx vercel` (preview) and `npx vercel --prod`.
- Before the App Store: have the privacy policy reviewed and put real contact addresses in `privacy.html` and `support.html` (they are placeholders on purpose).
- The policy text mirrors `docs/SECURITY.md` and `docs/TRACKING.md`: keep them in step when behaviour changes.
