import assert from "node:assert/strict";
import { supabaseCookieOptions } from "./supabase/cookie-options.ts";

assert.equal(supabaseCookieOptions("https://qxrqxkoxmyqptdzieyle.supabase.co").secure, true);
assert.equal(supabaseCookieOptions("http://127.0.0.1:54321").secure, false);
assert.equal(supabaseCookieOptions(undefined).secure, false);
console.log("supabase cookie option tests passed");
