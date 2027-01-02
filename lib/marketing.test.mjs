import assert from "node:assert/strict";
import { defaultCampaignTemplate, publicBrandBaseUrl, renderMarketingTemplate, sanitizeMarketingHtml, validateCampaignInput } from "./marketing.ts";

assert.equal(sanitizeMarketingHtml('<p>Hola</p><script>alert(1)</script><a href="javascript:alert(1)" onclick="alert(1)">ver</a>').includes("script"), false);
const rendered = renderMarketingTemplate('<p>{{customerName}}</p><a href="{{unsubscribeUrl}}">salir</a>', '{{customerName}} {{couponCode}} {{unsubscribeUrl}}', {
  customerName: '<img src=x onerror=1>', couponCode: "H-ABC", unsubscribeUrl: "https://hanami.cl/marketing/unsubscribe?token=abc",
});
assert.match(rendered.html, /&lt;img/);
assert.doesNotMatch(rendered.html, /onerror/);
assert.equal(rendered.html.includes("https://hanami.cl"), true);
const defaults = defaultCampaignTemplate("Hanami", "birthday_coupon");
assert.match(defaults.html, /unsubscribeUrl/);
assert.equal(validateCampaignInput({ brandId: "hanami", name: "Cumpleaños", subject: "Hola", segment: { minSpend: 5000 } }).ok, true);
assert.equal(validateCampaignInput({ brandId: "hanami", name: "x", subject: "x", segment: { minSpend: -1 } }).ok, false);
assert.equal(validateCampaignInput({ brandId: "hanami", name: "x", subject: "x", couponConfig: { type: "percentage", discountValue: 101 } }).ok, false);
assert.equal(publicBrandBaseUrl("hanami", new Request("http://hanami.localhost:3000/admin/marketing", { headers: { host: "hanami.localhost:3000" } })).startsWith("http://hanami.localhost"), true);
assert.equal(publicBrandBaseUrl("hanami", new Request("https://attacker.example/admin/marketing", { headers: { host: "attacker.example" } })), "");
console.log("marketing helper tests passed");
