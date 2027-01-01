import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { test } from "node:test";

test("mock orchestration provisions, injects, cleans and preserves records", async () => {
  const result = await new Promise((resolve, reject) => {
    const child = spawn(process.execPath, ["scripts/run-hosted-multibrand-acceptance.mjs"], { env: { ...process.env, VERCEL_AUTOMATION_BYPASS_SECRET: "test-only", HANAMI_ACCEPTANCE_MOCK: "1" }, stdio: "ignore" });
    child.on("error", reject); child.on("exit", code => resolve(code));
  });
  assert.equal(result, 0);
});
