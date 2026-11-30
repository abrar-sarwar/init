-- Product expansion (feature/product-expansion). Additive only: no table, policy or grant from
-- 0001 is weakened or dropped.
--
-- 1. Evidence classification gains `attendance_detected` (InItCore.EvidenceClassification):
--    the device noticed the user at a place they saved. Still transparency metadata only;
--    there is still no weight column and every entry counts in full.
-- 2. Goals record which automatic source feeds them (InItCore.Goal.trackingSource).
--
-- Raw location data (saved places, arrival and departure times) has no table here on purpose:
-- it stays on the device.

alter table public.progress_entries
  drop constraint progress_entries_evidence_check;

alter table public.progress_entries
  add constraint progress_entries_evidence_check check (evidence in (
    'device_corroborated', 'attendance_detected', 'inferred', 'self_reported', 'unconfirmed'
  ));

alter table public.goals
  add column if not exists tracking_source text
    constraint goals_tracking_source_length check (tracking_source is null or char_length(tracking_source) <= 64);

comment on column public.goals.tracking_source is
  'InItCore.TrackingSourceID raw value chosen for automatic tracking, or null. Not a permission grant.';
