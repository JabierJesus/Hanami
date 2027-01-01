-- One invocation per disposable worker. The PowerShell harness runs this file
-- concurrently and checks that all workers observe one durable sale.
select public.create_pos_transaction(
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'::uuid,
  '[{"product":{"id":"staging-taiyaki-001","name":"Taiyaki staging"},"quantity":1}]'::jsonb,
  'efectivo',
  '10000000-0000-1000-8000-000000000001'::uuid,
  null,
  'security-concurrent-pos-key',
  'security-concurrent-pos-fingerprint'
);
