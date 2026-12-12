-- M-1 failure recovery: allow the trusted validation service to release an
-- unattached reservation/receipt for a specific server-generated object path
-- without blocking retries or deleting an already-attached document.

create or replace function public.abort_passenger_document_validation(
  p_passenger_id uuid,
  p_verification_id uuid,
  p_document_type text,
  p_storage_path text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted document validation service required'
      using errcode = '42501';
  end if;

  if p_passenger_id is null
     or p_verification_id is null
     or p_document_type is null
     or p_document_type !~ '^[a-z][a-z0-9_]{1,63}$'
     or p_storage_path is null
     or pg_catalog.array_length(pg_catalog.string_to_array(p_storage_path, '/'), 1) <> 5
     or pg_catalog.split_part(p_storage_path, '/', 1) <> p_passenger_id::text
     or pg_catalog.split_part(p_storage_path, '/', 2) <> p_verification_id::text
     or pg_catalog.split_part(p_storage_path, '/', 3) <> 'passenger'
     or pg_catalog.split_part(p_storage_path, '/', 4) <> p_document_type
     or pg_catalog.split_part(p_storage_path, '/', 5) !~
       '^validated-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|pdf)$'
     or p_storage_path ~ '(^|/)\.\.(/|$)'
     or p_storage_path ~ '/$' then
    raise exception 'Passenger document validation path is invalid'
      using errcode = '22023';
  end if;

  -- Lock in the same order as reserve/record/attach (profiles -> identity_verifications).
  perform 1
  from public.profiles profile
  where profile.id = p_passenger_id
  for update;

  if not found then
    raise exception 'Passenger profile not found'
      using errcode = '42501';
  end if;

  perform 1
  from public.identity_verifications iv
  where iv.id = p_verification_id
    and iv.user_id = p_passenger_id
    and iv.target_role = 'passenger'
  for update;

  if not found then
    raise exception 'Passenger application not found'
      using errcode = '42501';
  end if;

  -- Never release or authorize deletion if this exact validated object is already attached.
  if exists (
    select 1
    from public.passenger_documents pd
    where pd.storage_bucket = 'identity-documents'
      and pd.storage_path = p_storage_path
  ) then
    return false;
  end if;

  -- Only remove reservation/receipt entries bound to this exact server-generated path.
  delete from app_security.passenger_document_validation_receipts receipt
  where receipt.passenger_id = p_passenger_id
    and receipt.verification_id = p_verification_id
    and receipt.document_type = p_document_type
    and receipt.storage_path = p_storage_path;

  delete from app_security.passenger_document_validation_reservations reservation
  where reservation.passenger_id = p_passenger_id
    and reservation.verification_id = p_verification_id
    and reservation.document_type = p_document_type
    and reservation.storage_path = p_storage_path;

  return true;
end;
$$;

alter function public.abort_passenger_document_validation(uuid, uuid, text, text)
  owner to postgres;
revoke all on function public.abort_passenger_document_validation(uuid, uuid, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.abort_passenger_document_validation(uuid, uuid, text, text)
  to service_role;
