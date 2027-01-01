# TUU Pro 2 — integración Pago Remoto

Estado: **componentes verificados preparados; integración activa bloqueada**.

No se enviaron solicitudes a TUU, no se usaron credenciales comerciales y no
se conectó un terminal físico.

## Lo que la documentación oficial confirma

La guía oficial de [Pago Remoto](https://developers.tuu.cl/docs/pago-remoto)
describe un webservice que envía solicitudes a dispositivos POS y retorna el
resultado después de que el POS procesa la tarjeta. Requiere activar el POS en
Workspace, obtener una API key del comercio y dejar el dispositivo en Modo
Integración. La misma documentación enumera `Pending`, `Sent`, `Processing`,
`Failed`, `Canceled` y `Completed`, y advierte que `paymentMethod = 3` expresa
la intención de reconocimiento automático; el método débito/crédito efectivo
debe leerse del resultado final.

La referencia oficial v2 documenta:

- Crear: `POST https://integrations.payment.haulmer.com/RemotePayment/v2/Create`.
- Consultar: `GET https://integrations.payment.haulmer.com/RemotePayment/v2/GetPaymentRequest/{idempotencyKey}`.
- Autenticación: header `X-API-Key`, server-side.
- `idempotencyKey`: máximo 36 caracteres, formato alfanumérico/guiones.
- `amount`: entero entre 100 y 99.999.999.
- `device`: número de serie registrado.
- `dteType`: 0, 33, 48 o 99.
- `paymentMethod`: 0, 1, 2 o 3.
- Creación: HTTP 201 para solicitud aceptada; 400/401/500 para errores.
- Consulta v2: HTTP 200/400/401/404/500.

La [referencia de creación](https://developers.tuu.cl/reference/createremotepaymentrequest)
documenta esos campos, pero no publica un esquema estable completo del JSON de
respuesta. La [referencia de consulta](https://developers.tuu.cl/reference/getpaymentrequest)
describe los códigos HTTP, no todos los campos de resultado que Hanami necesita
para aprobar una venta.

La página comercial de [TUU Pro 2](https://www.tuu.cl/dispositivos/maquina-pro-2)
publica Android 11 Go, Wi-Fi 2.4/5 GHz, 2 GB RAM, 32 GB ROM, NFC y datos
móviles. Eso describe el hardware, pero no demuestra por sí solo que la unidad
del comercio esté activada para Pago Remoto v2. El [Modo Kiosco](https://developers.tuu.cl/docs/modo-kiosko)
requiere una máquina compatible, App Pago actualizada, Modo Integración y un
sistema integrado que envíe solicitudes.

## Compatibilidad con el negocio

El flujo cloud documentado es compatible en principio con un POS web en un PC y
un Pro 2 en otro local, pero TUU aún debe confirmar que ambos terminales pueden
estar en redes independientes y que cada serie puede mapearse a un local. No se
asume Bluetooth, USB, red local, SDK Android ni agente de escritorio: la guía
publica un webservice, no esos requisitos de transporte.

El pago sólo podrá completar una venta después de una consulta/resultado TUU
verificado. Un HTTP 201 de creación significa que la solicitud fue creada, no
que el cliente pagó. `Sent`, `Processing` y cualquier timeout siguen siendo
estados pendientes o ambiguos.

## Componentes implementados de forma segura

- `lib/terminal-payment.ts`: estados, canales, asignación por local,
  idempotencia, commit exactamente una vez y fallos cerrados.
- `lib/terminal-payment-mock.ts`: mock sólo para pruebas; no está importado por
  rutas de staff.
- `lib/tuu-terminal.ts`: builders de la solicitud v2, headers, URL de consulta
  y normalización de los estados publicados.
- `tests/multibrand-acceptance.browser.mjs`: harness protegido reutilizable; no
  imprime ni persiste secretos, screenshots, videos ni trazas.
- `supabase/migrations/20270101000300_tuu_terminal_foundation.sql`: migración
  additive preparada y **no aplicada** a hosted staging.

No existe todavía un `fetch` TUU activo ni un parser que convierta un JSON no
documentado en aprobación. Checkout Klap y pagos TUU permanecen deshabilitados.

## Preguntas técnicas para TUU

Enviar estas preguntas con el número de comercio, sin incluir API keys ni datos
de clientes:

1. ¿Pago Remoto v2 está soportado específicamente por TUU Pro 2 y qué versión
   mínima de App Pago/firmware se requiere?
2. ¿Qué pasos de activación de Workspace habilitan cada Pro 2 y cómo se
   registran las series por local?
3. ¿Una API key es única por comercio o puede restringirse por terminal/local?
   ¿Se pueden tener dos Pro 2 simultáneos con la misma cuenta?
4. ¿El `device` debe ser el número de serie exacto y qué endpoint permite
   verificar sus terminales habilitados sin iniciar un cobro?
5. ¿Cuál es el JSON completo de respuesta de Create y GetPaymentRequest? Se
   necesitan el identificador de transacción, estado, código de autorización,
   método efectivo, timestamps, DTE y cualquier comprobante.
6. ¿Existe webhook/callback server-to-server para Pago Remoto? Si existe,
   ¿cómo se autentica, firma, reintenta e identifica de forma idempotente?
7. Si no existe webhook, ¿cuál es el intervalo recomendado de polling, timeout,
   rate limit y criterio seguro para declarar una solicitud `unknown`?
8. ¿Qué significan exactamente los estados `Canceled`, `Failed` y `Processing`
   cuando el terminal pierde internet o se reinicia?
9. ¿Cómo se cancela una solicitud creada o en proceso? ¿Existe refund/annul,
   en qué condiciones y con qué referencia?
10. ¿Qué respuesta debe usarse cuando una misma idempotency key se reenvía, y
    cómo se consulta una operación cuyo resultado original fue ambiguo?
11. ¿El límite de cinco solicitudes pendientes y una por minuto es por terminal,
    por comercio o por API key? ¿Puede cambiarse para dos locales?
12. ¿El PC y el tablet pueden usar conexiones distintas (Wi-Fi, 4G/5G) sin
    estar en la misma LAN ni usar Bluetooth/USB?
13. ¿Se requiere Modo Regular o Modo Kiosco para este flujo atendido? ¿Cómo se
    recupera la operación tras reinicio del Pro 2?
14. ¿Qué contrato de boleta/factura/SII aplica cuando el monto se origina en
    Hanami y la emisión ocurre en el Pro 2? ¿Quién es la fuente de verdad de la
    numeración y del comprobante?
15. ¿Existe sandbox, simulador o merchant de pruebas para validar aprobado,
    rechazo, cancelación, timeout, duplicado y reconciliación sin dinero real?

## Recomendación de hardware

La compra del tablet debe esperar la respuesta de TUU sobre navegador y
compatibilidad. Como especificación operativa de comodidad —no como requisito
oficial de TUU— se recomienda un tablet Android actual con Chrome soportado,
pantalla de 10 pulgadas, 4 GB RAM mínimo / 8 GB preferido, 64 GB de almacenamiento,
Wi-Fi 5, 4G/5G, USB-C con carga continua y actualizaciones de seguridad. No se
recomienda iPad hasta que TUU confirme el método de integración; tampoco se
requiere un tablet Android si el flujo resulta ser sólo un backend cloud y el
navegador compatible es suficiente.

## Diagrama operativo propuesto

```text
PC Hanami + navegador ─┐
                       ├─ HTTPS → Hanami server → TUU Pago Remoto → TUU Pro 2 Centro
Tablet Mirador + web ──┘                         └───────────────→ TUU Pro 2 Mirador

Hanami server: total, terminal/local, idempotencia, estado, aprobación y stock.
Terminal: lectura de tarjeta, resultado y comprobante según contrato TUU.
```

Una caída de internet debe dejar el pago en `unknown`/reconciliación, nunca
aprobar offline ni sincronizar inventario offline.
