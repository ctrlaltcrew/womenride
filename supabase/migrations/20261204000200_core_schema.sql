-- Milestone 1: Core relational and spatial schema for Women Ride (19 tables).
-- Conventions: UUID PKs, UTC timestamptz, integer minor units (PKR paisa), PostGIS geography(4326).

-- 1. profiles
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null check (char_length(trim(full_name)) between 2 and 120),
  phone_e164 text unique check (phone_e164 is null or phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
  preferred_locale text not null default 'en' check (preferred_locale in ('en', 'ur')),
  active_role public.app_user_role not null default 'passenger',
  passenger_verification_status public.verification_status not null default 'unverified',
  driver_verification_status public.verification_status not null default 'unverified',
  is_suspended boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger trg_profiles_updated_at
before update on public.profiles
for each row execute function public.set_updated_at();

-- 2. service_zones
create table public.service_zones (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (char_length(trim(code)) >= 2),
  name text not null check (char_length(trim(name)) >= 2),
  city text not null check (city in ('Islamabad', 'Rawalpindi')),
  boundary extensions.geography(MultiPolygon, 4326) not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_service_zones_boundary_gist
  on public.service_zones using gist (boundary);

create trigger trg_service_zones_updated_at
before update on public.service_zones
for each row execute function public.set_updated_at();

-- 3. platform_settings
create table public.platform_settings (
  id uuid primary key default gen_random_uuid(),
  key text not null unique check (char_length(trim(key)) >= 2),
  value jsonb not null,
  is_public boolean not null default false,
  description text,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger trg_platform_settings_updated_at
before update on public.platform_settings
for each row execute function public.set_updated_at();

-- 4. identity_verifications
create table public.identity_verifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  target_role public.app_user_role not null,
  status public.verification_status not null default 'pending',
  method text not null check (method in ('manual_review', 'authorized_provider')),
  provider_name text,
  provider_reference text,
  eligibility_policy_version text not null check (char_length(trim(eligibility_policy_version)) >= 1),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  rejection_reason text,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_identity_verifications_user_id
  on public.identity_verifications (user_id, created_at desc);
create index idx_identity_verifications_status
  on public.identity_verifications (status);

create trigger trg_identity_verifications_updated_at
before update on public.identity_verifications
for each row execute function public.set_updated_at();

-- 5. driver_documents
create table public.driver_documents (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.profiles(id) on delete cascade,
  verification_id uuid references public.identity_verifications(id) on delete set null,
  document_type text not null check (
    document_type in (
      'cnic_front',
      'cnic_back',
      'driving_license',
      'vehicle_registration',
      'selfie_liveness'
    )
  ),
  storage_bucket text not null default 'identity-documents' check (storage_bucket = 'identity-documents'),
  storage_path text not null unique check (
    storage_path ~ '^[0-9a-f-]{36}/.+'
    and storage_path !~ '(^|/)\.\.(/|$)'
    and storage_path !~ '/$'
  ),
  mime_type text not null check (mime_type in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  byte_size integer not null check (byte_size > 0 and byte_size <= 10485760),
  status public.verification_status not null default 'pending',
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  rejection_reason text,
  retention_delete_after timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_driver_documents_driver_id
  on public.driver_documents (driver_id, created_at desc);
create index idx_driver_documents_status
  on public.driver_documents (status);

create trigger trg_driver_documents_updated_at
before update on public.driver_documents
for each row execute function public.set_updated_at();

-- 6. vehicles
create table public.vehicles (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.profiles(id) on delete cascade,
  vehicle_type public.vehicle_type not null,
  make text not null check (char_length(trim(make)) >= 1),
  model text not null check (char_length(trim(model)) >= 1),
  color text not null check (char_length(trim(color)) >= 1),
  model_year integer not null check (model_year between 1990 and 2100),
  plate_number text not null unique check (char_length(trim(plate_number)) >= 2),
  seat_capacity smallint not null check (
    (vehicle_type = 'motorcycle' and seat_capacity = 1)
    or (vehicle_type = 'car' and seat_capacity between 1 and 6)
  ),
  approval_status public.vehicle_approval_status not null default 'pending',
  is_active boolean not null default false,
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_vehicles_active_requires_approved check (
    not is_active or approval_status = 'approved'
  )
);

create index idx_vehicles_driver_id on public.vehicles (driver_id);
create unique index idx_vehicles_one_active_per_driver
  on public.vehicles (driver_id)
  where is_active = true;

create trigger trg_vehicles_updated_at
before update on public.vehicles
for each row execute function public.set_updated_at();

-- 7. driver_availability
create table public.driver_availability (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null unique references public.profiles(id) on delete cascade,
  active_vehicle_id uuid references public.vehicles(id) on delete set null,
  service_zone_id uuid references public.service_zones(id) on delete set null,
  is_online boolean not null default false,
  last_online_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_driver_availability_online_requires_vehicle check (
    not is_online or active_vehicle_id is not null
  )
);

create index idx_driver_availability_online_zone
  on public.driver_availability (service_zone_id, is_online)
  where is_online = true;

create trigger trg_driver_availability_updated_at
before update on public.driver_availability
for each row execute function public.set_updated_at();

-- 8. driver_locations (latest location only; no indefinite GPS trail)
create table public.driver_locations (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null unique references public.profiles(id) on delete cascade,
  location extensions.geography(Point, 4326) not null,
  heading_deg numeric(5,2) check (heading_deg is null or (heading_deg >= 0 and heading_deg <= 360)),
  speed_mps numeric(6,2) check (speed_mps is null or speed_mps >= 0),
  accuracy_meters numeric(6,2) check (accuracy_meters is null or accuracy_meters >= 0),
  recorded_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_driver_locations_gist
  on public.driver_locations using gist (location);

create trigger trg_driver_locations_updated_at
before update on public.driver_locations
for each row execute function public.set_updated_at();

-- 9. rides
create table public.rides (
  id uuid primary key default gen_random_uuid(),
  passenger_id uuid not null references public.profiles(id) on delete restrict,
  assigned_driver_id uuid references public.profiles(id) on delete restrict,
  vehicle_id uuid references public.vehicles(id) on delete restrict,
  service_zone_id uuid not null references public.service_zones(id) on delete restrict,
  requested_vehicle_type public.vehicle_type not null,
  pickup_location extensions.geography(Point, 4326) not null,
  pickup_address text not null check (char_length(trim(pickup_address)) >= 3),
  dropoff_location extensions.geography(Point, 4326) not null,
  dropoff_address text not null check (char_length(trim(dropoff_address)) >= 3),
  proposed_fare_paisa bigint not null check (proposed_fare_paisa > 0),
  final_fare_paisa bigint check (final_fare_paisa is null or final_fare_paisa > 0),
  currency text not null default 'PKR' check (currency = 'PKR'),
  payment_method public.payment_method not null default 'cash',
  status public.ride_status not null default 'REQUESTED',
  idempotency_key text not null check (char_length(trim(idempotency_key)) >= 8),
  requested_at timestamptz not null default now(),
  driver_selected_at timestamptz,
  driver_arrived_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  expires_at timestamptz,
  cancellation_reason text,
  cancelled_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_rides_distinct_participants check (
    assigned_driver_id is null or assigned_driver_id <> passenger_id
  ),
  constraint chk_rides_locked_assignment_fields check (
    status not in (
      'DRIVER_SELECTED',
      'DRIVER_EN_ROUTE',
      'DRIVER_ARRIVED',
      'RIDE_STARTED',
      'RIDE_COMPLETED',
      'PAYMENT_SETTLED'
    )
    or (
      assigned_driver_id is not null
      and vehicle_id is not null
      and final_fare_paisa is not null
    )
  ),
  constraint uq_rides_passenger_idempotency unique (passenger_id, idempotency_key)
);

create index idx_rides_passenger_status on public.rides (passenger_id, status);
create index idx_rides_driver_status on public.rides (assigned_driver_id, status);
create index idx_rides_zone_status on public.rides (service_zone_id, status);
create index idx_rides_pickup_gist on public.rides using gist (pickup_location);

-- Prevent a driver from holding two concurrent active rides.
create unique index idx_rides_one_active_per_driver
  on public.rides (assigned_driver_id)
  where assigned_driver_id is not null
    and status in ('DRIVER_SELECTED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'RIDE_STARTED');

create trigger trg_rides_updated_at
before update on public.rides
for each row execute function public.set_updated_at();

-- 10. ride_offers
create table public.ride_offers (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  driver_id uuid not null references public.profiles(id) on delete restrict,
  vehicle_id uuid not null references public.vehicles(id) on delete restrict,
  offer_type public.offer_type not null,
  offered_fare_paisa bigint not null check (offered_fare_paisa > 0),
  currency text not null default 'PKR' check (currency = 'PKR'),
  status public.offer_status not null default 'pending',
  expires_at timestamptz not null,
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_ride_offers_ride_id on public.ride_offers (ride_id, status);
create index idx_ride_offers_driver_id on public.ride_offers (driver_id, status);

create unique index idx_ride_offers_one_pending_per_driver
  on public.ride_offers (ride_id, driver_id)
  where status = 'pending';

create unique index idx_ride_offers_one_accepted_per_ride
  on public.ride_offers (ride_id)
  where status = 'accepted';

create trigger trg_ride_offers_updated_at
before update on public.ride_offers
for each row execute function public.set_updated_at();

-- 11. ride_events (append-only audit trail)
create table public.ride_events (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  event_type text not null check (char_length(trim(event_type)) >= 2),
  from_status public.ride_status,
  to_status public.ride_status,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index idx_ride_events_ride_created
  on public.ride_events (ride_id, created_at asc);

-- 12. payments (single table for Milestone 1; idempotency & provider references included)
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null unique references public.rides(id) on delete restrict,
  passenger_id uuid not null references public.profiles(id) on delete restrict,
  driver_id uuid not null references public.profiles(id) on delete restrict,
  payment_method public.payment_method not null,
  amount_paisa bigint not null check (amount_paisa > 0),
  currency text not null default 'PKR' check (currency = 'PKR'),
  status public.payment_status not null default 'pending',
  idempotency_key text not null unique check (char_length(trim(idempotency_key)) >= 8),
  provider_name text,
  provider_reference text unique,
  verified_at timestamptz,
  verified_by text,
  settled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_payments_distinct_parties check (passenger_id <> driver_id)
);

create index idx_payments_passenger on public.payments (passenger_id, created_at desc);
create index idx_payments_driver on public.payments (driver_id, created_at desc);

create trigger trg_payments_updated_at
before update on public.payments
for each row execute function public.set_updated_at();

-- 13. emergency_contacts
create table public.emergency_contacts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  contact_name text not null check (char_length(trim(contact_name)) between 2 and 120),
  phone_e164 text not null check (phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
  relationship text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_emergency_contacts_user_phone unique (user_id, phone_e164)
);

create index idx_emergency_contacts_user_id on public.emergency_contacts (user_id);

create trigger trg_emergency_contacts_updated_at
before update on public.emergency_contacts
for each row execute function public.set_updated_at();

-- 14. safety_reports
create table public.safety_reports (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid references public.rides(id) on delete set null,
  reporter_id uuid not null references public.profiles(id) on delete restrict,
  reported_user_id uuid references public.profiles(id) on delete set null,
  category text not null check (
    category in (
      'sos_emergency',
      'route_deviation',
      'harassment',
      'unsafe_driving',
      'verification_concern',
      'other'
    )
  ),
  severity public.safety_report_severity not null default 'high',
  status public.safety_report_status not null default 'open',
  description text not null check (char_length(trim(description)) >= 3),
  incident_location extensions.geography(Point, 4326),
  delivery_status text not null default 'recorded' check (
    delivery_status in ('recorded', 'queued', 'dispatched', 'acknowledged', 'failed')
  ),
  escalation_owner_id uuid references auth.users(id) on delete set null,
  acknowledged_at timestamptz,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_safety_reports_status_severity
  on public.safety_reports (status, severity, created_at desc);
create index idx_safety_reports_reporter
  on public.safety_reports (reporter_id, created_at desc);

create trigger trg_safety_reports_updated_at
before update on public.safety_reports
for each row execute function public.set_updated_at();

-- 15. reviews
create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete restrict,
  reviewee_id uuid not null references public.profiles(id) on delete restrict,
  rating smallint not null check (rating between 1 and 5),
  comment text,
  created_at timestamptz not null default now(),
  constraint uq_reviews_ride_reviewer unique (ride_id, reviewer_id),
  constraint chk_reviews_distinct_parties check (reviewer_id <> reviewee_id)
);

create index idx_reviews_reviewee on public.reviews (reviewee_id, created_at desc);

-- 16. notifications
create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  notification_type text not null check (char_length(trim(notification_type)) >= 2),
  title text not null check (char_length(trim(title)) >= 1),
  body text not null check (char_length(trim(body)) >= 1),
  payload jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index idx_notifications_user_unread
  on public.notifications (user_id, created_at desc)
  where read_at is null;

-- 17. device_tokens
create table public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  platform text not null check (platform in ('android', 'ios')),
  token text not null unique check (char_length(trim(token)) >= 16),
  is_active boolean not null default true,
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_device_tokens_user_active
  on public.device_tokens (user_id)
  where is_active = true;

create trigger trg_device_tokens_updated_at
before update on public.device_tokens
for each row execute function public.set_updated_at();

-- 18. support_tickets
create table public.support_tickets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  ride_id uuid references public.rides(id) on delete set null,
  subject text not null check (char_length(trim(subject)) between 3 and 200),
  description text not null check (char_length(trim(description)) >= 5),
  status public.ticket_status not null default 'open',
  assigned_to uuid references auth.users(id) on delete set null,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index idx_support_tickets_user_status
  on public.support_tickets (user_id, status);
create index idx_support_tickets_status_created
  on public.support_tickets (status, created_at desc);

create trigger trg_support_tickets_updated_at
before update on public.support_tickets
for each row execute function public.set_updated_at();

-- 19. admin_audit_logs (append-only privileged audit log)
create table public.admin_audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references auth.users(id) on delete restrict,
  actor_role text not null check (char_length(trim(actor_role)) >= 2),
  action text not null check (char_length(trim(action)) >= 2),
  target_table text not null check (char_length(trim(target_table)) >= 2),
  target_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index idx_admin_audit_logs_created
  on public.admin_audit_logs (created_at desc);
create index idx_admin_audit_logs_target
  on public.admin_audit_logs (target_table, target_id);
