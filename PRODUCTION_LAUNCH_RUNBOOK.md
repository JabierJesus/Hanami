# Runbook de lanzamiento de Hanami y Mirador

Este documento prepara el lanzamiento; no conecta dominios, no cambia DNS, no
aplica migraciones al proyecto original y no habilita pagos reales.

## Arquitectura de dominios

- Hanami: `hanami.cl` y, si se aprueba, `www.hanami.cl`.
- Mirador: `moteconhuesillomirador.cl` y, si se aprueba, `www.moteconhuesillomirador.cl`.
- Ambos dominios apuntarán al mismo proyecto Vercel y usarán el mismo Supabase.
- La marca se deriva del hostname permitido en `lib/brand-config.ts`; no se
  acepta una marca enviada desde el navegador.
- Cada marca conserva su origen en metadata, navegación, checkout y retorno de
  pago. El webhook permanece centralizado.
- Preview y productos sintéticos deben permanecer protegidos y fuera de
  indexación. No conectar dominios públicos hasta terminar el gate de
  producción.

### Pasos de Vercel, cuando se autorice

1. Agregar el dominio apex al proyecto `hanami-staging` convertido al proyecto
   de producción aprobado, sin reutilizar el proyecto original por accidente.
2. Configurar `www` como redirect canónico al apex elegido, o documentar la
   decisión inversa antes de cambiar DNS.
3. Esperar la emisión HTTPS de Vercel y comprobar ambos hostnames con una
   sesión limpia.
4. Configurar los hostnames permitidos, orígenes de retorno de pago y alias de
   webhook con valores explícitos. Nunca aceptar `Host`, `Origin` o callback
   arbitrarios del cliente para decidir el destino.
5. Configurar sitemap/robots por hostname antes de permitir indexación. Preview
   debe seguir bloqueado.

## Orden de migraciones y preservación de datos

1. Confirmar backup/PITR y ejecutar una restauración de prueba en un proyecto
   separado.
2. Verificar los siete hashes canónicos en el proyecto de destino.
3. Revisar y aplicar `20270101000100_phase3d_multibrand.sql` sólo después de
   una aprobación específica para producción.
4. Validar `product_brand_visibility`, `orders.storefront_brand`, RLS, grants,
   RPCs, índices, constraints y triggers.
5. Preparar el catálogo real y el inventario de cada local sin copiar clientes,
   pedidos, pagos, reservas ni cuentas sintéticas desde staging.
6. Ejecutar conteos y hashes de clientes, pedidos, pagos, eventos, reservas e
   inventario antes y después.
7. La migración `20270101000200_payment_late_approval_status_correction.sql`
   está preparada pero no forma parte de este runbook de producción hasta que
   su modelo de negocio y rollback sean aprobados.

No editar el historial de migraciones para corregir un fallo. Usar forward
recovery con una migración aditiva revisada.

## Matriz de entornos

| Entorno | `HANAMI_ENV` | `VERCEL_ENV` | Supabase | Klap | Checkout |
| --- | --- | --- | --- | --- | --- |
| Desarrollo local | `local` | `development` o vacío | Supabase local autorizado | `sandbox` | sólo con flag local explícito |
| Staging local/hosted | `staging` | `preview` en Vercel | sólo `qxrqxkoxmyqptdzieyle` en hosted | `sandbox` | actualmente `false` |
| Preview | `staging` | `preview` | sólo proyecto staging | `sandbox` | `false` hasta aprobación explícita |
| Producción futura | `production` | `production` | proyecto de producción aprobado | contrato de producción separado | bloqueado hasta aprobación y validación |

Valores públicos permitidos: URL Supabase pública del entorno, publishable key,
flags estrictamente no secretos y configuración visual. Valores server-only:
Supabase secret key, Klap API key, webhook verification material, Resend API
key, sender/recipient operational configuration and any Vercel bypass secret.
Nunca usar secretos en `NEXT_PUBLIC_*`.

## Puesta en marcha diaria — instrucciones para el equipo

### Abrir el local

1. Iniciar sesión en `/admin` con la cuenta asignada y confirmar el local
   seleccionado antes de vender.
2. Revisar inventario disponible, productos activos y cualquier alerta de
   reconciliación.
3. Para una venta en efectivo, confirmar productos y total mostrado por POS,
   recibir el efectivo y registrar la venta una sola vez.
4. Para transferencia, seguir el procedimiento interno vigente y conservar el
   comprobante; no marcar una tarjeta integrada como aprobada manualmente.
5. La integración de terminal física sólo podrá usarse cuando el proveedor,
   terminal y flujo de aprobación estén certificados.

### Cobro fallido o pendiente

- No repetir el cobro a ciegas si el resultado es ambiguo.
- No entregar el pedido mientras el servidor no muestre aprobación verificada.
- Guardar el número de pedido, hora y referencia interna; escalar a
  Reconciliación.
- No cambiar estados mediante SQL directo ni liberar inventario manualmente.

### Inventario y preparación

- Preparar sólo pedidos con pago aprobado o método no requerido.
- Cancelar desde la función operativa autorizada; no editar stock directamente.
- Confirmar que una repetición de la misma acción no duplique movimientos.
- Registrar diferencias de conteo y solicitar un ajuste operativo auditado.

### Cierre del local

1. Revisar ventas del día por canal: POS físico y tienda online.
2. Conciliar efectivo, transferencias y pagos de terminal cuando la integración
   esté activa.
3. Revisar pedidos pendientes, desconocidos, expirados y late approvals.
4. Confirmar que no existan reservas vencidas sin procesar y guardar el reporte
   operativo.
5. No borrar auditorías ni registros financieros.

### Mayorista y soporte

- Las consultas llegan al buzón configurado en Resend y muestran `[HANAMI]` o
  `[MIRADOR]` en el asunto.
- Responder usando Reply-To; no copiar datos a una hoja no autorizada.
- No enviar una cotización automática ni prometer precios no aprobados.
- Documentar incidentes con ID de pedido, referencia y timestamp, sin incluir
  secretos, números completos de tarjeta o payloads sensibles.

## Monitoreo y recuperación

- Revisar diariamente los tres jobs de mantenimiento y sus errores.
- Vigilar reconciliación, webhooks inválidos, pagos desconocidos, stock negativo
  y fallos de entrega de correo.
- Para restaurar, hacerlo primero en un proyecto separado, ejecutar la cadena
  de migraciones, comprobar RLS/RPC/grants, conteos y flujos sintéticos, y sólo
  después preparar un cutover aprobado.
- No restaurar encima de producción como experimento.

## Gate de producción

Producción queda en **NO-GO** hasta completar: dominios y DNS aprobados,
backup/restore probado, catálogo real revisado, staff real provisionado,
schedulers monitorizados, proveedor de pagos físicos elegido y certificado,
contrato Klap/resend verificado, checkout habilitado sólo con aprobación y
smoke tests sin mutaciones no autorizadas.
