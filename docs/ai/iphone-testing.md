# Trying the real Milo AI on your iPhone

A development build on your own iPhone, talking to a **private development backend on your Mac**: a separate local
Supabase stack (`initai-dev`) running the real `ai-gateway` Edge Function, which calls Cloudflare Workers AI
(`@cf/openai/gpt-oss-20b`). Nothing is deployed; no hosted project is involved.

What stays true in this setup:
- The Cloudflare token stays on the Mac. It is read from the gitignored `supabase/functions/.env` and passed only to
  the local function runtime. The app gets the local stack's anon key and nothing else.
- The free-tier controls and limits are unchanged:
  - the 9,000-neuron daily brake;
  - 40 requests per person per day by default;
  - consent required;
  - the kill switch.
- Synthetic accounts only. Use made-up `@example.com` addresses and made-up goals. Real personal information shouldn't
  go to the provider until the privacy and provider review is done.
- HealthKit-derived goals are never sent, whatever the build.

## Requirements

- Mac: Docker running, the Supabase CLI, Xcode, and `supabase/functions/.env` with `CLOUDFLARE_ACCOUNT_ID` and
  `CLOUDFLARE_API_TOKEN`.
- iPhone: developer mode on, trusted by the Mac, and on the **same Wi-Fi** as the Mac. Use a home network: while the
  stack runs, its ports (including the database, password `postgres`) are reachable from that network.
- Your Apple team id. `xcconfig` copies `DEVELOPMENT_TEAM` from `~/dev/init/Config/Secrets.Development.xcconfig` if
  it's there.

## Install

The integrated build (beta + AI) is in `~/dev/init-ai-beta` (branch `integration/ai-beta`). Its worktree has no
`supabase/functions/.env`, so point the script at the one in `~/dev/init-ai`:

```bash
cd ~/dev/init-ai-beta
export INIT_AI_SECRETS=~/dev/init-ai/supabase/functions/.env
scripts/ai-dev-backend.sh up          # first time: a few minutes; later runs apply only new migrations (never a reset)
scripts/ai-dev-backend.sh xcconfig    # writes Config/Secrets.Development.xcconfig (gitignored); refuses to overwrite
make generate
scripts/deploy-iphone.sh --skip-tests # builds InIt-Development (Release-Development), installs over the app, launches
# after signing up in the app (step 1 below):
scripts/ai-dev-backend.sh allow you.test1@example.com   # the tester allowlist (0044) is on by default
```

`xcconfig` also sets `AI_DEV_TOOLS = YES`, which shows the development-only sample-history button. Builds for friends
never have it.

If `Config/Secrets.Development.xcconfig` already exists, `xcconfig` stops. Set these three lines by hand
(`scripts/ai-dev-backend.sh status` prints the address and key):

```
SUPABASE_URL = http:/$()/<Mac Wi-Fi address>:56421
SUPABASE_ANON_KEY = <local anon key>
AI_MODE = gateway
```

Development builds accept `http` only for local-network addresses.

## What to try

1. **Sign up** with a made-up address, for example `you.test1@example.com`. The local stack doesn't send email.
   Then run `scripts/ai-dev-backend.sh allow you.test1@example.com`. Before that, Milo's AI settings say "open to
   invited alpha testers only" and the gateway refuses (403) without calling the provider. Google sign-in isn't
   configured on the local stack; it works against the hosted project, and the gateway accepts any Supabase session.
2. **Turn it on:** open Milo, tap the AI invitation, and switch on "Use InIt AI". Before this, every reply is built-in.
3. **Create a goal by talking:** "I want to start going to the gym again". You get a draft card, then **Add this goal**.
4. **Personalized recommendations:** in Milo's AI settings (Milo → ⋯), tap **Add sample history for testing Milo**.
   This is a development-only button. It adds a private "Gym (sample)" goal with five weeks of evening check-ins.
   Then:
   - say "The sample gym goal is too much". You get a card with InIt's own target change, for example 5 → 3, plus a
     reason;
   - look at "What Milo has noticed" in the AI settings. You should see "you seem to check in in the evening", with
     "That's right" and "Not me".
5. **Adjust through a card:** tap **Change to 3 workouts**. Nothing changes before the tap.
6. **Remembered preferences:**
   - say "Remember that I prefer evening workouts" and approve the "Remember this?" card;
   - set a reminder time under "Your preferences";
   - later, say "I keep forgetting the gym". The reminder card uses your time, and it is set only after
     **Set reminder** and notification permission.
7. **Other cards:**
   - "I have an exam tomorrow" (plan + focus);
   - "What did I accomplish this week?" (on the device, no AI request);
   - "What can you help with?";
   - "Running with friends" (only if you are in a circle).
8. **Conversation continuity:** follow-ups use the last few turns ("make it easier", "what about tomorrow?").
   **Close the app completely and reopen it:** the conversation is still there. Milo menu (⋯): **New conversation**,
   **Past conversations** (open, swipe to delete, delete all, "Save conversations" switch). Profile → **Milo & AI** has
   the same plus the AI settings and what is and isn't sent. A card from an earlier session comes back as a grey note,
   not a button.
   **Switch accounts:** sign out, sign up as `you.test2@example.com`: no conversations, AI not allowed until you
   `allow` that address. Sign back in as test1: test1's conversations are there.
   **Slow replies:** after 4 s Milo says "Still thinking…", after 9 s "Taking longer than usual". **Stop** puts your
   message back in the box.
9. **Network failure:** run `scripts/ai-dev-backend.sh pause`, then send a message. You get a built-in reply,
   labelled "Milo's AI didn't answer", with a retry. Then run `scripts/ai-dev-backend.sh resume`.
10. **Daily limit:** run `scripts/ai-dev-backend.sh limit 2` and send three messages. The third shows "Milo's AI is
    resting for today" and built-in Milo answers. Then run `scripts/ai-dev-backend.sh limit 40`.
11. **Allowlist and emergency pause:** `scripts/ai-dev-backend.sh deny you.test1@example.com` (built-in replies,
    "open to invited alpha testers only"), then `allow` again. `scripts/ai-dev-backend.sh emergency on` stops AI for
    everyone at once without restarting anything; `emergency off` resumes.
12. **Kill switch:** run `scripts/ai-dev-backend.sh off`. You get "Milo's AI is switched off right now". Then run
    `scripts/ai-dev-backend.sh on`.
13. **Offline:** turn on Airplane Mode. You get "Built-in reply: you're offline", and the cards still work, because
    their numbers come from InIt.

`scripts/ai-dev-backend.sh status` shows today's requests and neurons. Each chat reply is about 24 neurons. The
Cloudflare allowance resets at 00:00 UTC.

## Afterwards

```bash
scripts/ai-dev-backend.sh down   # stops it, deletes the stack's data, the gateway key and the env copy
```

Then restore `Config/Secrets.Development.xcconfig`, or delete it to go back to AI off.
