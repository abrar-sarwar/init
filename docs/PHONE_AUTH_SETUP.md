# Phone (SMS) sign-in: setup and status

## What is implemented in the app

- Country picker, number entry with live formatting, and **E.164 normalization**
  (`InItCore/Auth/PhoneNumber.swift`). Only the E.164 form is ever sent to the service.
- `PhoneAuthenticating` (`requestCode`, `verify`) with a Supabase implementation
  (`SupabaseAuthRepository`: `signInWithOTP(phone:)` and `verifyOTP(phone:token:type: .sms)`).
- `PhoneSignInViewModel`: six-digit code entry (one-time-code autofill), a 60-second resend
  countdown, at most 5 codes per screen then a 15-minute rest, 5 wrong codes then a new code is
  required, and messages for invalid number, wrong code, expired code, too many requests and an
  unreachable service. Messages never contain the number or the code.
- Sessions are the Supabase SDK's persisted session, the same as email and Google, so a phone
  sign-in survives relaunch. A number that has signed in before returns to the same account.
- Codes are checked by Supabase only. Nothing is verified or stored on the device, and there is no
  fake verification in the app. Where there is no Supabase project (local development) the phone
  screen says phone sign-in isn't available in that build.

## Implemented, but NOT verified

No SMS provider is configured for any environment I can reach, so **no real code has been sent or
verified**. What is verified: number parsing, the view model's rules (against a scripted test
double) and that the Supabase calls compile. What is not: delivery, the code length and expiry
configured on the project, the real error strings Supabase returns (the app maps them by reading
the error text, which should be re-checked against a live project), and returning-user login.

## What you need to configure (Supabase)

1. **Dashboard → Authentication → Providers → Phone**: enable it.
2. Choose an SMS provider and enter its credentials: Twilio (Programmable Messaging or **Twilio
   Verify**), MessageBird, Vonage or TextLocal. For Twilio you need the Account SID, Auth Token and
   a Messaging Service SID (or Verify Service SID).
3. **SMS OTP length: 6** (the app expects six digits; change `PhoneSignInViewModel.codeLength` if
   you change this) and an **SMS OTP expiry** that gives people time to read a text (for example
   300 seconds).
4. **Authentication → Rate Limits → SMS messages sent per hour**: set a sensible ceiling for your
   cost and abuse tolerance. The app also limits itself, but the server is the real limit.
5. Turn on **CAPTCHA protection** (Authentication → Attack Protection) before launch: phone sign-in
   can be abused to send texts to other people's numbers. The app does not send a CAPTCHA token yet,
   so enabling it requires adding one to `requestCode` first. Until then, rely on the rate limits.
6. For testing without sending texts, use **Test phone numbers and OTPs** in the Phone provider
   settings: a listed number always accepts its fixed code. That exercises the real verification path
   end to end with no SMS.
7. Local development (`supabase/config.toml`): `[auth.sms]` with `enable_signup = true` and a
   provider block (`[auth.sms.twilio]`), plus `[auth.sms.test_otp]` for test numbers.
8. **United States production sending** requires registering the sender (Twilio A2P 10DLC or a
   toll-free number verification). Other countries have their own sender rules.

## Accounts, duplicates and linking

- A phone number identifies one Supabase user. Signing in again with the same number returns the
  same user; it never creates a second one.
- **Phone is not linked to an email or Google account automatically.** Supabase treats them as
  separate identities unless a signed-in user adds the phone to their own account. The app does not
  link by matching a number or email, because that would let someone take over an account by
  claiming its number. Someone who signed up with email and later signs in by phone gets a new
  account. Adding a phone to an existing account (an authenticated `updateUser(phone:)` with a
  verification code) is **not implemented**.

## Database

No migration is needed. Profiles are keyed by the Supabase user id, which phone users have like
everyone else. Phone users have no email, which the app already allows (`AuthSession.email` is
optional).
