-- Milestone 1 local development seed: non-personal reference zones & settings only.

insert into public.service_zones (code, name, city, boundary, is_active)
values
  (
    'isb-core',
    'Islamabad Urban Core (F/G/I/E Sectors)',
    'Islamabad',
    extensions.ST_GeogFromText(
      'SRID=4326;MULTIPOLYGON(((72.9500 33.6500, 73.1400 33.6500, 73.1400 33.7500, 72.9500 33.7500, 72.9500 33.6500)))'
    ),
    true
  ),
  (
    'rwp-core',
    'Rawalpindi Urban Core (Saddar / Satellite Town / Chaklala)',
    'Rawalpindi',
    extensions.ST_GeogFromText(
      'SRID=4326;MULTIPOLYGON(((72.9900 33.5400, 73.1300 33.5400, 73.1300 33.6499, 72.9900 33.6499, 72.9900 33.5400)))'
    ),
    true
  )
on conflict (code) do nothing;

insert into public.platform_settings (key, value, is_public, description)
values
  (
    'currency',
    '"PKR"'::jsonb,
    true,
    'Platform settlement currency code'
  ),
  (
    'offer_expiry_seconds',
    '90'::jsonb,
    true,
    'Default validity window in seconds for driver fare offers'
  ),
  (
    'driver_search_radius_meters',
    '5000'::jsonb,
    false,
    'Internal proximity search radius for nearby driver matching'
  )
on conflict (key) do nothing;
