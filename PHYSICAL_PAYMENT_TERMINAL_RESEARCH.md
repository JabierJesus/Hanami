# Physical payment terminal research — Chile

Research scope: browser-based Hanami POS, one PC location, one possible Android
tablet/mobile-data location, server-calculated totals and provider-confirmed
approval. No hardware, merchant account or physical transaction was purchased
or activated.

## Official-source comparison

| Provider / product | Published integration signal | Fit for Hanami POS | Important unknown or limitation |
| --- | --- | --- | --- |
| Mercado Pago Point Smart / Orders API | The official [Point overview](https://www.mercadopago.cl/developers/es/docs/mp-point/overview) describes creating a payment order from the integrated POS and receiving the result. The [Orders migration guide](https://www.mercadopago.cl/developers/es/docs/mp-point/resources/migrate-payment-intent-to-orders) documents `terminal_id` and mandatory idempotency for create/cancel/refund. | Strongest cloud/API candidate for a browser POS: the server can send the amount to a mapped terminal and receive provider status without local USB. | Requires Chile merchant approval, OAuth/security setup, compatible Point Smart hardware and a verified account contract. SmartApp is a separate Android-native route, not a browser shortcut. |
| TUU Pago Remoto / Pro 2 | TUU's official [Pago Remoto documentation](https://developers.tuu.cl/docs/pago-remoto) describes sending a payment request to a POS and receiving the terminal result; it requires a Workspace API key and integration mode. The [Pro 2 page](https://www.tuu.cl/dispositivos/maquina-pro-2) documents Wi-Fi/mobile-data hardware. | Promising local Chile option for server-to-terminal initiation and multiple location mapping. | Remote-payment commercial entitlement, terminal IDs, callbacks, cancellation/refund and tablet/browser support must be confirmed with TUU. Hardware connectivity alone is not proof of API compatibility. |
| Transbank POS Integrado | The official [POSIntegrado API page](https://portal.api.tbk.cl/transbank/clientes/product/1452/api/1449) documents publish/status/cancel/annul operations. The [developer documentation](https://transbankdevelopers.com/documentacion/posintegrado) describes an Agente Web and browser/JS integration. | Good PC candidate where the local agent and terminal can be installed; amount transmission is part of the integrated flow. | The local agent, drivers, terminal mode, ports and certification make the tablet/mobile-data case uncertain. Merchant onboarding and pilot are required. |
| Getnet POS Integrado | Getnet's [official POS Integrado page](https://www.getnet.cl/posintegrado) references SDK, Agente POS, simulator, examples and Chrome/browser integration. | Viable candidate for a certified PC/browser integration after technical evaluation. | The public page does not expose enough API, terminal mapping, callback, cancellation or Android/mobile-data detail to implement safely. |
| Klap POS Integrados | Klap's [official POS Integrados page](https://www.klap.cl/home-comercios/pos-integrados) says an integrated POS can send a payment and receive the result from a web or APK integration. | Potentially attractive because Klap is already the online provider. | The merchant contract, API, device mapping, certification and terminal result contract are not in the current verified evidence. Online Checkout docs must not be treated as a physical-terminal API. |

## Recommendation

Shortlist Mercado Pago Point Orders API and TUU Pago Remoto for a first
merchant-technical workshop. Mercado Pago has the clearest publicly documented
cloud order and terminal-idempotency model for a browser backend. TUU may fit
Chile operations and mobile-data hardware better, but the remote-payment
entitlement and callback contract must be obtained from TUU.

Keep Transbank and Getnet as PC-oriented alternatives pending an Agente/SDK
proof-of-concept. Keep Klap as a commercial option only if Klap supplies a
separate authenticated terminal contract. Do not select based on Wi-Fi,
Bluetooth or Android marketing claims alone.

No recommendation is a merchant approval, fee quote or promise of tablet
compatibility. Published fees and merchant eligibility were not inferred where
the official pages did not provide them.

## Provider-neutral architecture

The active POS should keep cash and bank transfer unchanged and add a separate
terminal adapter boundary only after a provider is contracted:

1. POS selects the physical location and cart; the server validates products,
   stock and the exact total.
2. Server creates one pending terminal payment with a location-to-terminal
   mapping and an idempotency key.
3. Adapter sends the exact amount and internal reference to the terminal.
4. Browser receives `pending`, not `approved`, and can poll a server-owned
   status endpoint after refresh.
5. Provider webhook/status response is authenticated and amount-checked.
6. A transactionally locked approval commits the inventory reservation exactly
   once. Repeated callbacks are no-ops.
7. Rejection, timeout, terminal disconnection and cancellation release a
   reservation exactly once, subject to the provider's verified contract.
8. Reconciliation handles ambiguous results and never guesses approval.
9. Receipt/SII behavior is implemented only from the selected provider's
   merchant contract.

The proposed interface is conceptual and intentionally not wired into the
active POS:

```text
createPayment({ locationId, terminalId, amount, currency, idempotencyKey })
getPaymentStatus(providerReference)
cancelPayment(providerReference)
refundPayment(providerReference, amount)  // only if contract supports it
reconcilePayment(providerReference)
```

The server remains authoritative for amount, order state, inventory and
fulfillment. No browser code may mark an integrated card payment approved.

## Required provider decision inputs

Obtain official merchant documentation and test credentials for the selected
provider, then verify: terminal registration, location mapping, cloud versus
local transport, browser/Android compatibility, idempotency, status polling,
webhooks, cancellation, refunds, timeout recovery, reconciliation, receipts,
SII requirements, multi-terminal support, sandbox mode, fees and certification.
