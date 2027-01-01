import assert from "node:assert/strict";
import { buildWholesaleEmail, isHoneypotSubmission, validateWholesaleInquiry } from "./wholesale-inquiry.ts";

const valid = {
  name: "Ana <script>",
  email: "Buyer@Example.com",
  phone: "+56 9 1234 5678",
  company: "Café & Hijos",
  inquiryType: "cafeteria",
  products: ["Mochis", "Taiyakis"],
  quantity: "100 unidades",
  frequency: "Mensual",
  estimatedDate: "2027-02-01",
  comuna: "La Florida",
  comments: "Primera línea\n<script>alert(1)</script>",
};

const result = validateWholesaleInquiry(valid);
assert.equal(result.ok, true);
if (result.ok) {
  const email = buildWholesaleEmail(result.value);
  assert.equal(email.replyTo, "buyer@example.com");
  assert.equal(email.subject, "[HANAMI] Nueva solicitud mayorista");
  assert.equal(email.html.includes("&lt;script&gt;"), true);
  assert.equal(email.html.includes("<script>alert"), false);
  assert.equal(email.text.includes("Primera línea"), true);
}

const miradorEmail = buildWholesaleEmail(result.value, "MIRADOR", "Mote con Huesillo Mirador");
assert.equal(miradorEmail.subject, "[MIRADOR] Nueva solicitud mayorista");
assert.equal(miradorEmail.text.includes("Mote con Huesillo Mirador"), true);

assert.equal(validateWholesaleInquiry({ ...valid, email: "bad" }).ok, false);
assert.equal(validateWholesaleInquiry({ ...valid, products: [] }).ok, false);
assert.equal(validateWholesaleInquiry({ ...valid, inquiryType: "invalid" }).ok, false);
assert.equal(isHoneypotSubmission({ ...valid, website: "bot" }), true);

console.log("wholesale inquiry tests passed");
