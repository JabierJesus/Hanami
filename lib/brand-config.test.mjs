import assert from "node:assert/strict";
import {
  getBrandLocations,
  getTrustedOriginForRequest,
  isEligiblePickupLocation,
  resolveBrandFromHostname,
} from "./brand-config.ts";

assert.equal(resolveBrandFromHostname("hanami.cl"), "hanami");
assert.equal(resolveBrandFromHostname("www.moteconhuesillomirador.cl"), "mirador");
assert.equal(resolveBrandFromHostname("hanami-staging-abc123-javier-22f3.vercel.app"), "hanami");
assert.equal(resolveBrandFromHostname("evil.example.com"), null);
assert.equal(resolveBrandFromHostname("hanami-staging-abc123-other.vercel.app"), null);
assert.equal(getBrandLocations("mirador", true).length, 1);
assert.equal(isEligiblePickupLocation("mirador", "4fab6b19-afd1-4b8d-824a-3dacdfd7e7a3"), false);
assert.equal(isEligiblePickupLocation("mirador", "331ce436-a291-4ba1-83a4-851f62c44a28"), true);

const request = new Request("https://hanami.cl/api/orders", { headers: { host: "hanami.cl" } });
assert.equal(getTrustedOriginForRequest(request, "hanami"), "https://hanami.cl");
assert.equal(getTrustedOriginForRequest(request, "mirador"), null);

console.log("brand config tests passed");
