-- Milestone 1: Extensions, non-API security schema, finite enums, and shared triggers.

create schema if not exists extensions;
create extension if not exists postgis with schema extensions;

create schema if not exists app_security;
revoke all on schema app_security from public;

-- Role workspace enum (client UI preference only; never grants privileges).
create type public.app_user_role as enum ('passenger', 'driver');

-- Identity and driver/passenger verification lifecycle.
create type public.verification_status as enum (
  'unverified',
  'pending',
  'under_review',
  'approved',
  'rejected',
  'suspended'
);

-- Supported vehicle categories.
create type public.vehicle_type as enum ('car', 'motorcycle');

-- Vehicle approval lifecycle.
create type public.vehicle_approval_status as enum (
  'pending',
  'approved',
  'rejected',
  'suspended'
);

-- Canonical ride state machine from PRODUCT-ARCHITECTURE.md.
create type public.ride_status as enum (
  'REQUESTED',
  'SEARCHING_DRIVERS',
  'OFFERS_RECEIVED',
  'DRIVER_SELECTED',
  'DRIVER_EN_ROUTE',
  'DRIVER_ARRIVED',
  'RIDE_STARTED',
  'RIDE_COMPLETED',
  'PAYMENT_SETTLED',
  'CANCELLED',
  'EXPIRED',
  'NO_DRIVER_FOUND',
  'DISPUTED'
);

-- Fare negotiation offer types and statuses.
create type public.offer_type as enum ('accept', 'counteroffer');

create type public.offer_status as enum (
  'pending',
  'accepted',
  'rejected',
  'expired',
  'withdrawn'
);

-- Payment methods and settlement statuses.
create type public.payment_method as enum ('cash', 'digital');

create type public.payment_status as enum (
  'pending',
  'authorized',
  'settled',
  'failed',
  'refunded',
  'disputed'
);

-- Safety incident severity and operational workflow status.
create type public.safety_report_severity as enum (
  'low',
  'medium',
  'high',
  'critical'
);

create type public.safety_report_status as enum (
  'open',
  'acknowledged',
  'escalated',
  'resolved',
  'closed'
);

-- Support ticket workflow status.
create type public.ticket_status as enum (
  'open',
  'in_progress',
  'waiting_user',
  'resolved',
  'closed'
);

-- Shared UTC updated_at trigger function.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;
