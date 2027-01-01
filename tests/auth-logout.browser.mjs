import crypto from "node:crypto";
import { createClient } from "@supabase/supabase-js";
import { chromium } from "playwright";

const baseURL = process.env.HANAMI_AUTH_TEST_BASE_URL || "http://127.0.0.1:3010";
const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
const secretKey = process.env.SUPABASE_SECRET_KEY;

if (!supabaseUrl || !publishableKey || !secretKey) {
  throw new Error("Hosted Supabase credentials are required in the process environment");
}

const admin = createClient(supabaseUrl, secretKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const listed = await admin.auth.admin.listUsers({ page: 1, perPage: 100 });
if (listed.error) throw listed.error;
const users = listed.data.users;
if (users.length !== 4 || users.some((user) => user.user_metadata?.synthetic !== true)) {
  throw new Error("Refusing test: expected exactly four existing synthetic users");
}

const credentials = [];
for (const user of users) {
  const password = `${crypto.randomBytes(24).toString("base64url")}Aa1!`;
  const updated = await admin.auth.admin.updateUserById(user.id, { password });
  if (updated.error) throw updated.error;
  const client = createClient(supabaseUrl, publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const signedIn = await client.auth.signInWithPassword({ email: user.email, password });
  if (signedIn.error) throw signedIn.error;
  const membership = await client
    .from("admin_users")
    .select("role,active")
    .eq("user_id", user.id)
    .maybeSingle();
  if (membership.error) throw membership.error;
  if (membership.data?.active && (membership.data.role === "admin" || membership.data.role === "pos")) {
    credentials.push({ role: membership.data.role, email: user.email, password });
  }
}

if (new Set(credentials.map((item) => item.role)).size !== 2) {
  throw new Error("Could not recover both active admin and POS synthetic accounts");
}

const browser = await chromium.launch({ headless: true });
const results = [];
try {
  for (const credential of credentials) {
    const context = await browser.newContext({ recordHar: undefined });
    const page = await context.newPage();
    const protectedPath = credential.role === "admin" ? "/admin" : "/admin/pos";
    const apiPath = credential.role === "admin" ? "/api/admin/orders" : "/api/admin/products";

    await page.goto(`${baseURL}/admin/login`, { waitUntil: "networkidle" });
    await page.locator("#email").fill(credential.email);
    await page.locator("#password").fill(credential.password);
    await page.getByRole("button", { name: /iniciar sesi/i }).click();
    await page.waitForURL((url) => url.pathname === protectedPath, { timeout: 15000 });

    const beforeLogout = {
      page: page.url(),
      apiStatus: await page.evaluate(async (path) => (await fetch(path)).status, apiPath),
    };
    const cookiesBefore = await context.cookies();
    const authCookiesBefore = cookiesBefore.filter((cookie) => cookie.name.includes("auth-token"));

    await page.getByRole("button", { name: /cerrar sesion/i }).click();
    await page.waitForURL((url) => url.pathname === "/admin/login", { timeout: 15000 });
    const cookiesAfter = await context.cookies();
    const authCookiesAfter = cookiesAfter.filter((cookie) => cookie.name.includes("auth-token"));
    const deniedPage = await page.goto(`${baseURL}${protectedPath}`, { waitUntil: "networkidle" });
    const deniedApiStatus = await page.evaluate(async (path) => (await fetch(path)).status, apiPath);
    await page.reload({ waitUntil: "networkidle" });

    if (!page.url().startsWith(`${baseURL}/admin/login`)) throw new Error(`${credential.role}: logout did not reach login`);
    if (authCookiesAfter.length !== 0) throw new Error(`${credential.role}: auth cookies remained after logout`);
    if (deniedApiStatus !== 401) throw new Error(`${credential.role}: protected API returned ${deniedApiStatus} after logout`);
    if (!page.url().startsWith(`${baseURL}/admin/login`)) throw new Error(`${credential.role}: refresh restored session`);

    results.push({
      role: credential.role,
      loginPage: beforeLogout.page,
      protectedApiBeforeLogout: beforeLogout.apiStatus,
      authCookiesBefore: authCookiesBefore.length,
      logoutPage: page.url(),
      authCookiesAfter: authCookiesAfter.length,
      protectedPageAfterLogout: deniedPage?.status() ?? null,
      protectedApiAfterLogout: deniedApiStatus,
      refreshedPage: page.url(),
    });
    await context.close();
  }
} finally {
  await browser.close();
}

console.log(JSON.stringify({ baseURL, results }));
