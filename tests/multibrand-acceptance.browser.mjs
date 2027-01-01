import assert from "node:assert/strict";
import { chromium } from "playwright";

const hanamiURL = process.env.HANAMI_PREVIEW_URL || "https://hanami-staging-javier-22f3.vercel.app";
const miradorURL = process.env.MIRADOR_PREVIEW_URL || "https://mirador-staging-javier-22f3.vercel.app";
const bypass = process.env.VERCEL_AUTOMATION_BYPASS_SECRET;
const credentials = {
  admin: { email: process.env.HANAMI_SYNTHETIC_ADMIN_EMAIL, password: process.env.HANAMI_SYNTHETIC_ADMIN_PASSWORD },
  pos: { email: process.env.HANAMI_SYNTHETIC_POS_EMAIL, password: process.env.HANAMI_SYNTHETIC_POS_PASSWORD },
};

const required = [
  ["VERCEL_AUTOMATION_BYPASS_SECRET", bypass],
  ["HANAMI_SYNTHETIC_ADMIN_EMAIL", credentials.admin.email],
  ["HANAMI_SYNTHETIC_ADMIN_PASSWORD", credentials.admin.password],
  ["HANAMI_SYNTHETIC_POS_EMAIL", credentials.pos.email],
  ["HANAMI_SYNTHETIC_POS_PASSWORD", credentials.pos.password],
];
const missing = required.filter(([, value]) => !value).map(([name]) => name);
if (missing.length) {
  throw new Error(`Protected browser acceptance requires process-local variables: ${missing.join(", ")}`);
}

const browser = await chromium.launch({ headless: true });
const results = [];

function protectedHeaders() {
  return {
    "x-vercel-protection-bypass": bypass,
    "x-vercel-set-bypass-cookie": "true",
  };
}

function safeMessage(error) {
  return error instanceof Error ? error.message.replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, "[email]") : "unknown failure";
}

async function group(name, fn) {
  try {
    await fn();
    results.push({ name, status: "passed" });
  } catch (error) {
    results.push({ name, status: "failed", message: safeMessage(error) });
  }
}

async function newContext(baseURL, viewport = { width: 1280, height: 900 }) {
  return browser.newContext({
    baseURL,
    viewport,
    extraHTTPHeaders: protectedHeaders(),
    recordVideo: undefined,
  });
}

async function responseStatus(page, path) {
  return page.evaluate(async (requestPath) => (await fetch(requestPath, { cache: "no-store" })).status, path);
}

async function assertLogin(page, role) {
  await page.goto("/admin/login", { waitUntil: "domcontentloaded" });
  await page.locator("#email").fill(credentials[role].email);
  await page.locator("#password").fill(credentials[role].password);
  await page.getByRole("button", { name: /iniciar sesi/i }).click();
  await page.waitForURL((url) => url.pathname === (role === "admin" ? "/admin" : "/admin/pos"), { timeout: 15000 });
}

await group("brand metadata and storefront routes", async () => {
  for (const [baseURL, title, expectedText] of [
    [hanamiURL, "Hanami | Mochis, taiyakis y más", "Hanami"],
    [miradorURL, "Mote con Huesillo Mirador", "Mote con Huesillo Mirador"],
  ]) {
    const context = await newContext(baseURL);
    const page = await context.newPage();
    await page.goto("/", { waitUntil: "networkidle" });
    assert.equal(await page.title(), title);
    assert.match(await page.locator("body").innerText(), new RegExp(expectedText));
    for (const path of ["/menu", "/nosotros", "/como-llegar", "/pedido", "/por-mayor"]) {
      const response = await page.goto(path, { waitUntil: "domcontentloaded" });
      assert.equal(response?.status(), 200, `${baseURL}${path}`);
    }
    await context.close();
  }
});

await group("brand catalog visibility and location stock", async () => {
  const cases = [
    [hanamiURL, "10000000-0000-1000-8000-000000000001", ["staging-mochi-001", "staging-onigiri-001", "staging-taiyaki-001"]],
    [hanamiURL, "10000000-0000-1000-8000-000000000002", ["staging-mochi-001", "staging-onigiri-001", "staging-taiyaki-001"]],
    [miradorURL, "10000000-0000-1000-8000-000000000002", ["staging-mochi-001", "staging-mote-001"]],
  ];
  for (const [baseURL, locationId, expectedIds] of cases) {
    const context = await newContext(baseURL);
    const page = await context.newPage();
    await page.goto(`/api/products?locationId=${locationId}`);
    const products = await page.evaluate(async () => (await fetch(window.location.href)).json());
    assert.deepEqual(products.map((product) => product.id).sort(), [...expectedIds].sort());
    await context.close();
  }
});

await group("cart isolation and responsive storefront", async () => {
  for (const baseURL of [hanamiURL, miradorURL]) {
    const context = await newContext(baseURL, { width: 390, height: 844 });
    const page = await context.newPage();
    await page.goto("/menu", { waitUntil: "networkidle" });
    const locationButtons = page.getByRole("button");
    assert.ok(await locationButtons.count() > 0);
    const product = page.locator("article").filter({ hasText: /Mochi staging/ }).first();
    await product.getByRole("button", { name: "Agregar" }).click();
    await page.goto("/pedido", { waitUntil: "networkidle" });
    assert.match(await page.locator("body").innerText(), /Mochi staging/);
    assert.ok((await page.evaluate(() => document.documentElement.scrollWidth)) <= 392);
    await context.close();
  }
});

await group("cross-brand tracking and disabled checkout", async () => {
  for (const baseURL of [hanamiURL, miradorURL]) {
    const context = await newContext(baseURL);
    const page = await context.newPage();
    assert.ok([400, 404].includes(await responseStatus(page, "/api/orders/00000000-0000-4000-8000-000000000000")));
    const checkoutResponse = await page.request.post(`${baseURL}/api/orders`, { data: {} });
    assert.equal(checkoutResponse.status(), 503);
    await context.close();
  }
});

for (const role of ["admin", "pos"]) {
  await group(`${role} login, RBAC, cookies and logout`, async () => {
    const context = await newContext(hanamiURL);
    const page = await context.newPage();
    await assertLogin(page, role);
    const cookies = (await context.cookies()).filter((cookie) => cookie.name.includes("auth-token"));
    assert.ok(cookies.length > 0);
    assert.ok(cookies.every((cookie) => cookie.secure && cookie.sameSite));

    const allowedPages = role === "admin" ? ["/admin", "/admin/orders", "/admin/inventory", "/admin/products", "/admin/promotions", "/admin/reconciliation"] : ["/admin/pos"];
    for (const path of allowedPages) {
      const response = await page.goto(path, { waitUntil: "domcontentloaded" });
      assert.equal(response?.status(), 200, `${role} ${path}`);
    }
    if (role === "pos") {
      for (const path of ["/admin/orders", "/admin/inventory", "/admin/products", "/admin/promotions", "/admin/reconciliation"]) {
        await page.goto(path, { waitUntil: "domcontentloaded" });
        assert.ok(["/", "/admin/login"].includes(new URL(page.url()).pathname), `${path} was not denied`);
      }
    }

    const logout = page.getByRole("button", { name: /cerrar sesi/i });
    await logout.click();
    await page.waitForURL((url) => url.pathname === "/admin/login", { timeout: 15000 });
    assert.equal((await context.cookies()).filter((cookie) => cookie.name.includes("auth-token")).length, 0);
    await page.goto(role === "admin" ? "/admin" : "/admin/pos", { waitUntil: "domcontentloaded" });
    assert.equal(new URL(page.url()).pathname, "/admin/login");
    assert.equal(await responseStatus(page, role === "admin" ? "/api/admin/orders" : "/api/admin/products"), role === "admin" ? 401 : 401);
    await context.close();
  });
}

await browser.close();
console.log(JSON.stringify({ results }));
if (results.some((result) => result.status === "failed")) process.exitCode = 1;
